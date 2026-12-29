//
//  AutomationSettingsCopier.swift
//  leanring-buddy
//
//  Copies each buddy's model, tool limits and notes onto the jobs it owns, once, so the jobs no
//  longer depend on the buddy. Runs at launch after `AutomationMigrationRunner`, and again just
//  before a buddy is deleted in case a job still has no settings.
//
//  Never edits a buddy or its files. `automations.json` is backed up first (once, never
//  overwritten); without a backup nothing is copied. What was copied is listed in
//  `job-settings-copied.json`, only after reading the saved file back shows it arrived.
//

import Foundation

struct AutomationSettingsCopyRecord: Codable, Equatable {
    let automationID: UUID
    let buddyID: UUID
    let copiedAt: Date
    let settings: AutomationJobSettings
    let copiedNoteCount: Int
}

@MainActor
enum AutomationSettingsCopier {
    static let backupFileName = "automations.before-job-settings.json"
    static let recordFileName = "job-settings-copied.json"

    /// Returns the jobs copied this time.
    @discardableResult
    static func copyIfNeeded(
        automationStore: AutomationStore,
        buddyStore: BuddyStore,
        buddyMemory: BuddyMemoryStore,
        jobNotes: BuddyMemoryStore,
        now: Date = Date()
    ) -> [UUID] {
        let directoryURL = automationStore.fileURL.deletingLastPathComponent()
        let recordFileURL = directoryURL.appendingPathComponent(recordFileName)
        guard var copyRecords = loadRecords(from: recordFileURL) else {
            print("⚠️ Jobs: \(recordFileName) can't be read, so no settings were copied")
            return []
        }
        let alreadyCopiedIDs = Set(copyRecords.map(\.automationID))

        let jobsToCopy = automationStore.automations.compactMap { automation -> (automation: Automation, buddy: WispBuddy)? in
            guard let buddy = automation.buddyID.flatMap({ buddyStore.buddy(withID: $0) }) else { return nil }
            // A buddy's own job, just turned into an automation, already got its settings from the
            // store but not the notes. Any other job with settings was made with its own.
            let isNewFromBuddy = automation.legacyOrigin == .buddyJob(buddy.id) && !alreadyCopiedIDs.contains(automation.id)
            return automation.settings == nil || isNewFromBuddy ? (automation, buddy) : nil
        }
        guard !jobsToCopy.isEmpty else { return [] }
        guard backUpOnce(automationStore.fileURL, to: directoryURL.appendingPathComponent(backupFileName)) else {
            print("⚠️ Jobs: couldn't back up automations.json, so no settings were copied")
            return []
        }

        var settingsByAutomationID: [UUID: AutomationJobSettings] = [:]
        var newRecords: [AutomationSettingsCopyRecord] = []
        for (automation, buddy) in jobsToCopy {
            var settings = automation.settings ?? AutomationSettingsResolver.settings(ofBuddy: buddy)
            // A job started by hand gets confirmation cards today, and should keep them.
            settings.approvalLevel = automation.trigger == .manual ? .askMe : .readOnly
            settingsByAutomationID[automation.id] = settings

            // Only the first time, so a note the user removed from the job doesn't come back.
            if !alreadyCopiedIDs.contains(automation.id) {
                for fact in buddyMemory.facts(ofBuddyWithID: buddy.id) { jobNotes.remember(fact, forBuddyWithID: automation.id) }
            }
            newRecords.append(AutomationSettingsCopyRecord(
                automationID: automation.id, buddyID: buddy.id, copiedAt: now,
                settings: settings, copiedNoteCount: jobNotes.facts(ofBuddyWithID: automation.id).count
            ))
        }
        automationStore.setSettings(settingsByAutomationID)

        // Trust the file, not memory: a save that failed is tried again at the next launch.
        let savedStore = AutomationStore(fileURL: automationStore.fileURL)
        let verifiedRecords = newRecords.filter {
            savedStore.automation(withID: $0.automationID)?.settings == $0.settings
        }
        if verifiedRecords.count < newRecords.count {
            print("⚠️ Jobs: \(newRecords.count - verifiedRecords.count) job(s) didn't save their settings; trying again next launch")
        }
        copyRecords.removeAll { record in verifiedRecords.contains { $0.automationID == record.automationID } }
        copyRecords.append(contentsOf: verifiedRecords)
        saveRecords(copyRecords, to: recordFileURL)
        return verifiedRecords.map(\.automationID)
    }

    // MARK: - Files

    static func backUpOnce(_ sourceURL: URL, to backupURL: URL) -> Bool {
        let fileManager = FileManager.default
        if fileManager.fileExists(atPath: backupURL.path) { return true }
        do {
            try fileManager.copyItem(at: sourceURL, to: backupURL)
            try fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: backupURL.path)
            return true
        } catch {
            return false
        }
    }

    /// Nil when the file is there but can't be read.
    private static func loadRecords(from fileURL: URL) -> [AutomationSettingsCopyRecord]? {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? Data(contentsOf: fileURL)).flatMap { try? decoder.decode([AutomationSettingsCopyRecord].self, from: $0) }
    }

    private static func saveRecords(_ records: [AutomationSettingsCopyRecord], to fileURL: URL) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            try encoder.encode(records).write(to: fileURL, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
        } catch {
            print("⚠️ Jobs: couldn't save \(recordFileName): \(error)")
        }
    }
}
