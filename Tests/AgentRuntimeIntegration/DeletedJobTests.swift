//
//  DeletedJobTests.swift
//
//  A job that came from a buddy's own repeating schedule stays gone after it is deleted: the
//  real stores and the launch-time migration, on temporary files.
//

import Foundation

@MainActor func deletedJobSuite() {
    section("jobs: a deleted job stays gone after a relaunch")
    let sandbox = FileManager.default.temporaryDirectory.appendingPathComponent("deleted-job-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: sandbox, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: sandbox) }
    let buddiesFileURL = sandbox.appendingPathComponent("buddies.json")
    let automationsFileURL = sandbox.appendingPathComponent("automations.json")
    let migrationStateFileURL = sandbox.appendingPathComponent("automation-migration.json")
    let userDefaultsSuiteName = "deleted-job-\(UUID().uuidString)"
    defer { UserDefaults.standard.removePersistentDomain(forName: userDefaultsSuiteName) }

    // The daily checklist counts as already moved, so the migration has no reason to seed the
    // starter buddies into this sandbox.
    try? AutomationMigrationState(migratedOrigins: [.jobsDailyChecklist]).save(to: migrationStateFileURL)

    // No routines, rather than the starter ones a missing file would create (they become jobs too).
    try? Data("[]".utf8).write(to: sandbox.appendingPathComponent("routines.json"))

    /// What a launch does: read the files, then run the migration.
    func launch() -> (buddyStore: BuddyStore, automationStore: AutomationStore) {
        let buddyStore = BuddyStore(buddiesFileURL: buddiesFileURL)
        let automationStore = AutomationStore(fileURL: automationsFileURL)
        AutomationMigrationRunner.migrateIfNeeded(
            automationStore: automationStore,
            routineStore: RoutineStore(routinesFileURL: sandbox.appendingPathComponent("routines.json")),
            buddyStore: buddyStore,
            jobsEngine: JobsEngine(dependencies: JobsEngineDependencies(
                feed: UnusedJobsFeed(),
                feedConfiguration: UnusedJobsFeed(),
                calendarWriter: UnusedJobsWriter(),
                reminders: UnusedJobsWriter(),
                studyBlockApprover: UnusedJobsFeed(),
                announcer: UnusedJobsFeed(),
                userDefaults: UserDefaults(suiteName: userDefaultsSuiteName)!,
                stateFileURL: sandbox.appendingPathComponent("jobs-engine-state.json"),
                now: { Date() },
                calendar: .current
            )),
            stateFileURL: migrationStateFileURL
        )
        return (buddyStore, automationStore)
    }

    let buddyID = BuddyStore(buddiesFileURL: buddiesFileURL)
        .createBuddy(instruction: "morning digest", schedule: .daily(hour: 9, minute: 0), name: "Digest", runImmediately: false).id

    let firstLaunch = launch()
    let migratedJob = firstLaunch.automationStore.automations.first { $0.legacyOrigin == .buddyJob(buddyID) }
    check("the buddy's repeating job becomes one job", migratedJob != nil && firstLaunch.automationStore.automations.count == 1)
    check("…and the old scheduler leaves it alone", firstLaunch.buddyStore.buddyIDsWhoseSchedulesAreOwnedByAutomations == [buddyID])
    guard let migratedJob else { return }

    firstLaunch.automationStore.delete(automationID: migratedJob.id)
    firstLaunch.buddyStore.turnOffScheduleOfDeletedJob(ofBuddyWithID: buddyID)
    check("deleting it hands the buddy's schedule back, switched off",
          firstLaunch.buddyStore.buddy(withID: buddyID)?.schedule == .once
          && firstLaunch.buddyStore.buddyIDsWhoseSchedulesAreOwnedByAutomations.isEmpty)

    let secondLaunch = launch()
    let buddyAfterRelaunch = secondLaunch.buddyStore.buddy(withID: buddyID)
    check("after a relaunch the job is still gone", secondLaunch.automationStore.automations.isEmpty)
    check("after a relaunch the buddy has nothing due", buddyAfterRelaunch?.schedule == .once && buddyAfterRelaunch?.nextScheduledRunAt == nil)
    check("the buddy itself is kept", buddyAfterRelaunch?.instruction == "morning digest")

    // Giving the buddy a new schedule afterwards is the user's choice, and it sticks.
    secondLaunch.buddyStore.updateSchedule(ofBuddyWithID: buddyID, to: .daily(hour: 7, minute: 0))
    let thirdLaunch = launch()
    check("a schedule set later still belongs to the buddy",
          thirdLaunch.automationStore.automations.isEmpty
          && thirdLaunch.buddyStore.buddy(withID: buddyID)?.nextScheduledRunAt != nil
          && thirdLaunch.buddyStore.buddyIDsWhoseSchedulesAreOwnedByAutomations.isEmpty)
}

/// Stands in for the parts of JobsEngine the migration never calls (it only reads the switches).
nonisolated private struct UnusedJobsFeed: JobsFeedProviding, JobsFeedConfiguring, JobsStudyBlockApproving, JobsChangeAnnouncing {
    func fetchCurrentItems(now: Date, calendar: Calendar) async throws -> [CanvasItem] { [] }
    func loadSnapshot() async -> CanvasSnapshot? { nil }
    func saveSnapshot(_ snapshot: CanvasSnapshot) async throws {}
    func clearSnapshot() async {}
    func hasFeedURL() -> Bool { false }
    func saveFeedURL(_ feedURL: URL) throws {}
    func deleteFeedURL() {}
    func askToWriteStudyBlocks(_ proposals: [StudyBlockProposal]) async -> Bool { false }
    func announceCanvasChange(title: String, body: String) async {}
}

nonisolated private struct UnusedJobsWriter: JobsCalendarWriting, JobsReminderWriting {
    func authorizationState() async -> JobsAccessState { .denied }
    func requestAccessIfNeeded() async throws {}
    func ensureWispCalendarExists() async throws {}
    func apply(diff: CanvasDiff) async throws -> (created: Int, updated: Int, deleted: Int) { (0, 0, 0) }
    func writeStudyBlocks(_ proposals: [StudyBlockProposal]) async throws -> Int { 0 }
    func busyIntervals(from startDate: Date, to endDate: Date) async throws -> [BusyInterval] { [] }
    func calendarEvents(onDay day: Date, calendar: Calendar) async throws -> [ChecklistCalendarEvent] { [] }
    func rebuild(with items: [ChecklistItem]) async throws {}
    func readBackCompletion() async throws -> [String: (isCompleted: Bool, completionDate: Date?)] { [:] }
    func setCompleted(itemID: String, isCompleted: Bool) async throws {}
}
