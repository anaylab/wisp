//
//  BuddyToJob.swift
//  leanring-buddy
//
//  What happens to each buddy when Buddies are hidden: the review the user reads first, and the
//  exact edits their choices make to the jobs. It reads nothing and writes nothing;
//  `BuddyToJobRunner` builds the snapshot and applies the edits.
//
//  Rules: buddies are never edited or deleted, a job converted once is left alone the next time,
//  and what can't be converted is listed rather than dropped quietly.
//
//  Pure (Foundation only).
//

import Foundation

nonisolated struct BuddyToJobSnapshot: Equatable, Sendable {
    struct Buddy: Equatable, Sendable {
        let id: UUID
        var name: String
        var isHidden = false
        /// Runs on its own schedule and no job does it yet, so it gets one.
        var needsJob = false
        /// How it talks and works, as one line for a job's instructions.
        var voiceLine: String?
        var fileNames: [String] = []
        var handsOffTo: [String] = []
        var hasBackupModels = false
        var usesClaudeCodeSession = false
    }

    struct Job: Equatable, Sendable {
        let id: UUID
        var name: String
        var ownerID: UUID?
        /// Nil for a job that uses no model (Canvas sync, a replayed shortcut).
        var instruction: String?
        /// Made from the buddy's own standing job, not just assigned to it.
        var isBuddysOwnJob = false
        /// Starts by itself, so hiding the buddy stopped it.
        var runsOnItsOwn = false
        var isEnabled = true
        /// The answer goes to the buddy's chat and nowhere else.
        var onlyAnswersInChat = false
        /// The cloud model it runs on; nil when it stays on this Mac.
        var cloudModelName: String?
    }

    struct Workflow: Equatable, Sendable {
        var title: String
        var buddyStepCount: Int
    }

    var buddies: [Buddy] = []
    var jobs: [Job] = []
    var groupNames: [String] = []
    var workflows: [Workflow] = []
    /// Jobs an earlier conversion already handled.
    var convertedJobIDs: Set<UUID> = []
}

/// What the user ticked. A job that doesn't exist yet goes by its buddy's id.
nonisolated struct BuddyToJobChoices: Equatable, Sendable {
    var voiceLineJobIDs: Set<UUID> = []
    var filesJobIDs: Set<UUID> = []
}

nonisolated struct BuddyToJobReview: Equatable, Sendable {
    struct JobLine: Identifiable, Equatable, Sendable {
        /// The job's id, or the buddy's when the job is still to be made.
        let id: UUID
        let name: String
        let isNew: Bool
        let willPause: Bool
        /// Whether the buddy's voice line and files can be offered: a model job not converted before.
        let takesChoices: Bool
        let cloudModelName: String?
    }

    struct BuddyRow: Identifiable, Equatable, Sendable {
        let id: UUID
        let name: String
        let jobs: [JobLine]
        let voiceLine: String?
        let fileNames: [String]
    }

    /// Buddies with at least one job.
    var rows: [BuddyRow]
    /// Buddies with nothing to convert.
    var namesWithoutJobs: [String]
    /// What can't become a job, one sentence each.
    var leftBehind: [String]
}

/// One job's edit. Nil or false = leave that part alone.
nonisolated struct BuddyToJobEdit: Equatable, Sendable {
    let jobID: UUID
    var instruction: String?
    var filesBuddyID: UUID?
    var addsNotchCard = false
    var pauses = false
}

nonisolated enum BuddyToJobPolicy {
    // MARK: - Review

    static func review(of snapshot: BuddyToJobSnapshot) -> BuddyToJobReview {
        var rows: [BuddyToJobReview.BuddyRow] = []
        var namesWithoutJobs: [String] = []
        for buddy in snapshot.buddies {
            var jobLines = snapshot.jobs.filter { $0.ownerID == buddy.id }.map { job in
                BuddyToJobReview.JobLine(
                    id: job.id, name: job.name, isNew: false,
                    willPause: pauses(job, ofHiddenBuddy: buddy.isHidden, in: snapshot),
                    takesChoices: job.instruction != nil && !snapshot.convertedJobIDs.contains(job.id),
                    cloudModelName: job.cloudModelName
                )
            }
            if buddy.needsJob {
                jobLines.append(BuddyToJobReview.JobLine(
                    id: buddy.id, name: buddy.name, isNew: true, willPause: buddy.isHidden,
                    takesChoices: true, cloudModelName: nil
                ))
            }
            if jobLines.isEmpty {
                namesWithoutJobs.append(buddy.name)
            } else {
                rows.append(BuddyToJobReview.BuddyRow(
                    id: buddy.id, name: buddy.name, jobs: jobLines, voiceLine: buddy.voiceLine, fileNames: buddy.fileNames
                ))
            }
        }
        return BuddyToJobReview(rows: rows, namesWithoutJobs: namesWithoutJobs, leftBehind: leftBehind(in: snapshot))
    }

    /// A buddy's own job starts out keeping its voice. A job that only happened to be assigned to
    /// a buddy doesn't. Files are always the user's pick.
    static func suggestedChoices(for snapshot: BuddyToJobSnapshot) -> BuddyToJobChoices {
        var choices = BuddyToJobChoices()
        for buddy in snapshot.buddies where buddy.voiceLine != nil {
            if buddy.needsJob { choices.voiceLineJobIDs.insert(buddy.id) }
            for job in snapshot.jobs where job.ownerID == buddy.id && job.isBuddysOwnJob
                && job.instruction != nil && !snapshot.convertedJobIDs.contains(job.id) {
                choices.voiceLineJobIDs.insert(job.id)
            }
        }
        return choices
    }

    private static func leftBehind(in snapshot: BuddyToJobSnapshot) -> [String] {
        var lines: [String] = []
        for buddy in snapshot.buddies where !buddy.handsOffTo.isEmpty {
            lines.append("\(buddy.name) hands its answer to \(list(buddy.handsOffTo)). Jobs don't pass work on; put both steps in one job.")
        }
        if !snapshot.groupNames.isEmpty {
            lines.append(snapshot.groupNames.count == 1
                ? "The group “\(snapshot.groupNames[0])” stops. You can still read its chat."
                : "\(snapshot.groupNames.count) groups stop. You can still read their chats.")
        }
        for buddy in snapshot.buddies where buddy.usesClaudeCodeSession {
            lines.append("\(buddy.name) runs in a Claude Code session. Its jobs use an ordinary model instead.")
        }
        for buddy in snapshot.buddies where buddy.hasBackupModels {
            lines.append("\(buddy.name)'s backup models aren't used. A job has one model.")
        }
        let hasJob = Set(snapshot.jobs.compactMap(\.ownerID))
        for buddy in snapshot.buddies where !buddy.fileNames.isEmpty && !buddy.needsJob && !hasJob.contains(buddy.id) {
            lines.append("\(buddy.name)'s files (\(list(buddy.fileNames))) stay on this Mac, but no job reads them.")
        }
        for workflow in snapshot.workflows where workflow.buddyStepCount > 0 {
            lines.append("“\(workflow.title)” keeps working. Its \(workflow.buddyStepCount == 1 ? "buddy step still uses that buddy's" : "\(workflow.buddyStepCount) buddy steps still use those buddies'") settings.")
        }
        return lines
    }

    // MARK: - Edits

    /// The edits to make, only for jobs that need one. Run after the missing jobs were made, so
    /// every job is in the snapshot; `newJobIDs` maps a buddy's id to the job made for it.
    static func edits(
        for snapshot: BuddyToJobSnapshot, choices: BuddyToJobChoices, newJobIDs: [UUID: UUID] = [:]
    ) -> [BuddyToJobEdit] {
        let voiceLineJobIDs = Set(choices.voiceLineJobIDs.map { newJobIDs[$0] ?? $0 })
        let filesJobIDs = Set(choices.filesJobIDs.map { newJobIDs[$0] ?? $0 })
        return snapshot.jobs.compactMap { job in
            guard let buddy = snapshot.buddies.first(where: { $0.id == job.ownerID }),
                  !snapshot.convertedJobIDs.contains(job.id) else { return nil }
            var edit = BuddyToJobEdit(jobID: job.id)
            if let instruction = job.instruction, let voiceLine = buddy.voiceLine,
               voiceLineJobIDs.contains(job.id), !instruction.contains(voiceLine) {
                edit.instruction = instruction + "\n\n" + voiceLine
            }
            if job.instruction != nil, !buddy.fileNames.isEmpty, filesJobIDs.contains(job.id) {
                edit.filesBuddyID = buddy.id
            }
            edit.addsNotchCard = job.onlyAnswersInChat
            edit.pauses = pauses(job, ofHiddenBuddy: buddy.isHidden, in: snapshot)
            return edit == BuddyToJobEdit(jobID: job.id) ? nil : edit
        }
    }

    private static func pauses(_ job: BuddyToJobSnapshot.Job, ofHiddenBuddy isHidden: Bool, in snapshot: BuddyToJobSnapshot) -> Bool {
        isHidden && job.runsOnItsOwn && job.isEnabled && !snapshot.convertedJobIDs.contains(job.id)
    }

    /// "Writer", "Writer and Focus", "Writer, Focus and Inbox".
    static func list(_ names: [String]) -> String {
        guard let last = names.last, names.count > 1 else { return names.first ?? "" }
        return names.dropLast().joined(separator: ", ") + " and " + last
    }
}
