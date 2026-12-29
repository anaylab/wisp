//
//  JobSettingsTests.swift
//
//  A job owns its settings: the one-time copy from buddies, and what a run gets after the buddy
//  is changed or deleted. Real stores and the real toolkit, on temporary files.
//

import Foundation

@MainActor func jobSettingsSuite() {
    section("jobs: settings are the job's own")
    let sandbox = FileManager.default.temporaryDirectory.appendingPathComponent("job-settings-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: sandbox, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: sandbox) }
    let automationsFileURL = sandbox.appendingPathComponent("automations.json")
    let backupFileURL = sandbox.appendingPathComponent(AutomationSettingsCopier.backupFileName)
    let buddyStore = BuddyStore(buddiesFileURL: sandbox.appendingPathComponent("buddies.json"))
    let buddyMemory = BuddyMemoryStore(memoryDirectoryURL: sandbox.appendingPathComponent("buddy-memory"))
    let jobNotes = BuddyMemoryStore(memoryDirectoryURL: sandbox.appendingPathComponent("job-notes"))

    let haiku = BuddyModelChoice(providerKind: .anthropic, claudeModel: .haiku)
    let remindersOnly = BuddyToolAccess(allowedGroupIDs: [BuddyToolGroup.reminders.rawValue], allowedAppSlugs: ["gmail"])
    let buddyID = buddyStore.createBuddy(instruction: "watch deadlines", schedule: .daily(hour: 9, minute: 0), name: "Limits", runImmediately: false).id
    buddyStore.updateModelChoice(ofBuddyWithID: buddyID, to: haiku)
    buddyStore.updateToolAccess(ofBuddyWithID: buddyID, to: remindersOnly)
    buddyMemory.remember("Skip the band calendar", forBuddyWithID: buddyID)

    let automationStore = AutomationStore(fileURL: automationsFileURL)
    func addJob(_ name: String, buddyID: UUID?, trigger: AutomationTrigger = .manual) -> UUID {
        automationStore.add(Automation(
            name: name, buddyID: buddyID, trigger: trigger, action: .askBuddy(instruction: "Do it"), createdAt: Date()
        )).id
    }
    let manualJobID = addJob("Manual", buddyID: buddyID)
    let scheduledJobID = addJob("Scheduled", buddyID: buddyID, trigger: .schedule(AutomationSchedule(recurrence: .daily, hour: 8, minute: 0)))
    let wispJobID = addJob("Wisp's own", buddyID: nil)
    let originalFile = try? Data(contentsOf: automationsFileURL)

    func copyFromBuddies() -> [UUID] {
        AutomationSettingsCopier.copyIfNeeded(
            automationStore: automationStore, buddyStore: buddyStore, buddyMemory: buddyMemory, jobNotes: jobNotes
        )
    }
    func settings(of automationID: UUID) -> ResolvedAutomationSettings {
        let automation = automationStore.automation(withID: automationID)
        return AutomationSettingsResolver.resolve(automation?.settings, buddy: automation?.buddyID.flatMap { buddyStore.buddy(withID: $0) })
    }

    check("before the copy a job uses its buddy's settings", settings(of: manualJobID).modelChoice == haiku && settings(of: manualJobID).toolAccess == remindersOnly)
    let copiedIDs = copyFromBuddies()
    check("the copy covers the buddy's jobs and no others", Set(copiedIDs) == [manualJobID, scheduledJobID] && automationStore.automation(withID: wispJobID)?.settings == nil)
    check("automations.json was backed up first, unchanged", originalFile != nil && (try? Data(contentsOf: backupFileURL)) == originalFile)
    let backupPermissions = (try? FileManager.default.attributesOfItem(atPath: backupFileURL.path))?[.posixPermissions] as? Int
    check("…readable only by the user", backupPermissions == 0o600)
    check("a job run by hand starts at ask me, the rest at read-only",
          automationStore.automation(withID: manualJobID)?.settings?.approvalLevel == .askMe
          && automationStore.automation(withID: scheduledJobID)?.settings?.approvalLevel == .readOnly)
    check("notes are copied to each job", jobNotes.facts(ofBuddyWithID: manualJobID) == ["Skip the band calendar"] && jobNotes.facts(ofBuddyWithID: scheduledJobID) == ["Skip the band calendar"])

    jobNotes.forgetExactFact("Skip the band calendar", forBuddyWithID: scheduledJobID)
    let recordFileURL = sandbox.appendingPathComponent(AutomationSettingsCopier.recordFileName)
    let filesAfterFirstCopy = [automationsFileURL, recordFileURL, backupFileURL].map { try? Data(contentsOf: $0) }
    let secondCopy = copyFromBuddies()
    check("running it twice changes nothing",
          secondCopy.isEmpty && [automationsFileURL, recordFileURL, backupFileURL].map { try? Data(contentsOf: $0) } == filesAfterFirstCopy
          && jobNotes.facts(ofBuddyWithID: scheduledJobID).isEmpty)
    check("the buddy is untouched", buddyStore.buddy(withID: buddyID)?.toolAccess == remindersOnly && buddyMemory.facts(ofBuddyWithID: buddyID).count == 1)

    // What a run really gets, for both kinds of run.
    let toolNames = ["create_reminder", "send_imessage", "browser_task", "run_shortcut", "read_screen_text", "get_current_time"]
    func permittedTools(of automationID: UUID, isUnattended: Bool) -> [String] {
        let automation = automationStore.automation(withID: automationID)
        let toolkit = AutomationRunToolkit.toolkit(
            buddy: automation?.buddyID.flatMap { buddyStore.buddy(withID: $0) },
            toolAccess: settings(of: automationID).toolAccess,
            modelSendsDataOffThisMachine: true,
            isUnattended: isUnattended,
            approvalLevel: automation.map(AutomationSettingsResolver.approvalLevel(of:)) ?? .readOnly
        )
        return toolNames.filter(toolkit.permits)
    }
    let settingsBefore = [manualJobID, scheduledJobID].map(settings(of:))
    let attendedToolsBefore = permittedTools(of: manualJobID, isUnattended: false)
    let unattendedToolsBefore = permittedTools(of: scheduledJobID, isUnattended: true)
    check("the limits really limit", attendedToolsBefore.contains("create_reminder") && !attendedToolsBefore.contains("browser_task"))

    // Loosening the buddy doesn't loosen its jobs.
    buddyStore.updateModelChoice(ofBuddyWithID: buddyID, to: nil)
    buddyStore.updateToolAccess(ofBuddyWithID: buddyID, to: nil)
    check("changing the buddy changes neither", [manualJobID, scheduledJobID].map(settings(of:)) == settingsBefore)

    // A job that somehow has no settings gets them just before its buddy goes.
    buddyStore.updateToolAccess(ofBuddyWithID: buddyID, to: remindersOnly)
    let lateJobID = addJob("Late", buddyID: buddyID)
    buddyStore.willDeleteBuddy = { _ = copyFromBuddies() }
    buddyStore.deleteBuddy(withID: buddyID)
    check("the buddy is gone", buddyStore.buddy(withID: buddyID) == nil)
    check("removing a buddy changes neither its jobs' model nor their tool limits", [manualJobID, scheduledJobID].map(settings(of:)) == settingsBefore)
    check("…nor the tools a run is given",
          permittedTools(of: manualJobID, isUnattended: false) == attendedToolsBefore
          && permittedTools(of: scheduledJobID, isUnattended: true) == unattendedToolsBefore)
    check("a job without settings is copied before its buddy is deleted", settings(of: lateJobID).toolAccess == remindersOnly)
    check("the job's notes outlive the buddy", jobNotes.facts(ofBuddyWithID: manualJobID) == ["Skip the band calendar"])

    // Resolving.
    var unknownModel = AutomationJobSettings()
    unknownModel.model = .init(providerKind: "someFutureCloud", claudeModel: nil)
    check("a model this version doesn't know is a problem, not a fallback", AutomationSettingsResolver.resolve(unknownModel, buddy: nil).modelProblem != nil)
    let sameAsWisp = AutomationSettingsResolver.resolve(AutomationJobSettings(), buddy: nil)
    check("empty settings mean same as Wisp", sameAsWisp.modelChoice == nil && sameAsWisp.cloudProvider(wispProvider: .localOllama) == nil
          && sameAsWisp.cloudProvider(wispProvider: .anthropic) == .anthropic)

    // A buddy's chat is only shared with a job on the same provider.
    let localBuddyID = buddyStore.createBuddy(instruction: "x", schedule: .daily(hour: 9, minute: 0), name: "Local", runImmediately: false).id
    let localBuddy = buddyStore.buddy(withID: localBuddyID)
    var cloudJob = AutomationJobSettings()
    cloudJob.setModelChoice(haiku)
    func continues(_ settings: AutomationJobSettings) -> Bool {
        AutomationSettingsResolver.continuesBuddyThread(
            outputs: [.buddyThreadMessage], settings: AutomationSettingsResolver.resolve(settings, buddy: localBuddy), buddy: localBuddy, wispProvider: .localOllama
        )
    }
    check("a cloud job never reads a local buddy's chat", !continues(cloudJob) && continues(AutomationJobSettings()))
}
