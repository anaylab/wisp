//
//  MeetingsPage.swift
//  leanring-buddy
//
//  Meetings: the list of meetings Wisp took notes for on the left, the chosen one on the right.
//  While recording, the user's own notes sit beside the live transcript (Granola's model: you type
//  what matters, Wisp catches the rest). Afterwards the summary, decisions, action items (with one
//  click to Reminders) and follow-ups follow the user's notes, which stay theirs.
//
//  Everything comes from `MeetingSession`; Take notes, Stop and Add to Reminders are the user's
//  clicks.
//

import AppKit
import SwiftUI

struct MeetingsPage: View {
    @ObservedObject private var session = MeetingSession.shared
    @ObservedObject private var preferences = MeetingPreferences.shared
    @State private var selectedMeetingID: UUID?
    @State private var isShowingSettings = false

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if session.meetings.isEmpty {
                introduction
            } else {
                listAndDetail
            }
        }
        .background(WispColor.windowBackground)
        .sheet(isPresented: $isShowingSettings) {
            MeetingSettingsSheet(isPresented: $isShowingSettings)
        }
        .onAppear(perform: openRequestedMeeting)
        .onChange(of: session.meetingIDToOpen) { _, _ in openRequestedMeeting() }
        .onChange(of: session.recordingMeetingID) { _, newID in
            if let newID { selectedMeetingID = newID }
        }
    }

    private var listAndDetail: some View {
        HStack(spacing: 0) {
            meetingList
                .frame(minWidth: 240, idealWidth: 280, maxWidth: 320)
            Divider()
            Group {
                if let meeting = selectedMeeting {
                    MeetingDetailView(meetingID: meeting.id)
                        .id(meeting.id)
                } else {
                    Text("Choose a meeting")
                        .foregroundStyle(WispColor.textTertiary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var selectedMeeting: MeetingRecord? {
        let id = selectedMeetingID ?? session.recordingMeetingID ?? session.meetings.first?.id
        return id.flatMap { session.meeting(withID: $0) }
    }

    private func openRequestedMeeting() {
        guard let requestedID = session.meetingIDToOpen else { return }
        selectedMeetingID = requestedID
        session.meetingIDToOpen = nil
    }

    private var header: some View {
        HStack(spacing: 12) {
            Text("Meetings")
                .font(.title3.weight(.semibold))
                .foregroundStyle(WispColor.textPrimary)
            Spacer()
            if session.recordingMeetingID != nil {
                Button {
                    session.stopMeeting()
                } label: {
                    Label("Stop", systemImage: "stop.fill")
                }
                .buttonStyle(WispPillButtonStyle.destructive)
                .pointerCursor()
            } else {
                Button {
                    MeetingDetectionMonitor.shared.startNotesByHand()
                } label: {
                    Label("Take notes", systemImage: "record.circle")
                }
                .buttonStyle(WispPillButtonStyle())
                .pointerCursor()
                .help("Records your microphone and the call's sound into a transcript on this Mac.")
            }
            Button {
                isShowingSettings = true
            } label: {
                Image(systemName: "slider.horizontal.3")
            }
            .buttonStyle(WispPillButtonStyle(isProminent: false))
            .pointerCursor()
            .accessibilityLabel("Meeting settings")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    private var meetingList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                ForEach(session.meetings) { meeting in
                    MeetingRow(meeting: meeting, isSelected: meeting.id == selectedMeeting?.id) {
                        selectedMeetingID = meeting.id
                    }
                    .contextMenu {
                        if meeting.status != .recording {
                            Button("Delete", role: .destructive) { session.delete(meetingID: meeting.id) }
                        }
                    }
                }
            }
            .padding(8)
        }
    }

    private var introduction: some View {
        VStack(alignment: .leading, spacing: 12) {
            Image(systemName: "waveform")
                .font(.system(size: 28))
                .foregroundStyle(WispColor.accentText)
            Text("Notes for your calls")
                .font(.title3.weight(.semibold))
                .foregroundStyle(WispColor.textPrimary)
            VStack(alignment: .leading, spacing: 6) {
                bullet("waveform.badge.mic", "When a Zoom, Teams, Meet or FaceTime call starts, Wisp offers to take notes. It never starts on its own.")
                bullet("lock", "Your voice and the call are transcribed on this Mac. The audio is never saved and nothing is uploaded.")
                bullet("square.and.pencil", "Type your own notes as you go. Afterwards Wisp adds a summary, decisions and action items after them.")
            }
        }
        .padding(28)
        .frame(maxWidth: 520, alignment: .leading)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func bullet(_ symbolName: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbolName)
                .font(.system(size: 12))
                .foregroundStyle(WispColor.accentText)
                .frame(width: 16)
            Text(text)
                .font(.callout)
                .foregroundStyle(WispColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct MeetingRow: View {
    let meeting: MeetingRecord
    let isSelected: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    if meeting.status == .recording {
                        Circle().fill(Color.red).frame(width: 7, height: 7)
                    }
                    Text(meeting.title)
                        .font(.body.weight(.medium))
                        .foregroundStyle(WispColor.textPrimary)
                        .lineLimit(1)
                }
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(WispColor.textTertiary)
                    .lineLimit(1)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isSelected ? WispColor.surface3 : (isHovered ? WispColor.surface2 : Color.clear))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .pointerCursor()
    }

    private var subtitle: String {
        let when = meeting.startedAt.formatted(date: .abbreviated, time: .shortened)
        switch meeting.status {
        case .recording: return "Taking notes now"
        case .summarizing: return "\(when) · writing notes…"
        case .failed: return "\(when) · needs another try"
        case .done:
            let minutes = max(1, Int((meeting.durationSeconds / 60).rounded()))
            return "\(when) · \(minutes) min"
        }
    }
}

private struct MeetingDetailView: View {
    let meetingID: UUID

    @ObservedObject private var session = MeetingSession.shared
    @State private var notesText = ""
    @State private var titleText = ""
    @State private var selectedActionItems: Set<MeetingActionItem> = []
    @State private var remindersMessage: String?
    @State private var isAddingToReminders = false
    @State private var isTranscriptExpanded = false
    @State private var copiedNotice = false

    private var meeting: MeetingRecord? { session.meeting(withID: meetingID) }

    var body: some View {
        if let meeting {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    titleBlock(meeting)
                    if meeting.status == .recording {
                        recordingLayout(meeting)
                    } else {
                        notesEditor(height: 120)
                        resultBlock(meeting)
                        transcriptBlock(meeting)
                    }
                }
                .padding(20)
                .frame(maxWidth: 860, alignment: .leading)
            }
            .onAppear {
                notesText = meeting.userNotes
                titleText = meeting.title
            }
            .onChange(of: notesText) { _, newNotes in
                if newNotes != session.meeting(withID: meetingID)?.userNotes {
                    session.updateNotes(newNotes, meetingID: meetingID)
                }
            }
        }
    }

    // MARK: Title

    private func titleBlock(_ meeting: MeetingRecord) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            TextField("Title", text: $titleText)
                .textFieldStyle(.plain)
                .font(.title2.weight(.semibold))
                .foregroundStyle(WispColor.textPrimary)
                .onSubmit { session.rename(titleText, meetingID: meetingID) }
            HStack(spacing: 6) {
                Text(facts(meeting))
                    .font(.callout)
                    .foregroundStyle(WispColor.textSecondary)
                if let brainPageTitle = meeting.brainPageTitle {
                    Label("In your Brain: \(brainPageTitle)", systemImage: "brain")
                        .font(.caption)
                        .foregroundStyle(WispColor.textTertiary)
                }
            }
        }
    }

    private func facts(_ meeting: MeetingRecord) -> String {
        var parts = [meeting.startedAt.formatted(date: .abbreviated, time: .shortened)]
        if meeting.status == .recording {
            parts.append(MeetingTranscriptText.clockText(offsetSeconds: session.clockTick.timeIntervalSince(meeting.startedAt)))
        } else if meeting.endedAt != nil {
            parts.append("\(max(1, Int((meeting.durationSeconds / 60).rounded()))) min")
        }
        if let appName = meeting.appName { parts.append(appName) }
        if !meeting.attendeeNames.isEmpty { parts.append("with " + meeting.attendeeNames.joined(separator: ", ")) }
        return parts.joined(separator: " · ")
    }

    // MARK: Recording

    private func recordingLayout(_ meeting: MeetingRecord) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if let notice = session.recordingNotice {
                Label(notice, systemImage: "exclamationmark.triangle")
                    .font(.callout)
                    .foregroundStyle(WispColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    sectionLabel("Your notes")
                    notesEditor(height: 360)
                }
                .frame(maxWidth: .infinity)
                VStack(alignment: .leading, spacing: 6) {
                    sectionLabel("Live transcript")
                    liveTranscript(meeting)
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    private func liveTranscript(_ meeting: MeetingRecord) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if meeting.segments.isEmpty {
                        Text(FluidAudioSpeechModels.shared.parakeetTranscriptionEngine == nil
                             ? "The speech model is still loading. Wisp is listening and will catch up."
                             : "Lines appear about every half minute, once there's something to write down.")
                            .font(.callout)
                            .foregroundStyle(WispColor.textTertiary)
                    }
                    ForEach(Array(MeetingTranscriptText.turns(meeting.segments).enumerated()), id: \.offset) { index, turn in
                        turnView(turn)
                            .id(index)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 360)
            .background(fieldBackground)
            .onChange(of: meeting.segments.count) { _, _ in
                withAnimation { proxy.scrollTo(MeetingTranscriptText.turns(meeting.segments).count - 1, anchor: .bottom) }
            }
        }
    }

    private func turnView(_ turn: (speaker: MeetingSpeaker, text: String, startOffsetSeconds: Double)) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(turn.speaker.label)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(turn.speaker == .you ? WispColor.accentText : WispColor.textSecondary)
                Text(MeetingTranscriptText.clockText(offsetSeconds: turn.startOffsetSeconds))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(WispColor.textTertiary)
            }
            Text(turn.text)
                .font(.callout)
                .foregroundStyle(WispColor.textPrimary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Notes

    private func notesEditor(height: CGFloat) -> some View {
        TextEditor(text: $notesText)
            .font(.body)
            .scrollContentBackground(.hidden)
            .padding(8)
            .frame(height: height)
            .background(fieldBackground)
            .overlay(alignment: .topLeading) {
                if notesText.isEmpty {
                    Text("Your notes. Type what matters; Wisp catches the rest.")
                        .font(.body)
                        .foregroundStyle(WispColor.textTertiary)
                        .padding(.top, 8).padding(.leading, 13)
                        .allowsHitTesting(false)
                }
            }
    }

    private var fieldBackground: some View {
        RoundedRectangle(cornerRadius: WispRadius.small, style: .continuous)
            .fill(WispColor.groupedCardBackground)
            .overlay(
                RoundedRectangle(cornerRadius: WispRadius.small, style: .continuous)
                    .strokeBorder(WispColor.cardSeparator, lineWidth: 0.5)
            )
    }

    // MARK: After

    @ViewBuilder
    private func resultBlock(_ meeting: MeetingRecord) -> some View {
        switch meeting.status {
        case .summarizing:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Writing the notes…").foregroundStyle(WispColor.textSecondary)
            }
        case .failed:
            VStack(alignment: .leading, spacing: 8) {
                Text(meeting.failureReason ?? "The notes couldn't be written.")
                    .foregroundStyle(WispColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Try again") { session.retrySummary(meetingID: meetingID) }
                    .buttonStyle(WispPillButtonStyle())
                    .pointerCursor()
            }
        case .done, .recording:
            if let reason = meeting.failureReason, meeting.summary == nil {
                Text(reason).foregroundStyle(WispColor.textSecondary)
            }
            if let summary = meeting.summary {
                summaryView(summary, meeting: meeting)
            }
            if let reason = meeting.failureReason, meeting.summary != nil {
                Label(reason, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(WispColor.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func summaryView(_ summary: MeetingSummary, meeting: MeetingRecord) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            if !summary.overview.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    sectionLabel("Summary")
                    Text(summary.overview)
                        .foregroundStyle(WispColor.textPrimary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            bulletSection("Decisions", summary.decisions)
            if !summary.actionItems.isEmpty {
                actionItemsView(summary.actionItems, meeting: meeting)
            }
            bulletSection("Follow-ups", summary.followUps)
            HStack(spacing: 8) {
                Button(copiedNotice ? "Copied" : "Copy notes") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(MeetingNotesDocument.markdown(for: meeting), forType: .string)
                    copiedNotice = true
                    Task { try? await Task.sleep(for: .seconds(2)); copiedNotice = false }
                }
                .buttonStyle(WispPillButtonStyle(isProminent: false))
                .pointerCursor()
                Button("Write again") { session.retrySummary(meetingID: meetingID) }
                    .buttonStyle(WispPillButtonStyle(isProminent: false))
                    .pointerCursor()
                    .help("Writes the summary again, with your notes as they are now.")
            }
        }
    }

    @ViewBuilder
    private func bulletSection(_ title: String, _ lines: [String]) -> some View {
        if !lines.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                sectionLabel(title)
                ForEach(lines, id: \.self) { line in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("•").foregroundStyle(WispColor.textTertiary)
                        Text(line)
                            .foregroundStyle(WispColor.textPrimary)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    private func actionItemsView(_ items: [MeetingActionItem], meeting: MeetingRecord) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            sectionLabel("Action items")
            ForEach(items, id: \.self) { item in
                let alreadySent = meeting.actionItemsSentToReminders.contains(item.text)
                Toggle(isOn: Binding(
                    get: { selectedActionItems.contains(item) },
                    set: { isOn in
                        if isOn { selectedActionItems.insert(item) } else { selectedActionItems.remove(item) }
                    }
                )) {
                    HStack(spacing: 6) {
                        if let owner = item.owner {
                            Text(owner)
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(Capsule().fill(WispColor.surface2))
                                .foregroundStyle(WispColor.textSecondary)
                        }
                        Text(item.text)
                            .foregroundStyle(alreadySent ? WispColor.textTertiary : WispColor.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                        if alreadySent {
                            Text("in Reminders").font(.caption).foregroundStyle(WispColor.textTertiary)
                        }
                    }
                }
                .toggleStyle(.checkbox)
                .disabled(alreadySent)
            }
            HStack(spacing: 10) {
                Button(isAddingToReminders ? "Adding…" : "Add \(selectedActionItems.count) to Reminders") {
                    let items = items.filter { selectedActionItems.contains($0) }
                    isAddingToReminders = true
                    Task {
                        remindersMessage = await session.addToReminders(items, meetingID: meetingID)
                        selectedActionItems.removeAll()
                        isAddingToReminders = false
                    }
                }
                .buttonStyle(WispPillButtonStyle(isProminent: false))
                .disabled(selectedActionItems.isEmpty || isAddingToReminders)
                .pointerCursor()
                if let remindersMessage {
                    Text(remindersMessage).font(.caption).foregroundStyle(WispColor.textTertiary)
                }
            }
            .padding(.top, 2)
        }
        .onAppear {
            // Yours are ticked to start with; nothing is added until the click.
            if selectedActionItems.isEmpty {
                selectedActionItems = Set(items.filter {
                    MeetingSummaryPrompt.isUsersItem($0, userFirstName: nil) && !meeting.actionItemsSentToReminders.contains($0.text)
                })
            }
        }
    }

    @ViewBuilder
    private func transcriptBlock(_ meeting: MeetingRecord) -> some View {
        if !meeting.segments.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Button {
                    withAnimation(WispMotion.quick) { isTranscriptExpanded.toggle() }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: isTranscriptExpanded ? "chevron.down" : "chevron.right")
                            .font(.caption)
                        Text("Transcript")
                            .font(.callout.weight(.semibold))
                    }
                    .foregroundStyle(WispColor.textSecondary)
                }
                .buttonStyle(.plain)
                .pointerCursor()
                if isTranscriptExpanded {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(Array(MeetingTranscriptText.turns(meeting.segments).enumerated()), id: \.offset) { _, turn in
                            turnView(turn)
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(fieldBackground)
                }
            }
        }
    }

    private func sectionLabel(_ text: String) -> some View {
        Text(text)
            .font(.callout.weight(.semibold))
            .foregroundStyle(WispColor.textSecondary)
    }
}

private struct MeetingSettingsSheet: View {
    @Binding var isPresented: Bool
    @ObservedObject private var preferences = MeetingPreferences.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Meeting settings")
                .font(.title3.weight(.semibold))
            SettingRow(title: "Offer to take notes", detail: "When a call starts. Wisp never records without your click.") {
                Toggle("Offer to take notes", isOn: $preferences.offersWhenMeetingStarts).labelsHidden().toggleStyle(.switch)
            }
            SettingRow(title: "Add meetings to your Brain", detail: "A page per meeting, linked from the people invited.") {
                Toggle("Add meetings to your Brain", isOn: $preferences.addsToBrain).labelsHidden().toggleStyle(.switch)
            }
            SettingRow(
                title: "Use Wisp's chat model",
                detail: !preferences.usesChatModel
                    ? "Off: the local model writes the notes on this Mac."
                    : BuddyChatProviderSelection.current.sendsScreenshotsOffThisMachine
                        ? "Your transcript goes to \(BuddyChatProviderSelection.current.displayName) to be summarized."
                        : "On: \(BuddyChatProviderSelection.current.displayName) writes the notes, still on this Mac."
            ) {
                Toggle("Use Wisp's chat model", isOn: $preferences.usesChatModel).labelsHidden().toggleStyle(.switch)
            }
            Divider()
            HStack {
                Spacer()
                Button("Done") { isPresented = false }
                    .buttonStyle(WispPillButtonStyle())
                    .keyboardShortcut(.defaultAction)
                    .pointerCursor()
            }
        }
        .padding(20)
        .frame(width: 460)
    }
}
