//
//  HidingBuddiesTests.swift
//
//  Hiding Buddies end to end on temporary files: what the conversion saves, that a failure leaves
//  Buddies in place, that doing it twice changes nothing, and what the app shows and runs after.
//

import Foundation

@MainActor func hidingBuddiesSuite() {
    section("jobs: hiding Buddies")
    let sandbox = FileManager.default.temporaryDirectory.appendingPathComponent("hiding-buddies-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: sandbox, withIntermediateDirectories: true)
    let wasHidden = WispBuddiesPreference.isHiddenNow
    WispBuddiesPreference.shared.setHidden(false)
    defer {
        WispBuddiesPreference.shared.setHidden(wasHidden)
        try? FileManager.default.removeItem(at: sandbox)
    }
    let buddiesFileURL = sandbox.appendingPathComponent("buddies.json")
    let automationsFileURL = sandbox.appendingPathComponent("automations.json")
    let buddyStore = BuddyStore(buddiesFileURL: buddiesFileURL)
    let buddyMemory = BuddyMemoryStore(memoryDirectoryURL: sandbox.appendingPathComponent("buddy-memory"))
    let jobNotes = BuddyMemoryStore(memoryDirectoryURL: sandbox.appendingPathComponent("job-notes"))
    let automationStore = AutomationStore(fileURL: automationsFileURL)
    let daily = AutomationTrigger.schedule(AutomationSchedule(recurrence: .daily, hour: 8, minute: 0))

    let remindersOnly = BuddyToolAccess(allowedGroupIDs: [BuddyToolGroup.reminders.rawValue])
    let repeating = buddyStore.createBuddy(instruction: "Watch deadlines", schedule: .daily(hour: 9, minute: 0),
                                           toolAccess: remindersOnly, personality: BuddyPersonality.allCases.first, name: "Repeats", runImmediately: false)
    let hidden = buddyStore.createBuddy(instruction: "x", schedule: .once, name: "Hidden", runImmediately: false)
    buddyStore.setHidden(buddyWithID: hidden.id, isHidden: true)
    buddyMemory.remember("Skip band", forBuddyWithID: repeating.id)
    func add(_ name: String, buddyID: UUID?, trigger: AutomationTrigger, outputs: [AutomationOutput] = [.notchCard]) -> UUID {
        automationStore.add(Automation(name: name, buddyID: buddyID, trigger: trigger, action: .askBuddy(instruction: "Do it"), outputs: outputs, createdAt: Date())).id
    }
    let hiddenScheduledID = add("Hidden, scheduled", buddyID: hidden.id, trigger: daily)
    let hiddenManualID = add("Hidden, by hand", buddyID: hidden.id, trigger: .manual)
    let chatOnlyID = add("Chat only", buddyID: repeating.id, trigger: .manual, outputs: [.buddyThreadMessage])
    let wispJobID = add("Wisp's own", buddyID: nil, trigger: daily)

    var hideCount = 0
    let runner = BuddyToJobRunner(
        automationStore: automationStore, buddyStore: buddyStore, buddyMemory: buddyMemory, jobNotes: jobNotes,
        fileNames: { $0 == repeating.id ? ["style.md"] : [] }, groupNames: { [] }, workflows: { [] },
        pauseJob: { automationStore.setEnabled(false, forAutomationID: $0) }, hideBuddies: { hideCount += 1 }
    )
    func contents(_ fileURL: URL) -> Data? { try? Data(contentsOf: fileURL) }
    let buddiesFileBefore = contents(buddiesFileURL)
    let automationsFileBefore = contents(automationsFileURL)

    // Looking.
    let snapshot = runner.snapshot()
    _ = BuddyToJobPolicy.review(of: snapshot)
    check("reading the review changes nothing", contents(automationsFileURL) == automationsFileBefore && contents(buddiesFileURL) == buddiesFileBefore && hideCount == 0)

    // Failing: a folder the backup can't be written to.
    let backupFileURL = sandbox.appendingPathComponent(BuddyToJobRunner.backupFileName)
    let blockedStore = AutomationStore(fileURL: sandbox.appendingPathComponent("blocked/automations.json"))
    try? FileManager.default.createDirectory(at: sandbox.appendingPathComponent("blocked"), withIntermediateDirectories: true)
    blockedStore.add(Automation(name: "Safe", buddyID: hidden.id, trigger: daily, action: .askBuddy(instruction: "x"), createdAt: Date()))
    let blockedFileBefore = contents(blockedStore.fileURL)
    try? FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: sandbox.appendingPathComponent("blocked").path)
    var blockedRunner = runner
    blockedRunner.automationStore = blockedStore
    let blockedResult = blockedRunner.convert(choices: BuddyToJobChoices())
    try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: sandbox.appendingPathComponent("blocked").path)
    var didFail = false
    if case .failure = blockedResult { didFail = true }
    check("without a backup nothing changes and Buddies stay", didFail && hideCount == 0 && contents(blockedStore.fileURL) == blockedFileBefore
          && blockedStore.automations.first?.isEnabled == true)

    // Confirming.
    var choices = BuddyToJobPolicy.suggestedChoices(for: snapshot)
    choices.filesJobIDs = [repeating.id]
    var didSucceed = false
    if case .success = runner.convert(choices: choices) { didSucceed = true }
    let saved = AutomationStore(fileURL: automationsFileURL)
    let madeJobs = saved.automations.filter { $0.legacyOrigin == .buddyJob(repeating.id) }
    let voiceLine = BuddyPersonality.allCases.first?.personaLine ?? "?"
    check("confirming hides Buddies once", didSucceed && hideCount == 1)
    check("jobs were backed up first, unchanged", contents(backupFileURL) == automationsFileBefore)
    check("a repeating buddy gets exactly one job, with its limits and notes", madeJobs.count == 1
          && AutomationSettingsResolver.resolve(madeJobs.first?.settings, buddy: nil).toolAccess == remindersOnly && jobNotes.facts(ofBuddyWithID: madeJobs.first?.id ?? UUID()) == ["Skip band"])
    check("…its style and the files that were ticked", madeJobs.first?.action == .askBuddy(instruction: "Watch deadlines\n\n" + voiceLine)
          && madeJobs.first?.settings?.filesBuddyID == repeating.id)
    check("each schedule fires once: the job has it, not the buddy", madeJobs.first?.isEnabled == true
          && buddyStore.buddyIDsWhoseSchedulesAreOwnedByAutomations.contains(repeating.id))
    check("a hidden buddy's schedule is paused, its manual job isn't", saved.automation(withID: hiddenScheduledID)?.isEnabled == false
          && saved.automation(withID: hiddenManualID)?.isEnabled == true)
    check("a chat-only job also shows in the notch", saved.automation(withID: chatOnlyID)?.outputs == [.buddyThreadMessage, .notchCard])
    check("a job without a buddy doesn't get one", saved.automation(withID: wispJobID)?.buddyID == nil && saved.automation(withID: wispJobID)?.settings == nil)
    check("no buddy was edited or deleted", contents(buddiesFileURL) == buddiesFileBefore && buddyStore.buddies.count == 2)

    // Again, after the user switched the paused job back on.
    automationStore.setEnabled(true, forAutomationID: hiddenScheduledID)
    let filesAfterFirst = [automationsFileURL, backupFileURL, sandbox.appendingPathComponent(BuddyToJobRunner.recordFileName)].map(contents)
    choices.voiceLineJobIDs = Set(automationStore.automations.map(\.id))
    _ = runner.convert(choices: choices)
    check("running it twice changes nothing", [automationsFileURL, backupFileURL, sandbox.appendingPathComponent(BuddyToJobRunner.recordFileName)].map(contents) == filesAfterFirst)

    // MARK: What the app shows and runs

    section("app: with Buddies hidden")
    let router = WispWindowRouter.shared
    func sections(hidden: Bool, advanced: Bool = false) -> [WispSection] { WispSection.visibleSections(advancedEnabled: advanced, buddiesHidden: hidden) }
    check("Buddies are a section only while shown", !sections(hidden: true).contains(.buddies) && sections(hidden: false).contains(.buddies))
    check("the Buddies page lands on a new chat", router.resolvedPage(.buddies, advancedEnabled: true, buddiesHidden: true) == .home)
    check("past chats exist only then", router.resolvedPage(.pastBuddyChats, advancedEnabled: true, buddiesHidden: true) == .pastBuddyChats
          && router.resolvedPage(.pastBuddyChats, advancedEnabled: true, buddiesHidden: false) == .buddies)
    for isHidden in [true, false] {
        for isAdvanced in [false, true] {
            let listed = sections(hidden: isHidden, advanced: isAdvanced).flatMap { $0.pages(buddiesHidden: isHidden) }
            let expected = WispPage.allCases.filter { page in
                !(isHidden && page == .buddies) && !(!isHidden && page == .pastBuddyChats) && (isAdvanced || !page.isHiddenWhenAdvancedIsOff)
            }
            check("every page is listed in exactly one place (Buddies hidden \(isHidden), advanced \(isAdvanced))",
                  Set(listed).count == listed.count && Set(listed) == Set(expected))
        }
    }

    // MARK: The chat-first window

    let pastChatID = UUID()
    router.select(.mail)
    router.select(.general)
    router.select(.model)
    router.leaveSidebarList()
    check("Back from Settings returns to the page before it", router.selectedPage == .mail)
    router.openChat(pastChatID)
    router.select(.general)
    router.leaveSidebarList()
    check("…and to the past chat that was open", router.selectedPage == .chat && router.openChatID == pastChatID)
    router.select(WispPage.chat)
    check("asking for Chat shows the open one, not the past one", router.openChatID == nil)
    router.select(.workflows)
    router.select(.mail)
    router.select(WispSection.jobs)
    check("a section reopens on its last page", router.selectedPage == .workflows)
    router.select(.home)

    check("a buddy is shown until they are hidden", buddyStore.shownBuddy(withID: repeating.id)?.id == repeating.id)
    WispBuddiesPreference.shared.setHidden(true)
    check("hidden, no face and no list", buddyStore.shownBuddy(withID: repeating.id) == nil && buddyStore.shownBuddies.isEmpty && buddyStore.buddies.count == 2)
    check("a buddy's chat isn't named as a place", AutomationDisplayText.outputsList([.buddyThreadMessage, .notchCard]) == AutomationDisplayText.outputsList([.notchCard]))
    var draft = AutomationDraft(from: automationStore.automation(withID: chatOnlyID)!)
    draft.outputs = [.buddyThreadMessage]
    check("a new job is Wisp's own and still has somewhere to answer", draft.withoutBuddy.buddyID == nil && draft.withoutBuddy.outputs == [.notchCard])
    WispBuddiesPreference.shared.setHidden(false)
    check("the setting brings them back", buddyStore.shownBuddies.count == 2 && AutomationDisplayText.outputsList([.buddyThreadMessage]) != "Nowhere yet")

    // MARK: Past chats

    let groupID = UUID(), deletedID = UUID(), start = Date(timeIntervalSince1970: 1_800_000_000)
    func exchange(_ minutes: Double, _ text: String, answer: String?, threadID: UUID? = nil) -> BuddyThreadExchange {
        BuddyThreadExchange(taskID: UUID(), startedAt: start.addingTimeInterval(minutes * 60), origin: .message, userText: text, answerText: answer, threadID: threadID)
    }
    let chats = PastBuddyChats.all(
        exchangesByBuddyID: [
            repeating.id: [exchange(0, "hi", answer: "hello"), exchange(5, "in the group", answer: "yes", threadID: groupID)],
            deletedID: [exchange(2, "still here?", answer: nil)],
        ],
        buddyNames: [repeating.id: "Repeats"],
        groups: [BuddyGroup(id: groupID, name: "Team", memberIDs: [repeating.id], leadID: nil, createdAt: start)],
        messagesByGroupID: [groupID: [
            BuddyGroupMessage(id: UUID(), author: .user, text: "in the group", createdAt: start.addingTimeInterval(300)),
            BuddyGroupMessage(id: UUID(), author: .buddy(repeating.id), text: "yes", createdAt: start.addingTimeInterval(310)),
        ]]
    )
    check("past chats: newest first, groups once, a deleted buddy's kept", chats.map(\.title) == ["Team", "Deleted buddy", "Repeats"])
    check("…with both sides, and a missing answer said so", chats[2].messages.map(\.text) == ["hi", "hello"] && chats[2].messages.map(\.speaker) == [nil, "Repeats"]
          && chats[1].messages.last?.text == "No answer.")
    let written = "**Physics report**\n- due *tonight*"
    let answer = PastBuddyChat.Message(id: "a", speaker: "Repeats", text: written, date: start).styledText
    let boldText = answer.runs.filter { $0.inlinePresentationIntent?.contains(.stronglyEmphasized) == true }.map { String(answer[$0.range].characters) }
    check("…an answer's bold is bold, without the asterisks", String(answer.characters) == "Physics report\n- due tonight" && boldText == ["Physics report"])
    check("…and the user's own words stay as typed", String(PastBuddyChat.Message(id: "q", speaker: nil, text: written, date: start).styledText.characters) == written)

    // MARK: Answers in History and Chat

    func shownAnswer(_ text: String?, title: String = "Send a text") -> String {
        AgentTaskRecord(title: title, kind: .background, finalText: text).displayedAnswer
    }
    check("History hides Wisp's own tags", shownAnswer("Waiting for your OK.\n\n[POINT:none]") == "Waiting for your OK.")
    check("…but keeps other bracketed text", shownAnswer("See [1] and [POINTS: 5].") == "See [1] and [POINTS: 5].")
    check("…shows the line of an answer that was only spoken", shownAnswer("[SAY: All done.] [POINT:none]") == "All done.")
    check("…and is empty when nothing was said", shownAnswer("[POINT:none]").isEmpty && shownAnswer(nil).isEmpty)
    check("…and dictated text stays as typed", shownAnswer("write [POINT:none]", title: AgentTaskRecord.dictationTitlePrefix + "Notes") == "write [POINT:none]")
}
