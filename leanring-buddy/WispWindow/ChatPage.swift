//
//  ChatPage.swift
//  leanring-buddy
//
//  The Wisp window's main page: a chat. Three faces, chosen by `ChatDisplay`:
//
//  - a new chat: a greeting, one box to ask in, Needs you, the few things coming up, and today's suggestions,
//  - the open chat: the thread with the box under it, and background work with a Stop above the box,
//  - a past chat from the sidebar, for reading back.
//
//  Threads are built from `AgentTaskRegistry` (question = record title, answer = final text). A
//  question goes through `CompanionManager.askTypedQuestion`, the same turn as the text composer.
//  Screen capture excludes Wisp's own windows, so the turn sees the user's work behind this window,
//  not the window itself.
//

import AppKit
import EventKit
import SwiftUI

struct ChatPage: View {
    @ObservedObject var companionManager: CompanionManager
    @ObservedObject var taskRegistry: AgentTaskRegistry
    @ObservedObject var router: WispWindowRouter
    @ObservedObject private var boundaryStore = ConversationBoundaryStore.shared

    @State private var draftText = ""
    @State private var recentlyCopiedRecordID: UUID?

    static let columnWidth: CGFloat = 680
    private let threadBottomAnchorID = "thread-bottom"

    var body: some View {
        switch router.chatDisplay(records: taskRegistry.records, boundaries: boundaryStore.boundaries) {
        case .start:
            startPage
        case .live(let session):
            VStack(spacing: 0) {
                thread(session)
                VStack(spacing: 8) {
                    RunningWorkStrip(taskRegistry: taskRegistry)
                    ChatComposer(
                        text: $draftText, placeholder: "Ask a follow-up", companionManager: companionManager,
                        onSubmit: continueChat
                    )
                }
                .frame(maxWidth: Self.columnWidth)
                .padding(.horizontal, 28)
                .padding(.top, 6)
                .padding(.bottom, 18)
            }
        case .past(let session):
            VStack(spacing: 0) {
                thread(session)
                HStack(spacing: 12) {
                    Text("An earlier chat, from \(session.startedAt.formatted(date: .abbreviated, time: .shortened))")
                        .font(WispFont.callout)
                        .foregroundStyle(WispColor.textSecondary)
                    Button("New chat") { router.select(.home) }
                        .buttonStyle(WispPillButtonStyle(isProminent: false))
                        .controlSize(.small)
                        .pointerCursor()
                }
                .padding(.top, 10)
                .padding(.bottom, 20)
            }
        }
    }

    // MARK: - New chat

    private var startPage: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(spacing: 22) {
                    StartGreeting(companionManager: companionManager, taskRegistry: taskRegistry)
                    VStack(spacing: 10) {
                        ChatComposer(
                            text: $draftText, placeholder: "Ask anything", companionManager: companionManager,
                            onSubmit: startChat
                        )
                        TalkHint()
                    }
                    VStack(alignment: .leading, spacing: 20) {
                        if !companionManager.allPermissionsGranted { SetupSection(companionManager: companionManager) }
                        RunningWorkStrip(taskRegistry: taskRegistry)
                        NeedsYouList(companionManager: companionManager, taskRegistry: taskRegistry, router: router)
                        ComingUpList(router: router)
                        SuggestedList(companionManager: companionManager, onAsk: startChat)
                    }
                    .padding(.top, 6)
                }
                .frame(maxWidth: 600)
                .padding(.horizontal, 28)
                .padding(.bottom, 28)
                // The box sits at a comfortable height, and moves up only when the window is short.
                .padding(.top, max(24, geometry.size.height * 0.16))
                .frame(maxWidth: .infinity)
            }
        }
    }

    private func startChat(_ question: String) {
        companionManager.startNewConversation()
        router.select(WispPage.chat)
        companionManager.askTypedQuestion(question)
    }

    private func continueChat(_ question: String) {
        ConversationBoundaryStore.shared.markContinuation()
        companionManager.askTypedQuestion(question)
    }

    // MARK: - Thread

    /// Changes whenever the newest exchange grows or settles, so the thread
    /// scrolls to follow it.
    private func scrollSignature(of session: NotchConversationSession) -> String {
        guard let newestRecord = session.exchanges.last else { return "" }
        return "\(newestRecord.id)|\(newestRecord.status.displayName)|\(newestRecord.finalText?.count ?? 0)|\(companionManager.browserActivityText)"
    }

    private func thread(_ session: NotchConversationSession) -> some View {
        ScrollViewReader { scrollProxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 26) {
                    ForEach(session.exchanges) { record in
                        VStack(alignment: .leading, spacing: 14) {
                            question(record)
                            answer(record, isNewest: record.id == session.exchanges.last?.id)
                        }
                    }
                    Color.clear
                        .frame(height: 1)
                        .id(threadBottomAnchorID)
                }
                .padding(.horizontal, 28)
                .padding(.vertical, 20)
                .frame(maxWidth: Self.columnWidth + 56)
                .frame(maxWidth: .infinity)
            }
            .onAppear {
                scrollProxy.scrollTo(threadBottomAnchorID, anchor: .bottom)
            }
            .onChange(of: scrollSignature(of: session)) { _, _ in
                withAnimation(.easeOut(duration: 0.2)) {
                    scrollProxy.scrollTo(threadBottomAnchorID, anchor: .bottom)
                }
            }
        }
        // Another chat opens at its own end rather than at the last one's scroll position.
        .id(session.id)
    }

    private func question(_ record: AgentTaskRecord) -> some View {
        HStack {
            Spacer(minLength: 80)
            HStack(spacing: 6) {
                // A routine run's title is a label, not something the user typed.
                if !record.isUsersOwnQuestion {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(WispColor.textSecondary)
                }
                Text(record.title)
                    .font(.system(size: 14))
                    .foregroundStyle(WispColor.textPrimary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(WispColor.surface3))
        }
    }

    private func answer(_ record: AgentTaskRecord, isNewest: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            answerBody(record, isNewest: isNewest)
            answerFooter(record)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func answerBody(_ record: AgentTaskRecord, isNewest: Bool) -> some View {
        let answerText = record.displayedAnswer
        switch record.status {
        case .running, .waitingForApproval:
            HStack(spacing: 8) {
                WispMark(state: .thinking, size: 18, ink: WispColor.textPrimary).frame(width: 20, height: 20)
                Text(liveStatusText(for: record, isNewest: isNewest))
                    .font(.system(size: 13))
                    .foregroundStyle(WispColor.textSecondary)
                    .lineLimit(2)
            }
        case .failed(let failureReason):
            Text(answerText.isEmpty ? failureReason : answerText)
                .font(.system(size: 14))
                .foregroundStyle(DS.Colors.destructiveText)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        case .cancelled, .interrupted:
            Text(record.status == .interrupted ? "Interrupted. Wisp quit while this was running." : "Stopped.")
                .font(.system(size: 13))
                .foregroundStyle(WispColor.textTertiary)
        case .succeeded:
            Text(answerText.isEmpty ? AttributedString("Done.") : BuddyAnswerFormatting.attributedAnswer(answerText))
                .font(.system(size: 14))
                .foregroundStyle(WispColor.textPrimary)
                .lineSpacing(4)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The running turn's live step when it's a browser task, else a plain status.
    private func liveStatusText(for record: AgentTaskRecord, isNewest: Bool) -> String {
        if record.status == .waitingForApproval {
            return "Waiting for your ok under the notch"
        }
        if isNewest && !companionManager.browserActivityText.isEmpty {
            return companionManager.browserActivityText
        }
        return record.steps.last?.summary ?? "Thinking…"
    }

    private func answerFooter(_ record: AgentTaskRecord) -> some View {
        let answerText = record.displayedAnswer
        return HStack(spacing: 12) {
            if !record.status.isTerminal && record.status != .waitingForApproval {
                footerButton("Stop", symbolName: "stop.fill") { companionManager.stopCurrentTask() }
            }
            if record.status == .succeeded && !answerText.isEmpty {
                let isJustCopied = recentlyCopiedRecordID == record.id
                footerButton(isJustCopied ? "Copied" : "Copy", symbolName: isJustCopied ? "checkmark" : "doc.on.doc") {
                    copyToClipboard(answerText, fromRecordID: record.id)
                }
            }
            Text(record.startedAt.formatted(date: .omitted, time: .shortened))
                .font(WispFont.caption)
                .foregroundStyle(WispColor.textTertiary)
        }
    }

    private func footerButton(_ title: String, symbolName: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbolName)
                .font(WispFont.caption)
                .foregroundStyle(WispColor.textSecondary)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointerCursor()
    }

    private func copyToClipboard(_ answerText: String, fromRecordID recordID: UUID) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(answerText, forType: .string)
        recentlyCopiedRecordID = recordID
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.6))
            if recentlyCopiedRecordID == recordID {
                recentlyCopiedRecordID = nil
            }
        }
    }
}

extension WispWindowRouter {
    /// What the chat shows right now, for the page, the sidebar and the top bar alike.
    func chatDisplay(records: [AgentTaskRecord], boundaries: ConversationBoundaries, now: Date = Date()) -> ChatDisplay {
        ChatDisplay.resolve(
            isNewChat: selectedPage == .home,
            openSessionID: openChatID,
            sessionsNewestFirst: NotchConversationSessionGrouper.sessions(from: records, boundaries: boundaries),
            boundaries: boundaries,
            now: now
        )
    }
}

// MARK: - Composer

/// The one box to type in: Return asks, "/" lists the routines.
struct ChatComposer: View {
    @Binding var text: String
    let placeholder: String
    @ObservedObject var companionManager: CompanionManager
    let onSubmit: (String) -> Void

    @ObservedObject private var routineStore = RoutineStore.shared
    @ObservedObject private var router = WispWindowRouter.shared
    @FocusState private var isFocused: Bool

    private var trimmedText: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Routines whose name contains what follows the "/"; all of them for a bare "/".
    private var matchingRoutines: [WispRoutine] {
        guard text.hasPrefix("/") else { return [] }
        let routineQuery = text.dropFirst().trimmingCharacters(in: .whitespaces)
        let matches = routineQuery.isEmpty
            ? routineStore.routines
            : routineStore.routines.filter { $0.name.localizedCaseInsensitiveContains(routineQuery) }
        return Array(matches.prefix(5))
    }

    var body: some View {
        VStack(spacing: 6) {
            if !matchingRoutines.isEmpty { routineList }
            HStack(alignment: .bottom, spacing: 8) {
                TextField(companionManager.voiceState == .listening ? "Listening…" : placeholder, text: $text, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14.5))
                    .lineLimit(1...6)
                    .focused($isFocused)
                    .padding(.vertical, 7)
                    .onSubmit(submit)
                Button(action: submit) {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(trimmedText.isEmpty ? WispColor.textTertiary : WispColor.background)
                        .frame(width: 32, height: 32)
                        .background(Circle().fill(trimmedText.isEmpty ? WispColor.surface4.opacity(0.6) : WispColor.textPrimary))
                        .contentShape(Circle())
                }
                .buttonStyle(PressableScaleButtonStyle())
                .disabled(trimmedText.isEmpty)
                .pointerCursor(isEnabled: !trimmedText.isEmpty)
                .accessibilityLabel("Send")
                .nativeTooltip("Send (Return). Wisp can look at your screen behind this window.")
            }
            .padding(.leading, 16)
            .padding(.trailing, 7)
            .padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 21, style: .continuous).fill(WispColor.surface2))
            .overlay(
                RoundedRectangle(cornerRadius: 21, style: .continuous)
                    .strokeBorder(isFocused ? WispColor.textTertiary.opacity(0.7) : WispColor.cardSeparator, lineWidth: 1)
            )
            .animation(WispMotion.smooth, value: isFocused)
        }
        .onAppear { isFocused = true }
        // The ⌘K bar takes the cursor; hand it back when the bar closes.
        .onChange(of: router.isCommandBarPresented) { _, isPresented in
            isFocused = !isPresented
        }
    }

    private var routineList: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(matchingRoutines) { routine in
                Button { run(routine) } label: {
                    HStack(spacing: 10) {
                        Image(systemName: routine.symbolName)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(WispColor.textSecondary)
                            .frame(width: 18)
                        Text(routine.name)
                            .font(WispFont.bodyMedium)
                            .foregroundStyle(WispColor.textPrimary)
                        Spacer(minLength: 0)
                        // Return runs the first match.
                        if routine.id == matchingRoutines.first?.id {
                            Text("↩").font(WispFont.caption).foregroundStyle(WispColor.textTertiary)
                        }
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 34)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .pointerCursor()
            }
        }
        .padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(WispColor.surface2))
    }

    private func submit() {
        guard !trimmedText.isEmpty else { return }
        if let routine = matchingRoutines.first { return run(routine) }
        // A "/" with no match is asked as a plain question, minus the slash.
        let question = trimmedText.hasPrefix("/")
            ? trimmedText.dropFirst().trimmingCharacters(in: .whitespaces) : trimmedText
        guard !question.isEmpty else { return }
        text = ""
        onSubmit(question)
    }

    private func run(_ routine: WispRoutine) {
        text = ""
        WispWindowNavigator.runOnUsersWork { companionManager.runRoutine(withID: routine.id) }
    }
}

// MARK: - Pieces of the main page

struct MainPageHeading: View {
    let title: String
    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(WispColor.textSecondary)
            .padding(.bottom, 4)
            .accessibilityAddTraits(.isHeader)
    }
}

struct MainPageLink: View {
    let title: String
    let action: () -> Void
    init(_ title: String, action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }

    var body: some View {
        Button(title, action: action)
            .buttonStyle(.plain)
            .font(.system(size: 12))
            .foregroundStyle(WispColor.textSecondary)
            .pointerCursor()
    }
}

struct MainPageHairline: View {
    var body: some View {
        Rectangle().fill(WispColor.cardSeparator.opacity(0.6)).frame(height: 0.5)
    }
}

/// The day's buddy while Buddies are shown, else Wisp's own mark, over a plain greeting.
private struct StartGreeting: View {
    @ObservedObject var companionManager: CompanionManager
    @ObservedObject var taskRegistry: AgentTaskRegistry
    @ObservedObject private var buddyStore = BuddyStore.shared
    @ObservedObject private var buddiesPreference = WispBuddiesPreference.shared

    var body: some View {
        let now = Date()
        let dayBuddy = buddyStore.dayBuddy(on: now)
        VStack(spacing: 12) {
            if let dayBuddy {
                BuddyCharacter(
                    colorIndex: dayBuddy.colorIndex, size: 64,
                    mood: buddyStore.mood(of: dayBuddy, in: taskRegistry), liveliness: .full, looksAtPointer: true
                )
            } else {
                WispMark(state: companionManager.islandState.markState, size: 36, ink: WispColor.textPrimary).frame(width: 40, height: 40)
            }
            Text(dayBuddy.map { BuddyStore.greetingLine(for: $0, hour: hour(of: now)) } ?? plainGreeting(hour: hour(of: now)))
                .font(WispFont.hero)
                .foregroundStyle(WispColor.textPrimary)
                .multilineTextAlignment(.center)
        }
    }

    private func hour(of date: Date) -> Int { Calendar.current.component(.hour, from: date) }

    private func plainGreeting(hour: Int) -> String {
        switch hour {
        case 5..<12: return "Good morning"
        case 12..<18: return "Good afternoon"
        default: return "Good evening"
        }
    }
}

private struct TalkHint: View {
    @ObservedObject private var bindingStore = ShortcutBindingStore.shared

    var body: some View {
        Text("or hold \(bindingStore.primaryHoldChord.displayText) anywhere and talk")
            .font(WispFont.callout)
            .foregroundStyle(WispColor.textTertiary)
    }
}

/// Until every permission is granted Wisp can't hear or see anything, so the checklist sits right
/// under the box rather than hiding in Settings.
private struct SetupSection: View {
    @ObservedObject var companionManager: CompanionManager

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            MainPageHeading(companionManager.hasEverHadAllPermissions ? "Wisp needs its permissions back" : "Finish setting up Wisp")
            if !companionManager.hasEverHadAllPermissions {
                Text("Wisp only takes a screenshot while you're asking something.")
                    .font(WispFont.callout)
                    .foregroundStyle(WispColor.textSecondary)
            }
            PermissionsChecklist(companionManager: companionManager)
        }
    }
}

/// Jobs and other background work under way, each with a Stop. The chat's own turn has its Stop
/// in the thread.
struct RunningWorkStrip: View {
    @ObservedObject var taskRegistry: AgentTaskRegistry

    var body: some View {
        let runningRecords = taskRegistry.runningRecords.filter { $0.kind == .background }
        VStack(spacing: 0) {
            ForEach(runningRecords) { runningRecord in
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small).frame(width: 20)
                    Text(runningRecord.title)
                        .font(WispFont.bodyMedium)
                        .foregroundStyle(WispColor.textPrimary)
                        .lineLimit(1)
                    Text(runningRecord.status == .waitingForApproval ? "Waiting for your ok" : (runningRecord.steps.last?.summary ?? "Working"))
                        .font(WispFont.callout)
                        .foregroundStyle(WispColor.textSecondary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Button("Stop") { taskRegistry.cancelTask(runningRecord.id) }
                        .buttonStyle(WispPillButtonStyle(isProminent: false))
                        .controlSize(.small)
                        .pointerCursor()
                }
                .padding(.vertical, 6)
            }
        }
        .animation(WispMotion.island, value: runningRecords.map(\.id))
    }
}

/// At most three plain rows: the checklist, the next meeting, the next run. The rest is on the
/// Today page. Draws nothing on a day with none of them, and never asks for calendar access.
private struct ComingUpList: View {
    @ObservedObject var router: WispWindowRouter
    @ObservedObject private var jobsEngine = JobsEngine.shared
    @ObservedObject private var automationEngine = AutomationEngine.shared
    @State private var nextEvent: CalendarGlanceEvent?

    private struct Row: Identifiable {
        let symbolName: String
        let title: String
        let detail: String
        let page: WispPage
        var id: String { symbolName }
    }

    private var rows: [Row] {
        var rows: [Row] = []
        let checklist = jobsEngine.todayChecklist
        if let nextItem = checklist.first(where: { !$0.isCompleted }) {
            let doneCount = checklist.filter(\.isCompleted).count
            rows.append(Row(symbolName: "checklist", title: nextItem.title, detail: "\(doneCount) of \(checklist.count) done", page: .today))
        }
        if let nextEvent {
            rows.append(Row(symbolName: "calendar", title: nextEvent.title, detail: HomeTab.upcomingEventDetail(nextEvent), page: .today))
        }
        if let nextRun = WispScheduledPolicy.currentItems().first {
            rows.append(Row(
                symbolName: "bolt", title: nextRun.title, detail: AutomationDisplayText.whenText(nextRun.nextRun),
                page: nextRun.source == .workflow ? .workflows : .automations
            ))
        }
        return rows
    }

    var body: some View {
        let rows = rows
        VStack(alignment: .leading, spacing: 0) {
            if !rows.isEmpty {
                HStack {
                    MainPageHeading("Coming up")
                    Spacer(minLength: 0)
                    MainPageLink("Today") { router.select(.today) }
                }
                ForEach(rows) { row in
                    Button { router.select(row.page) } label: {
                        HStack(spacing: 12) {
                            Image(systemName: row.symbolName)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(WispColor.textSecondary)
                                .frame(width: 20)
                            Text(row.title)
                                .font(WispFont.body)
                                .foregroundStyle(WispColor.textPrimary)
                                .lineLimit(1)
                            Spacer(minLength: 12)
                            Text(row.detail)
                                .font(WispFont.callout)
                                .foregroundStyle(WispColor.textSecondary)
                                .lineLimit(1)
                        }
                        .frame(height: 38)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .pointerCursor()
                    .overlay(alignment: .bottom) { MainPageHairline() }
                }
            }
        }
        .task {
            while !Task.isCancelled {
                if WispDemoMode.isOn || EKEventStore.authorizationStatus(for: .event) == .fullAccess {
                    nextEvent = (try? await CalendarDataProvider.shared.snapshot())?.events.first
                }
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }
}

/// The day's suggestions, three at most; running one brings up the next. Draws nothing without any.
private struct SuggestedList: View {
    @ObservedObject var companionManager: CompanionManager
    let onAsk: (String) -> Void
    @ObservedObject private var briefing = MorningBriefingController.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !briefing.pendingSuggestions.isEmpty {
                HStack {
                    MainPageHeading("Suggested")
                    Spacer(minLength: 0)
                    MainPageLink("Dismiss") { briefing.dismiss() }
                }
                ForEach(briefing.pendingSuggestions.prefix(3)) { suggestion in
                    Button { run(suggestion) } label: {
                        HStack(spacing: 12) {
                            Image(systemName: suggestion.symbolName)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(WispColor.textSecondary)
                                .frame(width: 20)
                            Text(suggestion.title)
                                .font(WispFont.body)
                                .foregroundStyle(WispColor.textPrimary)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .frame(height: 38)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .pointerCursor()
                    .overlay(alignment: .bottom) { MainPageHairline() }
                }
            }
        }
    }

    private func run(_ suggestion: MorningSuggestion) {
        switch suggestion.action {
        case .askQuestion(let question):
            briefing.remove(suggestion)
            onAsk(question)
        case .runRoutine(let routineID):
            briefing.remove(suggestion)
            WispWindowNavigator.runOnUsersWork { companionManager.runRoutine(withID: routineID) }
        case .connectCalendar:
            briefing.connectCalendar(suggestion)
        }
    }
}
