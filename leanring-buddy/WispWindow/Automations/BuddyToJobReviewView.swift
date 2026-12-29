//
//  BuddyToJobReviewView.swift
//  leanring-buddy
//
//  The one-time review before Buddies are hidden: what each buddy becomes, the few choices that
//  are the user's, and what can't be carried over. Opening or closing it changes nothing; only
//  "Hide Buddies" does (`BuddyToJobRunner.convert`). `BuddyToJobBanner` is the way in.
//

import SwiftUI

struct BuddyToJobReviewView: View {
    let onClose: () -> Void

    private let runner: BuddyToJobRunner
    private let review: BuddyToJobReview
    private let pastChatCount: Int
    @State private var choices: BuddyToJobChoices
    @State private var problemMessage: String?

    init(runner: BuddyToJobRunner? = nil, onClose: @escaping () -> Void) {
        let runner = runner ?? .live
        let snapshot = runner.snapshot()
        self.runner = runner
        self.onClose = onClose
        review = BuddyToJobPolicy.review(of: snapshot)
        pastChatCount = PastBuddyChats.saved.count
        _choices = State(initialValue: BuddyToJobPolicy.suggestedChoices(for: snapshot))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Buddies become jobs")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(WispColor.textPrimary)
                Text("Wisp runs the jobs itself, and the faces go away. Nothing is deleted, and Settings can bring Buddies back.")
                    .font(WispFont.body)
                    .foregroundStyle(WispColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding([.horizontal, .top], 24)
            .padding(.bottom, 14)

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(review.rows) { row in buddyRow(row) }
                    if !review.namesWithoutJobs.isEmpty {
                        section("No job to keep", lines: [BuddyToJobPolicy.list(review.namesWithoutJobs)])
                    }
                    if !review.leftBehind.isEmpty {
                        section("Can't be carried over", lines: review.leftBehind)
                    }
                    if pastChatCount > 0 {
                        section("Chats", lines: ["\(pastChatCount) \(pastChatCount == 1 ? "chat moves" : "chats move") to Past buddy chats, to read only."])
                    }
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            VStack(alignment: .leading, spacing: 10) {
                if let problemMessage {
                    Text(problemMessage)
                        .font(WispFont.callout)
                        .foregroundStyle(WispColor.warningText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    Button("Not now", action: onClose)
                        .buttonStyle(WispPillButtonStyle(isProminent: false))
                        .keyboardShortcut(.cancelAction)
                        .pointerCursor()
                    Spacer()
                    Button("Hide Buddies", action: confirm)
                        .buttonStyle(WispPillButtonStyle())
                        .pointerCursor()
                }
            }
            .padding(24)
        }
        .frame(width: 560, height: 600)
        .background(WispColor.windowBackground)
    }

    private func confirm() {
        switch runner.convert(choices: choices) {
        case .success: onClose()
        case .failure(let problem): problemMessage = problem.message
        }
    }

    // MARK: - Rows

    private func buddyRow(_ row: BuddyToJobReview.BuddyRow) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(row.name)
                .font(WispFont.headline)
                .foregroundStyle(WispColor.textPrimary)
            VStack(alignment: .leading, spacing: 12) {
                ForEach(row.jobs) { job in jobLine(job, in: row) }
                if let voiceLine = row.voiceLine, row.jobs.contains(where: \.takesChoices) {
                    Text("Its style: “\(voiceLine)”")
                        .font(WispFont.caption)
                        .foregroundStyle(WispColor.textTertiary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .wispBentoSurface()
        }
    }

    private func jobLine(_ job: BuddyToJobReview.JobLine, in row: BuddyToJobReview.BuddyRow) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(job.name)
                    .font(WispFont.bodyMedium)
                    .foregroundStyle(WispColor.textPrimary)
                if let note = note(for: job) {
                    Text(note)
                        .font(WispFont.caption)
                        .foregroundStyle(WispColor.textSecondary)
                }
            }
            if job.takesChoices {
                if row.voiceLine != nil {
                    choiceToggle("Add its style to the instructions", jobID: job.id, in: \.voiceLineJobIDs)
                }
                if !row.fileNames.isEmpty {
                    choiceToggle("Let it read \(BuddyToJobPolicy.list(row.fileNames))", jobID: job.id, in: \.filesJobIDs)
                    if let cloudModelName = job.cloudModelName, choices.filesJobIDs.contains(job.id) {
                        Text("It runs on \(cloudModelName), so edit the job and allow that first.")
                            .font(WispFont.caption)
                            .foregroundStyle(WispColor.warningText)
                    }
                }
            }
        }
    }

    private func note(for job: BuddyToJobReview.JobLine) -> String? {
        let notes = [job.isNew ? "New job" : nil, job.willPause ? "Paused, because this buddy was hidden" : nil].compactMap { $0 }
        return notes.isEmpty ? nil : notes.joined(separator: " · ")
    }

    private func choiceToggle(_ title: String, jobID: UUID, in keyPath: WritableKeyPath<BuddyToJobChoices, Set<UUID>>) -> some View {
        Toggle(title, isOn: Binding(
            get: { choices[keyPath: keyPath].contains(jobID) },
            set: { isOn in
                if isOn { choices[keyPath: keyPath].insert(jobID) } else { choices[keyPath: keyPath].remove(jobID) }
            }
        ))
        .toggleStyle(.checkbox)
        .font(WispFont.callout)
        .foregroundStyle(WispColor.textSecondary)
        .pointerCursor()
    }

    private func section(_ title: String, lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(WispFont.headline)
                .foregroundStyle(WispColor.textPrimary)
            ForEach(lines, id: \.self) { line in
                Text(line)
                    .font(WispFont.callout)
                    .foregroundStyle(WispColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// Offers the review above Today, Buddies and Jobs until it is confirmed or put off.
struct BuddyToJobBanner: View {
    @ObservedObject private var buddiesPreference = WispBuddiesPreference.shared
    @ObservedObject private var router = WispWindowRouter.shared

    var body: some View {
        if !buddiesPreference.isHidden, !buddiesPreference.isReviewDismissed, !WispDemoMode.isOn,
           [.home, .buddies, .automations].contains(router.selectedPage) {
            HStack(spacing: 10) {
                Text("Buddies are becoming jobs. See what changes first.")
                    .font(WispFont.callout)
                    .foregroundStyle(WispColor.textPrimary)
                Spacer(minLength: 8)
                Button("Not now") { buddiesPreference.dismissReview() }
                    .buttonStyle(WispPillButtonStyle(isProminent: false))
                    .controlSize(.small)
                    .pointerCursor()
                Button("Review") { router.isBuddyReviewPresented = true }
                    .buttonStyle(WispPillButtonStyle())
                    .controlSize(.small)
                    .pointerCursor()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(WispColor.surface2)
        }
    }
}
