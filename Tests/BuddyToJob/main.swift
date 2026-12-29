//
//  BuddyToJob suite: what the review before hiding Buddies says, and the exact edits the user's
//  choices make.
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

typealias Snapshot = BuddyToJobSnapshot

let writerID = UUID(), hiddenID = UUID(), idleID = UUID(), newID = UUID()
let ownJob = Snapshot.Job(id: UUID(), name: "Digest", ownerID: writerID, instruction: "Write it.", isBuddysOwnJob: true, runsOnItsOwn: true)
let assignedJob = Snapshot.Job(id: UUID(), name: "Explain", ownerID: writerID, instruction: "Explain it.", onlyAnswersInChat: true)
let canvasJob = Snapshot.Job(id: UUID(), name: "Canvas", ownerID: writerID)
let scheduledJob = Snapshot.Job(id: UUID(), name: "Nightly", ownerID: hiddenID, instruction: "Check.", runsOnItsOwn: true)
let manualJob = Snapshot.Job(id: UUID(), name: "By hand", ownerID: hiddenID, instruction: "Check.")
let pausedJob = Snapshot.Job(id: UUID(), name: "Off", ownerID: hiddenID, instruction: "Check.", runsOnItsOwn: true, isEnabled: false)
let wispJob = Snapshot.Job(id: UUID(), name: "Wisp's", ownerID: nil, instruction: "Do it.", runsOnItsOwn: true)
let orphanJob = Snapshot.Job(id: UUID(), name: "Orphan", ownerID: UUID(), instruction: "Do it.", runsOnItsOwn: true)

var snapshot = Snapshot(
    buddies: [
        .init(id: writerID, name: "Writer", voiceLine: "Be brief.", fileNames: ["style.md"], handsOffTo: ["Focus"], hasBackupModels: true),
        .init(id: hiddenID, name: "Night", isHidden: true),
        .init(id: idleID, name: "Idle", fileNames: ["a.txt", "b.txt"], usesClaudeCodeSession: true),
    ],
    jobs: [ownJob, assignedJob, canvasJob, scheduledJob, manualJob, pausedJob, wispJob, orphanJob],
    groupNames: ["Team"],
    workflows: [.init(title: "Research", buddyStepCount: 1), .init(title: "Plain", buddyStepCount: 0)]
)

// MARK: - Review

let review = BuddyToJobPolicy.review(of: snapshot)
check(review.rows.map(\.name) == ["Writer", "Night"] && review.namesWithoutJobs == ["Idle"], "buddies with jobs get a row, the rest one line")
check(review.rows[0].jobs.map(\.takesChoices) == [true, true, false], "a job with no model has nothing to choose")
check(review.rows[1].jobs.map(\.willPause) == [true, false, false], "only a hidden buddy's running schedule is marked paused")
let left = review.leftBehind.joined(separator: "\n")
check(["Writer hands its answer to Focus", "“Team”", "Idle runs in a Claude Code session", "Writer's backup models", "Idle's files (a.txt and b.txt)", "“Research” keeps working"].allSatisfy(left.contains), "everything that can't be carried over is listed")
check(!left.contains("Plain") && !left.contains("Writer's files") && review.leftBehind.count == 6, "…and nothing else")

// MARK: - Choices and edits

let suggested = BuddyToJobPolicy.suggestedChoices(for: snapshot)
check(suggested.voiceLineJobIDs == [ownJob.id] && suggested.filesJobIDs.isEmpty, "only a buddy's own job keeps its style by default, and no files")

func edits(_ choices: BuddyToJobChoices, newJobIDs: [UUID: UUID] = [:]) -> [UUID: BuddyToJobEdit] {
    Dictionary(uniqueKeysWithValues: BuddyToJobPolicy.edits(for: snapshot, choices: choices, newJobIDs: newJobIDs).map { ($0.jobID, $0) })
}

let plain = edits(BuddyToJobChoices())
check(Set(plain.keys) == [assignedJob.id, scheduledJob.id], "with nothing ticked only the necessary edits are made")
check(plain[assignedJob.id] == BuddyToJobEdit(jobID: assignedJob.id, addsNotchCard: true), "a job that only answered in a chat gets the notch")
check(plain[scheduledJob.id] == BuddyToJobEdit(jobID: scheduledJob.id, pauses: true), "a hidden buddy's schedule is paused")
check(plain[wispJob.id] == nil && plain[orphanJob.id] == nil, "a job without a buddy is left alone")

let everything = BuddyToJobChoices(voiceLineJobIDs: Set(snapshot.jobs.map(\.id)), filesJobIDs: Set(snapshot.jobs.map(\.id)))
let ticked = edits(everything)
check(ticked[ownJob.id]?.instruction == "Write it.\n\nBe brief." && ticked[ownJob.id]?.filesBuddyID == writerID, "ticked style and files reach the job")
check(ticked[canvasJob.id] == nil, "a job with no model never gets either")
check(ticked[manualJob.id] == nil, "a buddy with no style or files adds nothing")

snapshot.jobs[0].instruction = "Write it.\n\nBe brief."
check(edits(everything)[ownJob.id]?.instruction == nil, "the style is never added twice")

// MARK: - A job made during the conversion

let madeJob = Snapshot.Job(id: UUID(), name: "New", ownerID: newID, instruction: "Watch.", isBuddysOwnJob: true, runsOnItsOwn: true)
snapshot.buddies.append(.init(id: newID, name: "New", isHidden: true, needsJob: true, voiceLine: "Be kind."))
let newLine = BuddyToJobPolicy.review(of: snapshot).rows.last?.jobs.first
check(newLine?.id == newID && newLine?.isNew == true && newLine?.willPause == true, "a job still to be made is shown under its buddy's id")
let newChoices = BuddyToJobPolicy.suggestedChoices(for: snapshot)
check(newChoices.voiceLineJobIDs.contains(newID), "…and can be chosen for")
snapshot.jobs.append(madeJob)
snapshot.buddies[3].needsJob = false
let madeEdit = edits(newChoices, newJobIDs: [newID: madeJob.id])[madeJob.id]
check(madeEdit?.instruction == "Watch.\n\nBe kind." && madeEdit?.pauses == true, "the choice reaches the job once it exists")

// MARK: - Twice

snapshot.convertedJobIDs = Set(snapshot.jobs.map(\.id))
check(edits(everything).isEmpty, "a converted job is never edited again, even with everything ticked")
check(BuddyToJobPolicy.review(of: snapshot).rows.flatMap(\.jobs).allSatisfy { !$0.takesChoices && !$0.willPause }, "…and the review offers nothing for it")

check(BuddyToJobPolicy.list([]) == "" && BuddyToJobPolicy.list(["A"]) == "A" && BuddyToJobPolicy.list(["A", "B", "C"]) == "A, B and C", "lists read as words")

print("\(checkCount - failureCount)/\(checkCount) checks passed")
exit(failureCount == 0 ? 0 : 1)
