//
//  Jobs page suite: every job lands in exactly one group, in a steady order, and its row reports
//  the right run.
//

import Foundation

var failureCount = 0
var checkCount = 0

func check(_ condition: Bool, _ description: String) {
    checkCount += 1
    if !condition {
        failureCount += 1
        print("FAIL: \(description)")
    }
}

let now = Date(timeIntervalSince1970: 1_800_000_000)
func hours(_ count: Double) -> Date { now.addingTimeInterval(count * 3600) }
let daily = AutomationTrigger.schedule(AutomationSchedule(recurrence: .daily, hour: 8, minute: 0))

func makeJob(_ name: String, _ trigger: AutomationTrigger, isEnabled: Bool = true, nextRunAt: Date? = nil, pausedReason: String? = nil, lastRunAt: Date? = nil) -> Automation {
    Automation(name: name, buddyID: nil, trigger: trigger, action: .askBuddy(instruction: name), isEnabled: isEnabled,
               createdAt: hours(-500), lastRunAt: lastRunAt, nextRunAt: nextRunAt, pausedReason: pausedReason)
}

func attention(_ job: Automation, _ occurredAt: Date) -> AutomationAttentionItem {
    AutomationAttentionItem(id: UUID(), automationID: job.id, title: job.name, detail: "It broke", occurredAt: occurredAt)
}

func names(_ jobs: [Automation]) -> [String] { jobs.map(\.name) }

// MARK: - Groups

let later = makeJob("later", daily, nextRunAt: hours(9))
let paused = makeJob("paused", daily, isEnabled: false)
let event = makeJob("event", .event(.newCanvasItem))
let sooner = makeJob("sooner", daily, nextRunAt: hours(2))
let sameTimeAsSooner = makeJob("same time", daily, nextRunAt: hours(2))
let firstButton = makeJob("first button", .manual)
let secondButton = makeJob("second button", .manual, isEnabled: false)
let failedEarlier = makeJob("failed earlier", daily, nextRunAt: hours(1))
let failedButton = makeJob("failed button", .manual)
let stoppedByWisp = makeJob("stopped by Wisp", daily, isEnabled: false, pausedReason: "Paused after 3 failed runs in a row.", lastRunAt: hours(-40))
let everyJob = [later, paused, event, sooner, sameTimeAsSooner, firstButton, secondButton, failedEarlier, failedButton, stoppedByWisp]

let groups = JobListPolicy.groups(
    from: everyJob,
    attentionItems: [attention(failedEarlier, hours(-5)), attention(failedButton, hours(-1))],
    nextRunDates: [:]
)
check(names(groups.needsYou) == ["failed button", "failed earlier", "stopped by Wisp"], "Needs you is latest first and keeps a job Wisp paused")
check(names(groups.runsOnItsOwn) == ["sooner", "same time", "later", "event", "paused"], "Runs on its own is soonest first, then events, then paused")
check(names(groups.whenYouAsk) == ["first button", "second button"], "When you ask keeps its order, paused or not")

let listedIDs = (groups.needsYou + groups.runsOnItsOwn + groups.whenYouAsk).map(\.id)
check(listedIDs.count == everyJob.count && Set(listedIDs) == Set(everyJob.map(\.id)), "every job is listed exactly once")

let calmGroups = JobListPolicy.groups(from: everyJob, attentionItems: [], nextRunDates: [:])
check(names(calmGroups.runsOnItsOwn).first == "failed earlier" && names(calmGroups.whenYouAsk).contains("failed button"), "once dismissed, a job goes back to its own group")

let engineTimed = JobListPolicy.groups(from: [sooner, later], attentionItems: [], nextRunDates: [later.id: hours(1)])
check(names(engineTimed.runsOnItsOwn) == ["later", "sooner"], "the engine's date beats the job's stored one")

let twiceNoted = JobListPolicy.groups(from: [sooner], attentionItems: [attention(sooner, hours(-3)), attention(sooner, hours(-1))], nextRunDates: [:])
check(twiceNoted.needsYou.count == 1 && twiceNoted.runsOnItsOwn.isEmpty, "two notes about one job still list it once")
check(JobListPolicy.groups(from: [], attentionItems: [attention(sooner, now)], nextRunDates: [:]) == JobGroups(), "a note about a deleted job lists nothing")

let withApprovals = JobListPolicy.groups(
    from: [sooner, firstButton, failedEarlier], attentionItems: [attention(failedEarlier, hours(-5))], nextRunDates: [:],
    approvalDates: [firstButton.id: hours(-1), failedEarlier.id: hours(-9), UUID(): now]
)
check(names(withApprovals.needsYou) == ["first button", "failed earlier"] && names(withApprovals.runsOnItsOwn) == ["sooner"] && withApprovals.whenYouAsk.isEmpty,
      "a job with an action waiting is in Needs you once, at its latest note")

// MARK: - Last result

func record(_ outcome: AutomationRunOutcome?, isTestRun: Bool = false) -> AutomationRunRecord {
    AutomationRunRecord(automationID: sooner.id, buddyID: nil, reason: .schedule, startedAt: now, finishedAt: now, outcome: outcome, isTestRun: isTestRun)
}
let nothingNew = record(.succeededNothingNew)
check(JobListPolicy.lastResultRecord(fromNewestFirst: [record(nil), record(.skippedBusy), record(.skippedPaused), record(.succeeded(summary: "test"), isTestRun: true), nothingNew, record(.failed(reason: "old"))]) == nothingNew,
      "the row skips running, skipped and test runs")
check(JobListPolicy.lastResultRecord(fromNewestFirst: [record(.skippedPaused)]) == nil, "only skips means it hasn't run")

// MARK: - Last event

let ranLongAgo = makeJob("ran long ago", daily, lastRunAt: hours(-900))
check(JobListPolicy.lastEvent(of: sooner, recordsNewestFirst: [], lastAnswerAt: nil) == .neverRan, "a new job hasn't run")
check(JobListPolicy.lastEvent(of: ranLongAgo, recordsNewestFirst: [], lastAnswerAt: nil) == .ran(hours(-900)), "a job whose history expired still says when it ran")
check(JobListPolicy.lastEvent(of: sooner, recordsNewestFirst: [nothingNew], lastAnswerAt: hours(-1)) == .finished(nothingNew), "a run after the answer is the news")
check(JobListPolicy.lastEvent(of: sooner, recordsNewestFirst: [nothingNew], lastAnswerAt: hours(1)) == .answeredApproval, "an answer after the run replaces its old words")

print("\(checkCount - failureCount)/\(checkCount) checks passed")
if failureCount > 0 { exit(1) }
