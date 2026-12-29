//
//  JobListPolicy.swift
//  leanring-buddy
//
//  How the Jobs page sorts the user's jobs ("job" is the on-screen word for an `Automation`) into
//  its three groups. Every job lands in exactly one, so none is listed twice or left out:
//  Needs you wins, then what starts it decides.
//
//  Pure (Foundation only). Tested by Tests/JobsPage.
//

import Foundation

nonisolated struct JobGroups: Equatable, Sendable {
    /// Has an action waiting for the user, failed or missed an approval lately, or was paused by Wisp after failing. Latest first.
    var needsYou: [Automation] = []
    /// Started by a time or an event. Soonest first, then event jobs, then paused ones.
    var runsOnItsOwn: [Automation] = []
    /// Started by the user. Oldest first, so the buttons stay where they were.
    var whenYouAsk: [Automation] = []
}

nonisolated enum JobListPolicy {

    /// `nextRunDates` is what the engine expects for each job; it knows the two jobs JobsEngine
    /// times itself, whose own `nextRunAt` is only a placeholder. `approvalDates` is when each job
    /// last saved an action that waits for the user (`HeldActionStore`).
    static func groups(
        from automations: [Automation],
        attentionItems: [AutomationAttentionItem],
        nextRunDates: [UUID: Date],
        approvalDates: [UUID: Date] = [:]
    ) -> JobGroups {
        let attentionDatesByAutomationID = Dictionary(
            attentionItems.map { ($0.automationID, $0.occurredAt) },
            uniquingKeysWith: { firstDate, secondDate in max(firstDate, secondDate) }
        ).merging(approvalDates) { failureDate, approvalDate in max(failureDate, approvalDate) }

        var jobsNeedingTheUser: [(automation: Automation, sortDate: Date)] = []
        var scheduledJobs: [(automation: Automation, sortDate: Date)] = []
        var eventJobs: [Automation] = []
        var pausedJobs: [Automation] = []
        var groups = JobGroups()

        for automation in automations {
            if let attentionDate = attentionDatesByAutomationID[automation.id] {
                jobsNeedingTheUser.append((automation, attentionDate))
            } else if wasPausedByWisp(automation) {
                jobsNeedingTheUser.append((automation, automation.lastRunAt ?? automation.createdAt))
            } else if automation.trigger == .manual {
                groups.whenYouAsk.append(automation)
            } else if !automation.isEnabled {
                pausedJobs.append(automation)
            } else if let nextRunDate = nextRunDates[automation.id] ?? automation.nextRunAt {
                scheduledJobs.append((automation, nextRunDate))
            } else {
                eventJobs.append(automation)
            }
        }

        // Swift's sort is stable, so jobs due at the same moment keep the order they were made in.
        groups.needsYou = jobsNeedingTheUser.sorted { $0.sortDate > $1.sortDate }.map(\.automation)
        groups.runsOnItsOwn = scheduledJobs.sorted { $0.sortDate < $1.sortDate }.map(\.automation) + eventJobs + pausedJobs
        return groups
    }

    /// Wisp paused it after repeated failures, and it stays off until the user does something.
    static func wasPausedByWisp(_ automation: Automation) -> Bool {
        !automation.isEnabled && automation.pausedReason != nil
    }

    /// What a job's row says happened last.
    enum LastEvent: Equatable, Sendable {
        case neverRan
        /// It ran, but its record is past the 30 days history is kept, or was cleared.
        case ran(Date)
        case finished(AutomationRunRecord)
        /// The user answered (or let expire) an action after the last run, so that run's own words
        /// ("waiting for your approval") are out of date.
        case answeredApproval
    }

    static func lastEvent(of automation: Automation, recordsNewestFirst: [AutomationRunRecord], lastAnswerAt: Date?) -> LastEvent {
        let lastRecord = lastResultRecord(fromNewestFirst: recordsNewestFirst)
        let lastRunAt = lastRecord.map { $0.finishedAt ?? $0.startedAt } ?? automation.lastRunAt
        if let lastAnswerAt, lastAnswerAt >= lastRunAt ?? .distantPast { return .answeredApproval }
        if let lastRecord { return .finished(lastRecord) }
        return lastRunAt.map(LastEvent.ran) ?? .neverRan
    }

    /// The run a job's row reports: the newest one that finished and really ran. A skipped slot
    /// or a test run says nothing about how the job is doing.
    static func lastResultRecord(fromNewestFirst records: [AutomationRunRecord]) -> AutomationRunRecord? {
        records.first { record in
            guard !record.isTestRun, let outcome = record.outcome else { return false }
            switch outcome {
            case .skippedBusy, .skippedPaused:
                return false
            case .succeeded, .succeededNothingNew, .failed, .needsApproval:
                return true
            }
        }
    }
}
