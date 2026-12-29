//
//  HeldActionApproval.swift
//  leanring-buddy
//
//  The two ends of an approval that waits. `HoldingToolPermissionBroker` answers a job's run while
//  nobody is there: it saves the action instead of asking. `HeldActionApprover` is the user's click
//  on Allow or No later. No model runs in between, so what the user reads is what runs.
//

import Foundation

/// Whether a job may still have a given action, asked when it is saved and again before it runs.
@MainActor
enum HeldActionRules {
    static func problem(
        automationID: UUID, toolName: String,
        automationStore: AutomationStore? = nil, buddyStore: BuddyStore? = nil
    ) -> String? {
        guard let automation = (automationStore ?? .shared).automation(withID: automationID) else {
            return "The job no longer exists."
        }
        guard AutomationSettingsResolver.approvalLevel(of: automation) != .readOnly else {
            return "The job is now set to only read."
        }
        let buddy = automation.buddyID.flatMap { (buddyStore ?? .shared).buddy(withID: $0) }
        let settings = AutomationSettingsResolver.resolve(automation.settings, buddy: buddy)
        guard BuddyToolAccessPolicy.isPermitted(
            toolNamed: toolName, access: settings.toolAccess, modelSendsDataOffThisMachine: false
        ) else {
            return "The job's tools no longer include this."
        }
        return nil
    }
}

/// One per run, so it can count what that run has saved.
@MainActor
final class HoldingToolPermissionBroker: ToolPermissionBroker {
    private let automationID: UUID
    private let runID: UUID
    /// The run's model is off this Mac, so it may not learn who is in the user's contacts.
    private let hidesLocalDetails: Bool
    private let store: HeldActionStore
    private let registry: AgentToolRegistry
    private let problem: (String) -> String?
    private var heldActionIDs: Set<UUID> = []

    init(
        automationID: UUID, runID: UUID, hidesLocalDetails: Bool,
        store: HeldActionStore? = nil, registry: AgentToolRegistry? = nil,
        problem: ((String) -> String?)? = nil
    ) {
        self.automationID = automationID
        self.runID = runID
        self.hidesLocalDetails = hidesLocalDetails
        self.store = store ?? .shared
        self.registry = registry ?? .shared
        self.problem = problem ?? { HeldActionRules.problem(automationID: automationID, toolName: $0) }
    }

    func requestApproval(toolName: String, argumentSummary: String) async -> ToolConfirmationCoordinator.Decision {
        // Without the structured input there is nothing exact to save.
        .notHeld(reason: "This can't be saved for approval.")
    }

    func requestApproval(toolName: String, toolInput: JSONValue) async -> ToolConfirmationCoordinator.Decision {
        // The run was stopped or timed out while the input was being prepared.
        guard !Task.isCancelled else { return .notHeld(reason: "The run was stopped.") }
        if let problem = problem(toolName) { return .notHeld(reason: problem) }
        guard let toolFingerprint = registry.fingerprint(ofToolNamed: toolName) else {
            return .notHeld(reason: "This can't be saved for approval.")
        }
        switch store.hold(
            toolName: toolName, toolInput: toolInput, toolFingerprint: toolFingerprint,
            automationID: automationID, runID: runID, idsHeldByThisRun: heldActionIDs
        ) {
        case .held(let actionID):
            heldActionIDs.insert(actionID)
            return .held
        case .notHeld(let reason):
            return .notHeld(reason: reason)
        }
    }

    func resultText(forUnpreparedCall preparationText: String) -> String {
        hidesLocalDetails
            ? "That couldn't be prepared, so nothing was saved. Say so, and don't try other names or numbers."
            : preparationText
    }
}

@MainActor
enum HeldActionApprover {
    /// Runs the saved input, with only the card's text fields changed. Returns a line for the card
    /// when the action is still waiting; every other ending is in the store's results.
    @discardableResult
    static func allow(
        actionID: UUID, editedTexts: [String: String] = [:],
        store: HeldActionStore? = nil, registry: AgentToolRegistry? = nil,
        problem: ((HeldAction) -> String?)? = nil
    ) async -> String? {
        let store = store ?? .shared
        let registry = registry ?? .shared
        store.removeExpired()
        guard let heldAction = store.action(withID: actionID), heldAction.state == .waiting else { return nil }

        let jobProblem = problem.map { $0(heldAction) }
            ?? HeldActionRules.problem(automationID: heldAction.automationID, toolName: heldAction.toolName)
        if let jobProblem {
            store.resolve(actionID: actionID, as: .refused, detail: jobProblem)
            return nil
        }
        guard registry.fingerprint(ofToolNamed: heldAction.toolName) == heldAction.toolFingerprint else {
            store.resolve(actionID: actionID, as: .refused, detail: "Wisp's way of doing this has changed since it was prepared.")
            return nil
        }
        guard let ticket = store.beginRunning(actionID: actionID, withEditedTexts: editedTexts) else {
            return "Wisp couldn't save your answer, so nothing ran. Try again."
        }
        let outcome = await registry.runHeldAction(ticket)
        let didFail = outcome.isError || saysItFailed(outcome.content)
        store.resolve(actionID: actionID, as: didFail ? .failed : .done, detail: didFail ? outcome.content : nil)
        return nil
    }

    /// Both tools throw, or answer "i couldn't…" / "i need…". Only the start counts, because a
    /// success quotes the reminder's title, which can say anything.
    private static func saysItFailed(_ resultText: String) -> Bool {
        let comparableText = resultText.lowercased()
        return ["i couldn't", "i need "].contains { comparableText.hasPrefix($0) }
    }

    /// `note` goes in the job's notes, so its next run is told.
    static func decline(actionID: UUID, note: String = "", store: HeldActionStore? = nil, notes: BuddyMemoryStore? = nil) {
        let store = store ?? .shared
        guard let heldAction = store.action(withID: actionID), heldAction.state == .waiting else { return }
        let trimmedNote = note.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedNote.isEmpty { (notes ?? AutomationNotes.store).remember(trimmedNote, forBuddyWithID: heldAction.automationID) }
        store.resolve(actionID: actionID, as: .declined)
    }
}
