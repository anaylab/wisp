//
//  HeldActionFlowTests.swift
//
//  An action saved by a job's run and approved later: the real registry, run loop, broker, store and
//  approver, with stub tools in place of Messages and Reminders. Nothing is ever sent.
//

import Foundation

@MainActor func heldActionFlowSuite() async {
    section("jobs: approvals that wait")
    let sandbox = FileManager.default.temporaryDirectory.appendingPathComponent("held-flow-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: sandbox, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: sandbox) }

    final class Clock { var now = Date() }
    let clock = Clock()
    let store = HeldActionStore(fileURL: sandbox.appendingPathComponent("held-actions.json"), currentDate: { clock.now })
    let automationStore = AutomationStore(fileURL: sandbox.appendingPathComponent("automations.json"))
    let buddyStore = BuddyStore(buddiesFileURL: sandbox.appendingPathComponent("buddies.json"))
    let notes = BuddyMemoryStore(memoryDirectoryURL: sandbox.appendingPathComponent("notes"))
    let registry = AgentToolRegistry.makeEmptyForTesting()
    let liveCard = StubBroker(decision: .approved)
    registry.setPermissionBroker(liveCard)

    final class Sent { var inputs: [JSONValue] = []; var preparations = 0; var reply = "Sent." }
    let sent = Sent()
    func registerMessageTool(_ toolDefinition: BuddyToolDefinition = definition("send_imessage", .writing(.network))) {
        registry.register(toolDefinition, preparingInputWith: { input in
            sent.preparations += 1
            guard case .object(var fields) = input, fields["to"] == .string("mom") else { return .finished("No contact named that. Did you mean Maya Lee?") }
            fields["to"] = .string("Jane Doe"); fields["handle"] = .string("+15550100")
            return .ready(.object(fields))
        }, implementation: { input in sent.inputs.append(input); return sent.reply })
    }
    registerMessageTool()

    func addJob(_ level: AutomationApprovalLevel?, access: BuddyToolAccess? = nil) -> UUID {
        var settings = AutomationJobSettings()
        settings.approvalLevel = level
        settings.setToolAccess(access)
        var job = Automation(name: "Text mom", buddyID: nil, trigger: .schedule(AutomationSchedule(recurrence: .daily, hour: 8, minute: 0)),
                             action: .askBuddy(instruction: "Text mom"), createdAt: Date())
        job.settings = settings
        return automationStore.add(job).id
    }
    func problem(_ jobID: UUID, _ toolName: String) -> String? {
        HeldActionRules.problem(automationID: jobID, toolName: toolName, automationStore: automationStore, buddyStore: buddyStore)
    }
    func broker(for jobID: UUID, isCloud: Bool = false) -> HoldingToolPermissionBroker {
        HoldingToolPermissionBroker(automationID: jobID, runID: UUID(), hidesLocalDetails: isCloud, store: store, registry: registry,
                                    problem: { problem(jobID, $0) })
    }
    func message(_ words: String, to name: String = "mom") -> JSONValue { .object(["to": .string(name), "message": .string(words)]) }
    func allow(_ actionID: UUID, edits: [String: String] = [:]) async -> String? {
        await HeldActionApprover.allow(actionID: actionID, editedTexts: edits, store: store, registry: registry,
                                       problem: { problem($0.automationID, $0.toolName) })
    }
    let jobID = addJob(.askMe)

    // A real run: the model asks to text mom, the action is saved, the run ends.
    let provider = ScriptedProvider(turns: [
        BuddyChatTurn(text: "", toolUses: [toolCall("t1", "send_imessage", message("on my way"))], stopReason: .toolUse),
        BuddyChatTurn(text: "It's waiting for you.", stopReason: .endTurn),
    ])
    var toolkit = AgentRunToolkit()
    toolkit.permissionBroker = broker(for: jobID)
    var steps: [AgentStepRecord] = []
    let outcome = try? await AgentTurnRunner(modelProvider: provider, toolRegistry: registry, toolkit: toolkit, speakConfirmation: { _ in }).run(
        userText: "text mom", images: [], systemPrompt: "sys", conversationHistory: [], onNarration: { _ in }, onStep: { steps.append($0) })
    let prepared = JSONValue.object(["to": .string("Jane Doe"), "handle": .string("+15550100"), "message": .string("on my way")])
    check("the run ends with the action saved, prepared and unsent",
          outcome?.terminalText == "It's waiting for you." && store.actions.map(\.toolInput) == [prepared] && sent.inputs.isEmpty)
    check("nobody was asked", liveCard.askedAbout.isEmpty, liveCard.askedAbout.description)
    check("the run's steps don't hold the words or the number",
          !steps.isEmpty && !"\(steps)".contains("on my way") && !"\(steps)".contains("+15550100"), "\(steps)")

    // An hour later.
    clock.now += 3600
    let firstID = store.actions[0].id
    let preparationsBefore = sent.preparations
    let line = await allow(firstID)
    check("Allow runs exactly the saved input, without preparing it again",
          line == nil && sent.inputs == [prepared] && sent.preparations == preparationsBefore)
    check("the outcome is recorded", store.actions.isEmpty && store.results.first?.outcome == .done)
    _ = await allow(firstID)
    check("a second click does nothing", sent.inputs.count == 1)

    func saveOne(_ words: String, for heldJobID: UUID) async -> UUID? {
        _ = await registry.invoke(name: "send_imessage", input: message(words), askingWith: broker(for: heldJobID))
        return store.actions(ofAutomationWithID: heldJobID).first?.id
    }

    if let editedID = await saveOne("on my way", for: jobID) {
        // Both carry the edits: which click gets in first isn't fixed.
        let edits = ["message": "leaving now", "handle": "+15550999", "to": "Boss"]
        async let first = allow(editedID, edits: edits)
        async let second = allow(editedID, edits: edits)
        _ = await (first, second)
        check("two clicks at once send one message, with the edit and the same person",
              sent.inputs.count == 2 && sent.inputs.last == .object(["to": .string("Jane Doe"), "handle": .string("+15550100"), "message": .string("leaving now")]))
    } else { check("an action was saved to edit", false) }

    if let expiredID = await saveOne("too late", for: jobID) {
        clock.now += 24 * 3600
        _ = await allow(expiredID)
        check("a day later it has expired and doesn't run", sent.inputs.count == 2 && store.results.first?.outcome == .expired)
    } else { check("an action was saved to expire", false) }

    if let changedID = await saveOne("changed tool", for: jobID) {
        registerMessageTool(BuddyToolDefinition(name: "send_imessage", description: "now does something else", inputSchema: .object([:]), metadata: .writing(.network)))
        _ = await allow(changedID)
        check("a changed tool is refused, and says why", sent.inputs.count == 2 && store.results.first?.outcome == .refused && store.results.first?.needsLook == true)
        registerMessageTool()
    } else { check("an action was saved before the tool changed", false) }

    // The job's limits, checked again at the click.
    for (name, change) in [
        ("set to only read", { (settings: inout AutomationJobSettings) in settings.approvalLevel = .readOnly }),
        ("without Messages", { (settings: inout AutomationJobSettings) in settings.setToolAccess(BuddyToolAccess(allowedGroupIDs: [BuddyToolGroup.reminders.rawValue])) }),
    ] as [(String, (inout AutomationJobSettings) -> Void)] {
        let limitedJobID = addJob(.askMe)
        let heldID = await saveOne(name, for: limitedJobID)
        var newSettings = automationStore.automation(withID: limitedJobID)?.settings ?? AutomationJobSettings()
        change(&newSettings)
        automationStore.setSettings([limitedJobID: newSettings])
        if let heldID { _ = await allow(heldID) }
        check("a job now \(name) can't run what it saved", heldID != nil && sent.inputs.count == 2 && store.results.first?.outcome == .refused)
        check("…or save more", await saveOne("again", for: limitedJobID) == nil)
    }
    check("a deleted job can't either", problem(UUID(), "send_imessage") != nil)

    // A tool that reports trouble in words is a failure, shown to the user and not retried.
    sent.reply = "i couldn't work out who to send that to."
    if let failingID = await saveOne("fails", for: jobID) {
        _ = await allow(failingID)
        check("a failed send is shown as failed", store.results.first?.outcome == .failed && store.needsTheUser, "\(String(describing: store.results.first))")
        _ = await allow(failingID)
        check("…and never retried", sent.inputs.count == 3)
    } else { check("an action was saved to fail", false) }

    sent.reply = "added \"Call Sam. but not late\" to the School list."
    if let oddTitleID = await saveOne("odd title", for: jobID) {
        _ = await allow(oddTitleID)
        check("words inside a success don't make it a failure", store.results.first?.outcome == .done && sent.inputs.count == 4)
    } else { check("an action was saved with an odd title", false) }

    if let declinedID = await saveOne("no thanks", for: jobID) {
        HeldActionApprover.decline(actionID: declinedID, note: " Don't text on weekends ", store: store, notes: notes)
        check("No sends nothing and keeps the note for next time",
              sent.inputs.count == 4 && store.action(withID: declinedID) == nil && notes.facts(ofBuddyWithID: jobID) == ["Don't text on weekends"])
    } else { check("an action was saved to decline", false) }

    // Contacts stay on this Mac.
    let cloudMiss = await registry.invoke(name: "send_imessage", input: message("hi", to: "may"), askingWith: broker(for: jobID, isCloud: true))
    let localMiss = await registry.invoke(name: "send_imessage", input: message("hi", to: "may"), askingWith: broker(for: jobID))
    check("a cloud run isn't told who is in Contacts", !cloudMiss.content.contains("Maya") && localMiss.content.contains("Maya"))

    // Which tools a run gets.
    func permits(_ toolName: String, _ level: AutomationApprovalLevel, isUnattended: Bool = true, access: BuddyToolAccess? = nil, holds: Bool = true) -> Bool {
        AutomationRunToolkit.toolkit(buddy: nil, toolAccess: access, modelSendsDataOffThisMachine: false, isUnattended: isUnattended,
                                     approvalLevel: level, holdingBroker: holds ? broker(for: jobID) : nil).permits(toolName)
    }
    check("Ask me adds only messages and reminders", permits("send_imessage", .askMe) && permits("create_reminder", .askMe)
          && !["run_shortcut", "browser_task", "delete_reminder", "delegate_coding_task", "evil__send_imessage"].contains { permits($0, .askMe) })
    check("Only read adds nothing, by hand or not", !permits("send_imessage", .readOnly) && !permits("send_imessage", .readOnly, isUnattended: false))
    check("a test run adds nothing", !permits("send_imessage", .askMe, holds: false))
    check("the job's tool limits still apply", !permits("send_imessage", .askMe, access: BuddyToolAccess(allowedGroupIDs: [BuddyToolGroup.reminders.rawValue])))
}
