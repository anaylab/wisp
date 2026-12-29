//
//  BuddyToJobRunner.swift
//  leanring-buddy
//
//  The app half of hiding Buddies. `snapshot` reads the stores for the review; `convert` runs only
//  when the user confirms it. In order: back up automations.json, make the jobs that are missing,
//  copy settings, apply the user's choices, read the file back to check, and only then hide
//  Buddies. If any step fails, Buddies stay and the message says so.
//
//  It never edits or deletes a buddy, a chat, a note or a file, and never calls `deleteBuddy`.
//  Converted jobs are listed in `buddies-to-jobs.json`, so doing it again changes nothing.
//

import Foundation

@MainActor
struct BuddyToJobRunner {
    static let backupFileName = "automations.before-hiding-buddies.json"
    static let recordFileName = "buddies-to-jobs.json"

    private struct Record: Codable {
        var convertedJobIDs: [UUID] = []
        var convertedAt: Date
    }

    struct Problem: Error, Equatable { let message: String }

    var automationStore: AutomationStore
    var buddyStore: BuddyStore
    var buddyMemory: BuddyMemoryStore
    var jobNotes: BuddyMemoryStore
    var fileNames: (UUID) -> [String]
    var groupNames: () -> [String]
    var workflows: () -> [BuddyToJobSnapshot.Workflow]
    var pauseJob: (UUID) -> Void
    var hideBuddies: () -> Void

    static var live: BuddyToJobRunner {
        BuddyToJobRunner(
            automationStore: .shared,
            buddyStore: .shared,
            buddyMemory: .shared,
            jobNotes: AutomationNotes.store,
            fileNames: { BuddyFileLibrary.shared.attachments(ofBuddyWithID: $0).map(\.fileName) },
            groupNames: { BuddyGroupStore.shared.orderedGroups().map(\.name) },
            workflows: {
                WorkflowStore.shared.workflows.map { workflow in
                    BuddyToJobSnapshot.Workflow(
                        title: workflow.title, buddyStepCount: workflow.graph.nodes.filter { $0.kind == .buddy }.count
                    )
                }
            },
            pauseJob: { AutomationEngine.shared.setPaused(true, forAutomationID: $0) },
            hideBuddies: { WispBuddiesPreference.shared.setHidden(true) }
        )
    }

    // MARK: - Reading

    func snapshot() -> BuddyToJobSnapshot {
        let buddies = buddyStore.buddies
        let wispProvider = BuddyChatProviderSelection.current
        return BuddyToJobSnapshot(
            buddies: buddies.map { buddy in
                let voiceLines = [buddy.specialty?.personaLine, buddy.personality?.personaLine].compactMap { $0 }
                return BuddyToJobSnapshot.Buddy(
                    id: buddy.id,
                    name: buddy.name,
                    isHidden: buddy.isHiddenInList,
                    needsJob: buddyNeedsJob(buddy),
                    voiceLine: voiceLines.isEmpty ? nil : voiceLines.joined(separator: " "),
                    fileNames: fileNames(buddy.id),
                    handsOffTo: buddy.handOffs.compactMap { buddyStore.buddy(withID: $0.targetBuddyID)?.name },
                    hasBackupModels: !buddy.backupModels.isEmpty,
                    usesClaudeCodeSession: buddy.runtimeKind == .claudeCodeSession
                )
            },
            jobs: automationStore.automations.map { automation in
                var instruction: String?
                if case .askBuddy(let savedInstruction) = automation.action { instruction = savedInstruction }
                let owner = automation.buddyID.flatMap { buddyStore.buddy(withID: $0) }
                return BuddyToJobSnapshot.Job(
                    id: automation.id,
                    name: automation.name,
                    ownerID: automation.buddyID,
                    instruction: instruction,
                    isBuddysOwnJob: automation.buddyID.map { automation.legacyOrigin == .buddyJob($0) } ?? false,
                    // JobsEngine's two run on its own timers, whether or not their buddy is hidden.
                    runsOnItsOwn: automation.trigger != .manual && !automation.isDrivenByJobsEngine,
                    isEnabled: automation.isEnabled,
                    onlyAnswersInChat: automation.outputs == [.buddyThreadMessage],
                    cloudModelName: AutomationSettingsResolver.resolve(automation.settings, buddy: owner)
                        .cloudProvider(wispProvider: wispProvider)?.displayName
                )
            },
            groupNames: groupNames(),
            workflows: workflows(),
            convertedJobIDs: Set(loadRecord()?.convertedJobIDs ?? [])
        )
    }

    /// Repeats by itself with no job doing it. Deleting a buddy's job turns its repeat off, so a
    /// deleted job doesn't come back through here.
    private func buddyNeedsJob(_ buddy: WispBuddy) -> Bool {
        buddy.schedule.isRepeating && !automationStore.automations.contains { $0.legacyOrigin == .buddyJob(buddy.id) }
    }

    // MARK: - Converting

    func convert(choices: BuddyToJobChoices, now: Date = Date()) -> Result<Void, Problem> {
        guard backUpOnce() else {
            return .failure(Problem(message: "Wisp couldn't back up your jobs, so nothing changed."))
        }

        var newJobIDs: [UUID: UUID] = [:]
        for buddy in buddyStore.buddies where buddyNeedsJob(buddy) {
            guard let newJob = newJob(for: buddy, now: now) else { continue }
            newJobIDs[buddy.id] = automationStore.add(newJob).id
            // The job runs it from here on, so the buddy's own schedule must not run it too.
            buddyStore.buddyIDsWhoseSchedulesAreOwnedByAutomations.insert(buddy.id)
        }

        AutomationSettingsCopier.copyIfNeeded(
            automationStore: automationStore, buddyStore: buddyStore, buddyMemory: buddyMemory, jobNotes: jobNotes, now: now
        )

        // Without its own settings a job would lose the buddy's model and tool limits.
        let jobsWithoutSettings = automationStore.automations.filter { job in
            job.settings == nil && job.buddyID.flatMap { buddyStore.buddy(withID: $0) } != nil
        }
        guard jobsWithoutSettings.isEmpty else {
            return .failure(Problem(message: "Wisp couldn't copy a buddy's settings to its jobs, so Buddies are still here."))
        }

        let edits = BuddyToJobPolicy.edits(for: snapshot(), choices: choices, newJobIDs: newJobIDs)
        for edit in edits {
            guard var job = automationStore.automation(withID: edit.jobID) else { continue }
            if let instruction = edit.instruction { job.action = .askBuddy(instruction: instruction) }
            if let filesBuddyID = edit.filesBuddyID {
                var settings = job.settings ?? AutomationJobSettings()
                settings.filesBuddyID = filesBuddyID
                job.settings = settings
            }
            if edit.addsNotchCard { job.outputs.append(.notchCard) }
            automationStore.update(job)
            if edit.pauses { pauseJob(edit.jobID) }
        }

        // Trust the file, not memory.
        let savedStore = AutomationStore(fileURL: automationStore.fileURL)
        let everyJobArrived = automationStore.automations.allSatisfy { job in
            guard let savedJob = savedStore.automation(withID: job.id) else { return false }
            return savedJob.action == job.action && savedJob.settings == job.settings
                && savedJob.outputs == job.outputs && savedJob.isEnabled == job.isEnabled
        }
        guard everyJobArrived else {
            return .failure(Problem(message: "Wisp couldn't save every job, so Buddies are still here. Try again."))
        }

        saveRecord(now: now)
        hideBuddies()
        return .success(())
    }

    private func newJob(for buddy: WispBuddy, now: Date) -> Automation? {
        AutomationMigrationPlanner.plan(
            from: AutomationLegacySnapshot(
                buddies: [WispBuddySnapshot(
                    id: buddy.id, name: buddy.name, instruction: buddy.instruction,
                    schedule: AutomationLegacyBuddySchedule(buddy.schedule), notifiesWhenFinished: buddy.notifiesWhenFinished
                )],
                alreadyMigrated: [.jobsCanvas, .jobsDailyChecklist]
            ),
            plannerBuddyID: StarterBuddyDefinition.plannerBuddyID,
            now: now
        ).first
    }

    // MARK: - Files

    private var directoryURL: URL { automationStore.fileURL.deletingLastPathComponent() }

    private func backUpOnce() -> Bool {
        // No file yet = no jobs to protect.
        guard FileManager.default.fileExists(atPath: automationStore.fileURL.path) else { return true }
        return AutomationSettingsCopier.backUpOnce(automationStore.fileURL, to: directoryURL.appendingPathComponent(Self.backupFileName))
    }

    private func loadRecord() -> Record? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? Data(contentsOf: directoryURL.appendingPathComponent(Self.recordFileName)))
            .flatMap { try? decoder.decode(Record.self, from: $0) }
    }

    private func saveRecord(now: Date) {
        let previousIDs = Set(loadRecord()?.convertedJobIDs ?? [])
        let convertedIDs = previousIDs.union(automationStore.automations.filter { $0.buddyID != nil }.map(\.id))
        guard convertedIDs != previousIDs else { return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let fileURL = directoryURL.appendingPathComponent(Self.recordFileName)
        do {
            try encoder.encode(Record(convertedJobIDs: convertedIDs.sorted { $0.uuidString < $1.uuidString }, convertedAt: now))
                .write(to: fileURL, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
        } catch {
            print("⚠️ Jobs: couldn't save \(Self.recordFileName): \(error)")
        }
    }
}
