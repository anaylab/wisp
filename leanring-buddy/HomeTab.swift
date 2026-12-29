//
//  HomeTab.swift
//  leanring-buddy
//
//  The Library's Today page: the day at a glance, as a bento grid of live widgets
//  (`WispBentoTile`) rather than a column of settings-like cards:
//
//  - today's checklist, tickable,
//  - running work with a Stop, ringed by a flowing rim while it runs,
//  - the next scheduled runs, the next meetings and the brain (and buddies while shown),
//  - routines one click away, recent answers to copy, and what Wisp did today, hour by hour.
//
//  Asking and Needs you live on the main page (`ChatPage`, `NeedsYouList`).
//
//  Two columns of tiles when there is room, one when the window is narrow. Fully adaptive
//  (light/dark) via the `WispColor` tokens.
//

import AppKit
import EventKit
import SwiftUI

struct HomeTab: View {
    @ObservedObject var taskRegistry: AgentTaskRegistry
    @ObservedObject private var companionManager: CompanionManager
    @ObservedObject private var routineStore = RoutineStore.shared
    @ObservedObject private var brainStore = BrainStore.shared
    @ObservedObject private var brainIngestQueue = BrainIngestQueue.shared
    @ObservedObject private var buddyStore = BuddyStore.shared
    @ObservedObject private var buddiesPreference = WispBuddiesPreference.shared
    @ObservedObject private var jobsEngine = JobsEngine.shared
    @ObservedObject private var streakStore = ChecklistStreakStore.shared
    @ObservedObject private var advancedFeatures = WispAdvancedFeaturesPreference.shared

    /// Moves the Wisp window to another page (e.g. "All routines").
    let onSelectPage: (WispPage) -> Void

    @State private var calendarState: TodayCalendarState = .loading
    /// The recent answer whose Copy button just fired, for its checkmark.
    @State private var recentlyCopiedRecordID: UUID?

    init(
        taskRegistry: AgentTaskRegistry,
        companionManager: CompanionManager,
        onSelectPage: @escaping (WispPage) -> Void
    ) {
        self.taskRegistry = taskRegistry
        self.companionManager = companionManager
        self.onSelectPage = onSelectPage
    }

    /// How often the page re-reads the calendar while
    /// it is on screen. The loop stops when the page goes away.
    private let refreshIntervalSeconds: UInt64 = 30

    private let tileSpacing = WispBentoMetrics.gridSpacing

    /// The width of the page's content column, measured as it lays out.
    @State private var contentWidth: CGFloat = 0
    /// Below this the tiles stack in one column. Matches the widest row of the
    /// wide grid (buddies + up next + brain, with spacing).
    private let wideGridMinimumWidth: CGFloat = 720

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: tileSpacing) {
                // Chosen from the measured width rather than `ViewThatFits`,
                // which measures text at its (very wide) ideal width and so always
                // fell back to one column.
                if contentWidth >= wideGridMinimumWidth {
                    wideGrid
                } else {
                    narrowGrid
                }
            }
            .padding(.horizontal, WispSpacing.xxl)
            .padding(.vertical, WispSpacing.xl)
            .frame(maxWidth: 1100, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
        }
        // The page's own width: measuring the tiles would count their overflow and never drop
        // back to one column.
        .onGeometryChange(for: CGFloat.self) { geometry in
            geometry.size.width - 2 * WispSpacing.xxl
        } action: { availableWidth in
            contentWidth = availableWidth
        }
        .task {
            while !Task.isCancelled {
                await refreshLiveData()
                try? await Task.sleep(nanoseconds: refreshIntervalSeconds * 1_000_000_000)
            }
        }
    }

    // MARK: - Grid

    /// Rows of tiles; each row is held to the height of its tallest tile so
    /// the grid's edges line up.
    private var wideGrid: some View {
        VStack(alignment: .leading, spacing: tileSpacing) {
            checklistTile.wispEntrance(order: 2)
            runningNowTile.wispEntrance(order: 2)

            HStack(alignment: .top, spacing: tileSpacing) {
                if !buddiesPreference.isHidden {
                    buddiesTile.frame(minWidth: 160)
                }
                automationNextRunsTile.frame(minWidth: 160)
                upNextTile.frame(minWidth: 160)
                if advancedFeatures.isEnabled {
                    brainTile.frame(width: 150)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .wispEntrance(order: 3)

            HStack(alignment: .top, spacing: tileSpacing) {
                routinesTile.frame(minWidth: 240)
                recentAnswersTile.frame(minWidth: 220)
                todayTile(fillsRowHeight: true).frame(width: 210)
            }
            .fixedSize(horizontal: false, vertical: true)
            .wispEntrance(order: 4)
        }
    }

    /// One column; each tile keeps its natural height (in a row the tiles
    /// stretch to match each other, here there is nothing to match).
    private var narrowGrid: some View {
        VStack(alignment: .leading, spacing: tileSpacing) {
            checklistTile.wispEntrance(order: 2)
            runningNowTile.wispEntrance(order: 2)
            todayTile(fillsRowHeight: false).wispEntrance(order: 3)
            if !buddiesPreference.isHidden {
                buddiesTile.wispEntrance(order: 3)
            }
            automationNextRunsTile.wispEntrance(order: 4)
            upNextTile.wispEntrance(order: 4)
            routinesTile.wispEntrance(order: 4)
            if advancedFeatures.isEnabled {
                brainTile.wispEntrance(order: 5)
            }
            recentAnswersTile.wispEntrance(order: 5)
        }
    }

    // MARK: - Next automation runs

    /// The soonest scheduled automations. The tile itself belongs to the
    /// Automations views; Today only gives it a place on the grid.
    private var automationNextRunsTile: some View {
        AutomationNextRunsTile()
    }

    // MARK: - Checklist

    /// Today's checklist from the Jobs engine (set up on the Canvas page): Canvas due dates and calendar
    /// events, tickable here, with Reminders as the source of
    /// truth. Without one, a single pill leads to Canvas setup.
    private var checklistTile: some View {
        let checklistItems = jobsEngine.todayChecklist
        let completedCount = checklistItems.filter(\.isCompleted).count
        let isFinished = !checklistItems.isEmpty && completedCount == checklistItems.count
        let maximumVisibleRows = 6
        return WispBentoTile(
            title: "Today's checklist",
            symbolName: "checklist",
            accessory: AnyView(
                Group {
                    if checklistItems.isEmpty {
                        WispBentoLink(title: "Canvas") { onSelectPage(.canvas) }
                    } else {
                        Text(isFinished && streakStore.currentStreakDays >= 2
                             ? "\(streakStore.currentStreakDays)-day streak"
                             : "\(completedCount) of \(checklistItems.count)")
                            .font(WispFont.caption)
                            .foregroundStyle(WispColor.textSecondary)
                            // Digits roll over when a task is ticked, rather than swapping.
                            .contentTransition(.numericText())
                            .animation(WispMotion.pop, value: completedCount)
                            .playfulBounce(trigger: streakStore.celebrationTrigger)
                            .background {
                                PlayfulBurst(trigger: streakStore.celebrationTrigger, accentColor: WispColor.accentText)
                                    .frame(width: 80, height: 80)
                            }
                    }
                }
            )
        ) {
            VStack(alignment: .leading, spacing: 2) {
                if checklistItems.isEmpty {
                    HStack(spacing: 10) {
                        Text(jobsEngine.hasCanvasFeed ? "Nothing planned yet" : "Nothing set up yet")
                            .font(.callout)
                            .foregroundStyle(WispColor.textSecondary)
                        Spacer(minLength: 0)
                        Button(jobsEngine.hasCanvasFeed ? "Plan my day" : "Set up Canvas") {
                            if jobsEngine.hasCanvasFeed {
                                Task { await jobsEngine.rebuildChecklistNow() }
                            } else {
                                onSelectPage(.canvas)
                            }
                        }
                        .buttonStyle(WispPillButtonStyle())
                        .controlSize(.small)
                        .pointerCursor()
                    }
                } else {
                    ForEach(checklistItems.prefix(maximumVisibleRows)) { checklistItem in
                        checklistRow(checklistItem)
                    }
                    if checklistItems.count > maximumVisibleRows {
                        WispBentoLink(title: "All \(checklistItems.count)") { onSelectPage(.canvas) }
                    }
                }
            }
        }
        .task {
            streakStore.refreshStreak(today: Date())
            await jobsEngine.refreshChecklistCompletion()
        }
        // Counted once a day, so un-ticking and ticking again doesn't celebrate twice.
        .onChange(of: isFinished, initial: true) { _, isNowFinished in
            if isNowFinished { streakStore.recordChecklistFinished(today: Date()) }
        }
    }

    private func checklistRow(_ checklistItem: ChecklistItem) -> some View {
        Button {
            Task { await jobsEngine.setChecklistItem(id: checklistItem.id, isCompleted: !checklistItem.isCompleted) }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: checklistItem.isCompleted ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 14))
                    .foregroundStyle(checklistItem.isCompleted ? WispColor.accentText : WispColor.textTertiary)
                    .contentTransition(.symbolEffect(.replace))
                Text(checklistItem.title)
                    .font(.callout)
                    .foregroundStyle(checklistItem.isCompleted ? WispColor.textTertiary : WispColor.textPrimary)
                    .strikethrough(checklistItem.isCompleted)
                    .lineLimit(1)
                Spacer(minLength: 8)
                if let subtitle = checklistItem.subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(WispColor.textTertiary)
                        .lineLimit(1)
                }
            }
            .padding(.vertical, 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointerCursor()
        .accessibilityLabel(checklistItem.title)
        .accessibilityValue(checklistItem.isCompleted ? "Done" : "Not done")
    }

    // MARK: - Today

    /// Today's interactive answers, buddy and job runs and brain changes, plus a bar
    /// per hour for the last twelve hours of everything Wisp ran.
    /// `fillsRowHeight`: beside the hero the tile is as tall as the hero, so the
    /// bars sit at its bottom; on its own it keeps its natural height.
    private func todayTile(fillsRowHeight: Bool) -> some View {
        let startOfToday = Calendar.current.startOfDay(for: Date())
        let recordsToday = taskRegistry.records.filter { $0.startedAt >= startOfToday }
        let answersTodayCount = recordsToday.filter { $0.kind == .interactive && $0.status == .succeeded }.count
        let jobRunsTodayCount = recordsToday.filter {
            $0.title.hasPrefix(AgentTaskRecord.buddyRunTitlePrefix) || $0.title.hasPrefix(AgentTaskRecord.jobRunTitlePrefix)
        }.count
        let brainChangesTodayCount = brainStore.changeRecords.filter { !$0.isUndone && $0.date >= startOfToday }.count

        return WispBentoTile(
            title: "Today",
            symbolName: "chart.bar.fill",
            tint: WispColor.intelligence,
            action: { onSelectPage(.timeline) }
        ) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 14) {
                    WispBentoStat(value: answersTodayCount, caption: "answers")
                    WispBentoStat(value: jobRunsTodayCount, caption: buddiesPreference.isHidden ? "job runs" : "buddy runs")
                    WispBentoStat(value: brainChangesTodayCount, caption: "learned")
                }
                if fillsRowHeight {
                    Spacer(minLength: 0)
                }
                VStack(alignment: .leading, spacing: 5) {
                    WispActivityBars(
                        bucketCounts: hourlyActivityCounts(),
                        highlightedBucketIndex: hourlyActivityBucketCount - 1
                    )
                    HStack {
                        Text("12h ago")
                        Spacer()
                        Text("now")
                    }
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(WispColor.textTertiary)
                }
            }
        }
        .nativeTooltip("Open History")
    }

    private let hourlyActivityBucketCount = 12

    /// How many tasks started in each of the last twelve hours, oldest first.
    private func hourlyActivityCounts() -> [Int] {
        let now = Date()
        var bucketCounts = Array(repeating: 0, count: hourlyActivityBucketCount)
        for record in taskRegistry.records {
            let hoursAgo = Int(now.timeIntervalSince(record.startedAt) / 3600)
            guard hoursAgo >= 0 && hoursAgo < hourlyActivityBucketCount else { continue }
            bucketCounts[hourlyActivityBucketCount - 1 - hoursAgo] += 1
        }
        return bucketCounts
    }

    // MARK: - Running now

    @ViewBuilder
    private var runningNowTile: some View {
        let runningRecords = taskRegistry.runningRecords
        if !runningRecords.isEmpty {
            WispBentoTile(
                title: "Running now",
                symbolName: "waveform",
                tint: WispColor.intelligence,
                isLive: true
            ) {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(runningRecords) { runningRecord in
                        runningTaskRow(runningRecord)
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }
                .animation(WispMotion.island, value: runningRecords.map(\.id))
            }
        }
    }

    private func runningTaskRow(_ runningRecord: AgentTaskRecord) -> some View {
        let isInteractiveTask = runningRecord.kind == .interactive
        return HStack(alignment: .center, spacing: 10) {
            ProgressView()
                .controlSize(.small)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(runningRecord.title)
                    .font(WispFont.bodyMedium)
                    .foregroundStyle(WispColor.textPrimary)
                    .lineLimit(1)
                Text(runningTaskStatusLine(runningRecord))
                    .font(WispFont.callout)
                    .foregroundStyle(WispColor.textSecondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Button {
                if isInteractiveTask {
                    companionManager.stopCurrentTask()
                } else {
                    taskRegistry.cancelTask(runningRecord.id)
                }
            } label: {
                Label("Stop", systemImage: "stop.fill")
                    .font(WispFont.caption)
            }
            .buttonStyle(WispPillButtonStyle(isProminent: false))
            .pointerCursor()
        }
    }

    /// For the live turn, what the browser is doing right now when a browser
    /// task is running; otherwise how long it has run and its latest step.
    private func runningTaskStatusLine(_ runningRecord: AgentTaskRecord) -> String {
        if runningRecord.status == .waitingForApproval {
            return "Waiting for your ok"
        }
        if runningRecord.kind == .interactive && !companionManager.browserActivityText.isEmpty {
            return "Step \(companionManager.browserTaskStepCount) · \(companionManager.browserActivityText)"
        }
        let elapsedMinutes = Int(runningRecord.elapsedSeconds / 60)
        let elapsedText = elapsedMinutes < 1 ? "Just started" : "\(elapsedMinutes) min"
        let kindText = runningRecord.kind == .background ? "Background" : "Now"
        if let latestStepSummary = runningRecord.steps.last?.summary {
            return "\(kindText) · \(elapsedText) · \(latestStepSummary)"
        }
        return "\(kindText) · \(elapsedText)"
    }

    // MARK: - Buddies

    private var buddiesTile: some View {
        let orderedBuddies = Array(buddyStore.orderedBuddies(in: taskRegistry).prefix(4))
        return WispBentoTile(
            title: "Buddies",
            symbolName: "person.2.fill",
            accessory: AnyView(newBuddyButton)
        ) {
            if orderedBuddies.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: -8) {
                        ForEach(0..<3, id: \.self) { colorIndex in
                            BuddyAvatar(colorIndex: colorIndex, size: 34, isWorking: true)
                        }
                    }
                    Text("A buddy takes one job off your hands and runs it on a schedule.")
                        .font(WispFont.callout)
                        .foregroundStyle(WispColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    WispBentoLink(title: "Summon a buddy", action: openNewBuddyForm)
                }
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(orderedBuddies) { buddy in
                        TodayBuddyRow(
                            buddy: buddy,
                            isWorking: buddyStore.isRunning(buddy, in: taskRegistry),
                            isUnread: buddyStore.isUnread(buddy, in: taskRegistry),
                            statusText: buddyStatusText(buddy),
                            onOpen: { openBuddy(buddy.id) }
                        )
                    }
                    if buddyStore.buddies.count > orderedBuddies.count {
                        WispBentoLink(title: "All \(buddyStore.buddies.count) buddies") {
                            onSelectPage(.buddies)
                        }
                        .padding(.top, 4)
                    }
                }
            }
        }
    }

    private var newBuddyButton: some View {
        Button(action: openNewBuddyForm) {
            Image(systemName: "plus")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(WispColor.accentText)
                .frame(width: 24, height: 24)
                .background(Circle().fill(WispColor.accentSubtle))
                .contentShape(Circle())
        }
        .buttonStyle(WispBentoPressStyle())
        .pointerCursor()
        .nativeTooltip("New buddy")
    }

    /// "Working…", the start of its latest answer, or its schedule.
    private func buddyStatusText(_ buddy: WispBuddy) -> String {
        if buddyStore.isRunning(buddy, in: taskRegistry) {
            return "Working…"
        }
        if let latestRunRecord = buddyStore.latestRunRecord(of: buddy, in: taskRegistry),
           let latestAnswer = latestRunRecord.finalText,
           !latestAnswer.isEmpty {
            return AnswerDisplayText.cleaned(latestAnswer).replacingOccurrences(of: "\n", with: " ")
        }
        return buddy.schedule.summary()
    }

    private func openBuddy(_ buddyID: UUID) {
        WispWindowRouter.shared.buddyIDToOpen = buddyID
        onSelectPage(.buddies)
    }

    private func openNewBuddyForm() {
        WispWindowRouter.shared.isNewBuddyFormRequested = true
        onSelectPage(.buddies)
    }

    // MARK: - Up next

    private var upNextTile: some View {
        WispBentoTile(title: "Calendar", symbolName: "calendar", tint: WispColor.destructiveText) {
            switch calendarState {
            case .loading:
                ProgressView().controlSize(.small)
            case .needsAccess:
                VStack(alignment: .leading, spacing: 10) {
                    Text("Your next meetings appear here. Calendar is read on this Mac only.")
                        .font(WispFont.callout)
                        .foregroundStyle(WispColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Connect Calendar") {
                        Task { await loadCalendar(requestingAccess: true) }
                    }
                    .buttonStyle(WispPillButtonStyle())
                    .pointerCursor()
                }
            case .accessDenied:
                Text("Calendar access is off. Turn it on for Wisp in System Settings › Privacy & Security › Calendars.")
                    .font(WispFont.callout)
                    .foregroundStyle(WispColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            case .loaded(let upcomingEvents):
                if upcomingEvents.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("All clear")
                            .font(.system(size: 22, weight: .semibold, design: .rounded))
                            .foregroundStyle(WispColor.textPrimary)
                        Text("Nothing on your calendar this week.")
                            .font(WispFont.callout)
                            .foregroundStyle(WispColor.textSecondary)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(upcomingEvents.prefix(3)) { upcomingEvent in
                            upcomingEventRow(upcomingEvent)
                        }
                    }
                }
            }
        }
    }

    private func upcomingEventRow(_ upcomingEvent: CalendarGlanceEvent) -> some View {
        let calendarColor = upcomingEvent.calendarColorHex.map { Color(hex: $0) } ?? WispColor.accent
        let isStartingSoon = !upcomingEvent.isAllDay
            && upcomingEvent.startDate.timeIntervalSinceNow < 15 * 60
        return HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 2)
                .fill(calendarColor)
                .frame(width: 3, height: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(upcomingEvent.title)
                    .font(WispFont.bodyMedium)
                    .foregroundStyle(WispColor.textPrimary)
                    .lineLimit(1)
                Text(Self.upcomingEventDetail(upcomingEvent))
                    .font(WispFont.callout)
                    .foregroundStyle(isStartingSoon ? WispColor.warningText : WispColor.textSecondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
    }

    /// "9:30 AM · in 12 min · Zoom", "Tuesday 2:00 PM · Room 4", "All day".
    static func upcomingEventDetail(_ upcomingEvent: CalendarGlanceEvent) -> String {
        var detailParts: [String] = []
        let secondsUntilStart = upcomingEvent.startDate.timeIntervalSinceNow
        if upcomingEvent.isAllDay {
            detailParts.append("All day")
        } else if upcomingEvent.startDate <= Date() {
            detailParts.append("Now")
        } else {
            let timeText = upcomingEvent.startDate.formatted(date: .omitted, time: .shortened)
            if !Calendar.current.isDateInToday(upcomingEvent.startDate) {
                detailParts.append("\(upcomingEvent.startDate.formatted(.dateTime.weekday(.wide))) \(timeText)")
            } else if secondsUntilStart < 60 * 60 {
                detailParts.append("\(timeText) · in \(Int((secondsUntilStart / 60).rounded(.up))) min")
            } else {
                detailParts.append(timeText)
            }
        }
        if let location = upcomingEvent.location {
            detailParts.append(location)
        }
        return detailParts.joined(separator: " · ")
    }

    // MARK: - Brain

    /// A glance at the brain: how big it is, whether it's reading something,
    /// and the latest change. The whole tile opens Brain.
    private var brainTile: some View {
        let isReading = brainIngestQueue.pendingJobCount > 0
        let latestBrainChange = brainStore.changeRecords.first { !$0.isUndone }
        return WispBentoTile(
            title: "Brain",
            symbolName: "brain",
            tint: WispColor.intelligence,
            isLive: isReading,
            action: { onSelectPage(.brainPages) }
        ) {
            VStack(alignment: .leading, spacing: 8) {
                WispBentoStat(
                    value: brainStore.pages.count,
                    caption: brainStore.pages.count == 1 ? "page" : "pages"
                )
                if isReading {
                    HStack(spacing: 6) {
                        WispPulsingDot(color: WispColor.intelligence)
                        Text("Reading \(brainIngestQueue.pendingJobCount)")
                            .font(WispFont.caption)
                            .foregroundStyle(WispColor.textSecondary)
                    }
                } else if let latestBrainChange {
                    Text(latestBrainChange.changeDescriptions.first ?? latestBrainChange.provenance.label)
                        .font(WispFont.callout)
                        .foregroundStyle(WispColor.textSecondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(latestBrainChange.date.formatted(.relative(presentation: .named)))
                        .font(WispFont.caption)
                        .foregroundStyle(WispColor.textTertiary)
                } else {
                    Text("Wisp files lasting facts from your conversations here.")
                        .font(WispFont.callout)
                        .foregroundStyle(WispColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    // MARK: - Routines

    /// Routines with a shortcut or a notch pin first — the ones the user has
    /// said they reach for.
    private var featuredRoutines: [WispRoutine] {
        let routines = routineStore.routines
        let featured = routines.filter { $0.shortcutDigit != nil || $0.isPinnedInNotch }
        let others = routines.filter { $0.shortcutDigit == nil && !$0.isPinnedInNotch }
        return Array((featured + others).prefix(4))
    }

    private var routinesTile: some View {
        WispBentoTile(
            title: "Routines",
            symbolName: "bolt.fill",
            tint: WispColor.warningText,
            accessory: AnyView(
                WispBentoLink(title: featuredRoutines.isEmpty ? "Create" : "All") {
                    onSelectPage(.routines)
                }
            )
        ) {
            if featuredRoutines.isEmpty {
                Text("Save an instruction you use often and run it in one click.")
                    .font(WispFont.callout)
                    .foregroundStyle(WispColor.textSecondary)
            } else {
                // Two across when the tile is wide enough for the names, one
                // per row otherwise, so names aren't cut to "Summa…".
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 190), spacing: 8)],
                    alignment: .leading,
                    spacing: 8
                ) {
                    ForEach(featuredRoutines) { routine in
                        TodayRoutineButton(
                            routine: routine,
                            subtitle: routineTileSubtitle(routine),
                            onRun: { WispWindowNavigator.runOnUsersWork { companionManager.runRoutine(withID: routine.id) } }
                        )
                    }
                }
            }
        }
    }

    private func routineTileSubtitle(_ routine: WispRoutine) -> String {
        if let shortcutDigit = routine.shortcutDigit {
            return RoutineStore.shortcutLabel(forDigit: shortcutDigit)
        }
        if let firstAppName = routine.suggestedAppNames.first {
            return "In \(firstAppName)"
        }
        return routine.isPinnedInNotch ? "Always suggested" : "Click to run"
    }

    // MARK: - Recent answers

    /// The last few finished questions that produced an answer.
    private var recentAnswers: [AgentTaskRecord] {
        Array(
            taskRegistry.records
                .filter { record in
                    record.kind == .interactive
                        && record.status == .succeeded
                        && !(record.finalText ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                }
                .prefix(3)
        )
    }

    private var recentAnswersTile: some View {
        WispBentoTile(
            title: "Recent answers",
            symbolName: "text.bubble.fill",
            accessory: AnyView(WispBentoLink(title: "History") { onSelectPage(.timeline) })
        ) {
            if recentAnswers.isEmpty {
                Text("Answers Wisp gives you will show up here.")
                    .font(WispFont.callout)
                    .foregroundStyle(WispColor.textSecondary)
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(recentAnswers) { answerRecord in
                        TodayRecentAnswerRow(
                            answerRecord: answerRecord,
                            isJustCopied: recentlyCopiedRecordID == answerRecord.id,
                            onCopy: { copyAnswer(answerRecord) }
                        )
                    }
                }
            }
        }
    }

    private func copyAnswer(_ answerRecord: AgentTaskRecord) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(AnswerDisplayText.cleaned(answerRecord.finalText ?? ""), forType: .string)
        withAnimation(WispMotion.island) { recentlyCopiedRecordID = answerRecord.id }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.6))
            if recentlyCopiedRecordID == answerRecord.id {
                withAnimation(WispMotion.smooth) { recentlyCopiedRecordID = nil }
            }
        }
    }

    // MARK: - Live data

    private func refreshLiveData() async {
        await loadCalendar(requestingAccess: false)
    }

    /// Reads the next events. Only the Connect button requests access — a
    /// refresh never triggers a permission prompt on its own.
    private func loadCalendar(requestingAccess: Bool) async {
        let authorizationStatus = EKEventStore.authorizationStatus(for: .event)
        if authorizationStatus == .notDetermined && !requestingAccess && !WispDemoMode.isOn {
            calendarState = .needsAccess
            return
        }
        do {
            let calendarSnapshot = try await CalendarDataProvider.shared.snapshot()
            calendarState = .loaded(calendarSnapshot.events)
        } catch {
            calendarState = .accessDenied
        }
    }
}

// MARK: - Supporting types

private enum TodayCalendarState {
    case loading
    case needsAccess
    case accessDenied
    case loaded([CalendarGlanceEvent])
}

// MARK: - Today rows

/// One buddy on Today: its avatar (bobbing while it works), name, a dot when
/// it has news, and what it's up to. Highlights under the pointer.
private struct TodayBuddyRow: View {
    let buddy: WispBuddy
    let isWorking: Bool
    let isUnread: Bool
    let statusText: String
    let onOpen: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 10) {
                BuddyAvatar(colorIndex: buddy.colorIndex, size: 30, isWorking: isWorking)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        Text(buddy.name)
                            .font(WispFont.bodyMedium)
                            .foregroundStyle(WispColor.textPrimary)
                            .lineLimit(1)
                        if isUnread {
                            Circle()
                                .fill(WispColor.intelligence)
                                .frame(width: 6, height: 6)
                                .transition(.scale)
                        }
                    }
                    Text(statusText)
                        .font(WispFont.callout)
                        .foregroundStyle(isWorking ? WispColor.intelligence : WispColor.textSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(WispColor.textTertiary)
                    .opacity(isHovered ? 1 : 0)
                    .offset(x: isHovered ? 0 : -4)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: WispRadius.medium, style: .continuous)
                    .fill(isHovered ? WispColor.surface2 : .clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(WispBentoPressStyle())
        .pointerCursor()
        .onHover { hovering in
            withAnimation(WispMotion.quick) { isHovered = hovering }
        }
        .padding(.horizontal, -8)
    }
}

/// A routine on Today: its icon in a tinted chip that turns into a play button
/// under the pointer, so it's clear a click runs it.
private struct TodayRoutineButton: View {
    let routine: WispRoutine
    let subtitle: String
    let onRun: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: onRun) {
            HStack(spacing: 9) {
                Image(systemName: isHovered ? "play.fill" : routine.symbolName)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(isHovered ? WispColor.textOnAccent : WispColor.accentText)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 30, height: 30)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(isHovered ? WispColor.accent : WispColor.accentSubtle)
                    )
                VStack(alignment: .leading, spacing: 2) {
                    Text(routine.name)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(WispColor.textPrimary)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.system(size: 10.5))
                        .foregroundStyle(WispColor.textSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(9)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(isHovered ? WispColor.surface3 : WispColor.surface2)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(WispBentoPressStyle())
        .pointerCursor()
        .nativeTooltip(routine.instruction)
        .onHover { hovering in
            withAnimation(WispMotion.smooth) { isHovered = hovering }
        }
    }
}

/// A recent answer: the question, the start of the answer, when, and a Copy
/// button that appears under the pointer and checks itself when used.
private struct TodayRecentAnswerRow: View {
    let answerRecord: AgentTaskRecord
    let isJustCopied: Bool
    let onCopy: () -> Void

    @State private var isHovered = false

    var body: some View {
        let answerText = AnswerDisplayText.cleaned(answerRecord.finalText ?? "")
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(answerRecord.title)
                    .font(WispFont.bodyMedium)
                    .foregroundStyle(WispColor.textPrimary)
                    .lineLimit(1)
                Text(BuddyAnswerFormatting.attributedAnswer(answerText.replacingOccurrences(of: "\n", with: " ")))
                    .font(WispFont.callout)
                    .foregroundStyle(WispColor.textSecondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            if isHovered || isJustCopied {
                Button(action: onCopy) {
                    Image(systemName: isJustCopied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(isJustCopied ? WispColor.success : WispColor.textSecondary)
                        .contentTransition(.symbolEffect(.replace))
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(WispColor.surface2))
                        .contentShape(Circle())
                }
                .buttonStyle(WispBentoPressStyle())
                .pointerCursor()
                .nativeTooltip("Copy answer")
                .transition(.scale.combined(with: .opacity))
            } else {
                Text((answerRecord.finishedAt ?? answerRecord.startedAt).formatted(.relative(presentation: .named)))
                    .font(.system(size: 10.5))
                    .foregroundStyle(WispColor.textTertiary)
                    .lineLimit(1)
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: WispRadius.medium, style: .continuous)
                .fill(isHovered ? WispColor.surface2.opacity(0.6) : .clear)
        )
        .padding(.horizontal, -8)
        .onHover { hovering in
            withAnimation(WispMotion.quick) { isHovered = hovering }
        }
    }
}

/// A small dot that breathes, for "something is happening".
private struct WispPulsingDot: View {
    let color: Color
    @State private var isExpanded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 7, height: 7)
            .background(
                Circle()
                    .fill(color.opacity(0.35))
                    .scaleEffect(isExpanded ? 2.2 : 1)
                    .opacity(isExpanded ? 0 : 1)
            )
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeOut(duration: 1.3).repeatForever(autoreverses: false)) {
                    isExpanded = true
                }
            }
    }
}
