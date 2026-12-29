//
//  HeldActionStore.swift
//  leanring-buddy
//
//  The actions waiting for the user's OK, in `held-actions.json` (0600) under
//  `~/Library/Application Support/Wisp/`. An action's input is deleted as soon as it is resolved;
//  only its outcome is kept, for 30 days.
//
//  One approval, one run: `beginRunning` writes "running" to disk before it hands out the ticket
//  the registry needs, and does nothing if that write fails. An action still marked running at
//  launch was cut off, so it is shown as "may have happened" and never run again.
//

import Combine
import Foundation

/// Permission to run one held action once. Only `HeldActionStore.beginRunning` can make one.
@MainActor
final class HeldActionTicket {
    let toolName: String
    let toolFingerprint: String
    private var toolInput: JSONValue?

    fileprivate init(_ heldAction: HeldAction) {
        toolName = heldAction.toolName
        toolFingerprint = heldAction.toolFingerprint
        toolInput = heldAction.toolInput
    }

    /// The input the first time, nil after that.
    func takeInput() -> JSONValue? {
        defer { toolInput = nil }
        return toolInput
    }
}

@MainActor
final class HeldActionStore: ObservableObject {
    static let shared = HeldActionStore()

    static let defaultFileURL = WispDemoMode.dataHome
        .appendingPathComponent("Library/Application Support/Wisp/held-actions.json")

    /// Oldest first.
    @Published private(set) var actions: [HeldAction] = []
    /// Newest first.
    @Published private(set) var results: [HeldActionResult] = []

    let fileURL: URL
    private let currentDate: () -> Date
    private let calendar: Calendar

    init(fileURL: URL? = nil, currentDate: @escaping () -> Date = { Date() }, calendar: Calendar = .current) {
        self.fileURL = fileURL ?? Self.defaultFileURL
        self.currentDate = currentDate
        self.calendar = calendar
        load()
    }

    // MARK: - Reading

    func action(withID actionID: UUID) -> HeldAction? { actions.first { $0.id == actionID } }

    func actions(ofAutomationWithID automationID: UUID) -> [HeldAction] {
        actions.filter { $0.automationID == automationID }
    }

    func results(ofAutomationWithID automationID: UUID) -> [HeldActionResult] {
        results.filter { $0.automationID == automationID }
    }

    var needsTheUser: Bool { !actions.isEmpty || results.contains(where: \.needsLook) }

    // MARK: - Saving one

    enum HoldResult: Equatable {
        case held(UUID)
        case notHeld(String)
    }

    /// The same job asking for exactly the same thing keeps one entry, renewed.
    func hold(
        toolName: String, toolInput: JSONValue, toolFingerprint: String,
        automationID: UUID, runID: UUID, idsHeldByThisRun: Set<UUID> = []
    ) -> HoldResult {
        guard HeldActionPolicy.canWait(toolNamed: toolName) else {
            return .notHeld("This can't be saved for approval.")
        }
        removeExpired()
        let now = currentDate()
        let expiresAt: Date
        switch HeldActionPolicy.expiry(toolName: toolName, toolInput: toolInput, now: now, calendar: calendar) {
        case .at(let date): expiresAt = date
        case .unusable(let reason): return .notHeld(reason)
        }

        let identicalAction = actions.first {
            $0.state == .waiting && $0.automationID == automationID && $0.toolName == toolName && $0.toolInput == toolInput
        }
        let isAlreadyThisRuns = identicalAction.map { idsHeldByThisRun.contains($0.id) } ?? false
        if !isAlreadyThisRuns, idsHeldByThisRun.count >= HeldActionPolicy.maximumPerRun {
            return .notHeld("This run already saved \(HeldActionPolicy.maximumPerRun) actions, which is the most it can.")
        }
        if identicalAction == nil, actions.count >= HeldActionPolicy.maximumInTotal {
            return .notHeld("\(HeldActionPolicy.maximumInTotal) actions are already waiting for the user.")
        }

        let heldAction = HeldAction(
            id: identicalAction?.id ?? UUID(), automationID: automationID, runID: runID,
            toolName: toolName, toolInput: toolInput, toolFingerprint: toolFingerprint,
            createdAt: now, expiresAt: expiresAt, state: .waiting
        )
        let previousActions = actions
        actions.removeAll { $0.id == heldAction.id }
        actions.append(heldAction)
        guard save() else {
            actions = previousActions
            return .notHeld("Wisp couldn't save it.")
        }
        return .held(heldAction.id)
    }

    // MARK: - Running one

    /// Marks it as running on disk, then hands out its only ticket. Nil when it isn't waiting any
    /// more, has expired, or the mark couldn't be written; nothing may run without the ticket.
    func beginRunning(actionID: UUID, withEditedTexts editedTexts: [String: String] = [:]) -> HeldActionTicket? {
        guard let index = actions.firstIndex(where: { $0.id == actionID }),
              actions[index].state == .waiting, actions[index].expiresAt > currentDate() else { return nil }
        let previousAction = actions[index]
        let runningAction = HeldAction(
            id: previousAction.id, automationID: previousAction.automationID, runID: previousAction.runID,
            toolName: previousAction.toolName,
            toolInput: EditableConfirmationFields.applyingEdits(
                editedTexts, toToolInput: previousAction.toolInput, toolNamed: previousAction.toolName
            ).toolInput,
            toolFingerprint: previousAction.toolFingerprint,
            createdAt: previousAction.createdAt, expiresAt: previousAction.expiresAt, state: .running
        )
        actions[index] = runningAction
        guard save() else {
            actions[index] = previousAction
            return nil
        }
        return HeldActionTicket(runningAction)
    }

    /// Ends an action: its input goes, its outcome stays.
    func resolve(actionID: UUID, as outcome: HeldActionResult.Outcome, detail: String? = nil) {
        guard let heldAction = action(withID: actionID) else { return }
        finish(heldAction, as: outcome, detail: detail)
        save()
    }

    func markSeen(resultID: UUID) {
        guard let index = results.firstIndex(where: { $0.id == resultID }) else { return }
        results[index].needsLook = false
        save()
    }

    // MARK: - Cleaning up

    func removeExpired() {
        let now = currentDate()
        let expiredActions = actions.filter { $0.state == .waiting && $0.expiresAt <= now }
        guard !expiredActions.isEmpty else { return }
        for expiredAction in expiredActions { finish(expiredAction, as: .expired) }
        save()
    }

    func deleteAll(ofAutomationWithID automationID: UUID) {
        guard actions.contains(where: { $0.automationID == automationID })
            || results.contains(where: { $0.automationID == automationID }) else { return }
        actions.removeAll { $0.automationID == automationID }
        results.removeAll { $0.automationID == automationID }
        save()
    }

    private func finish(_ heldAction: HeldAction, as outcome: HeldActionResult.Outcome, detail: String? = nil) {
        actions.removeAll { $0.id == heldAction.id }
        // A merged action keeps its id, so an older outcome could share it.
        results.removeAll { $0.id == heldAction.id }
        results.insert(HeldActionResult(
            id: heldAction.id, automationID: heldAction.automationID, toolName: heldAction.toolName,
            outcome: outcome, detail: detail.map { String($0.prefix(200)) }, resolvedAt: currentDate(),
            needsLook: outcome == .failed || outcome == .refused
        ), at: 0)
        let oldestKeptDate = currentDate().addingTimeInterval(-HeldActionPolicy.resultRetention)
        results = Array(results.filter { $0.resolvedAt >= oldestKeptDate }.prefix(HeldActionPolicy.maximumResults))
    }

    // MARK: - Disk

    private struct SavedFile: Codable {
        var actions: [HeldAction]
        var results: [HeldActionResult]

        init(actions: [HeldAction], results: [HeldActionResult]) {
            self.actions = actions
            self.results = results
        }

        /// One entry that can't be read is dropped on its own, not with the rest.
        init(from decoder: Decoder) throws {
            struct ReadableOrNil<Value: Decodable>: Decodable {
                let value: Value?
                init(from decoder: Decoder) throws { value = try? Value(from: decoder) }
            }
            let container = try decoder.container(keyedBy: CodingKeys.self)
            actions = try container.decodeIfPresent([ReadableOrNil<HeldAction>].self, forKey: .actions)?.compactMap(\.value) ?? []
            results = try container.decodeIfPresent([ReadableOrNil<HeldActionResult>].self, forKey: .results)?.compactMap(\.value) ?? []
        }
    }

    /// An unreadable file starts empty and is replaced by the next save. No copy is kept, unlike
    /// the other stores: it would hold private messages that nothing would ever clean up.
    private func load() {
        guard let fileData = try? Data(contentsOf: fileURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let savedFile = try? decoder.decode(SavedFile.self, from: fileData) else {
            print("⚠️ Held actions: could not read \(fileURL.lastPathComponent)")
            return
        }
        actions = savedFile.actions
        results = savedFile.results
        if actions.contains(where: { $0.state == .running }) {
            for index in actions.indices where actions[index].state == .running { actions[index].state = .mayHaveHappened }
            save()
        }
        removeExpired()
    }

    @discardableResult
    private func save() -> Bool {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try encoder.encode(SavedFile(actions: actions, results: results)).write(to: fileURL, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
            return true
        } catch {
            print("⚠️ Held actions: failed to save \(fileURL.lastPathComponent): \(error)")
            return false
        }
    }
}
