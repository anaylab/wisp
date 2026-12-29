//
//  NotchLineList.swift
//  leanring-buddy
//
//  The line under the notch's box: what is most pressing right now, with its one button.
//  `NotchLinePolicy` picks it; anything else waits behind "N more". Draws nothing when nothing is
//  going on, so an idle panel is only the box.
//

import SwiftUI

struct NotchLineList: View {
    @ObservedObject var companionManager: CompanionManager
    /// Told whether the finished-work line is one of those on show.
    let viewModel: NotchViewModel
    let hasAnswer: Bool
    /// Unfolded, a longer list scrolls.
    let maximumHeight: CGFloat
    @Binding var showsAll: Bool

    @State private var listHeight: CGFloat = 0

    @ObservedObject private var taskRegistry = AgentTaskRegistry.shared
    @ObservedObject private var heldActionStore = HeldActionStore.shared
    @ObservedObject private var upcomingEventMonitor = UpcomingEventMonitor.shared
    @ObservedObject private var finishedWorkInbox = FinishedWorkInbox.shared
    @ObservedObject private var screenWatcherStore = ScreenWatcherStore.shared
    @ObservedObject private var jobsEngine = JobsEngine.shared

    /// A line and the button that acts on it.
    private struct Item {
        let line: NotchLine
        let symbolName: String
        var isWorking = false
        var buttonTitle: String?
        var isProminent = false
        var perform: () -> Void = {}
    }

    var body: some View {
        // Redrawn now and then so "just started" becomes "2 min" while the panel stays open.
        TimelineView(.periodic(from: .now, by: 30)) { _ in
            let items = items
            let layout = NotchLinePolicy.layout(of: items.map(\.line), hasAnswer: hasAnswer, showsAll: showsAll)
            let isUnfolded = showsAll && layout.lines.count > 1
            VStack(alignment: .leading, spacing: 0) {
                if isUnfolded {
                    ScrollView {
                        list(layout.lines, items: items)
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { listHeight = $0 }
                    }
                    .scrollIndicators(.never)
                    .frame(height: min(max(listHeight, 1), maximumHeight))
                } else {
                    list(layout.lines, items: items)
                }
                if layout.hiddenCount > 0 || isUnfolded {
                    Button(isUnfolded ? "Show less" : "\(layout.hiddenCount) more") {
                        withAnimation(WispMotion.island) { showsAll.toggle() }
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(WispColor.Island.textSecondary)
                    .padding(.leading, 26)
                    .padding(.top, 10)
                    .pointerCursor()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            // Its own gap to the box, so an idle panel has no blank strip at the bottom.
            .padding(.top, layout.lines.isEmpty ? 0 : 12)
            .onChange(of: layout.lines.contains { $0.kind == .finishedWork }, initial: true) { _, isOnShow in
                viewModel.isFinishedWorkOnShow = isOnShow
            }
        }
    }

    private func list(_ lines: [NotchLine], items: [Item]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(lines) { line in
                if let item = items.first(where: { $0.line.id == line.id }) { row(item) }
            }
        }
    }

    private func row(_ item: Item) -> some View {
        HStack(spacing: 10) {
            Group {
                if item.isWorking {
                    NotchActivityRing(diameter: 12)
                } else {
                    Image(systemName: item.symbolName)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(WispColor.Island.textSecondary)
                }
            }
            .frame(width: 16)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.line.title)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundColor(WispColor.Island.textPrimary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                if let detail = item.line.detail, !detail.isEmpty {
                    Text(detail)
                        .font(.system(size: 11))
                        .foregroundColor(WispColor.Island.textSecondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            if let buttonTitle = item.buttonTitle {
                NotchPillButton(title: buttonTitle, isProminent: item.isProminent, action: item.perform)
                    .accessibilityLabel("\(buttonTitle): \(item.line.title)")
            }
        }
    }

    // MARK: - What is going on

    private var items: [Item] {
        var items: [Item] = []

        if companionManager.islandState == .executing {
            let activityText = companionManager.browserActivityText
            items.append(Item(
                line: NotchLine(
                    id: "live-task", kind: .liveTask, title: activityText.isEmpty ? "Working in the browser" : activityText,
                    detail: "Step \(max(companionManager.browserTaskStepCount, 1))"
                ),
                symbolName: "globe", isWorking: true,
                // A task running in the background has its own line, whose Stop ends that task only.
                buttonTitle: companionManager.voiceState == .idle ? nil : "Stop",
                perform: { companionManager.stopCurrentTask() }
            ))
        }

        for heldAction in heldActionStore.actions {
            items.append(Item(
                line: NotchLine(
                    id: "held-\(heldAction.id)", kind: .approval,
                    title: Self.title(of: heldAction), detail: heldAction.state.statusText
                ),
                symbolName: heldAction.toolName == MessagingToolNames.sendIMessage ? "message" : "checklist",
                buttonTitle: "Review", isProminent: true, perform: { WispWindowNavigator.open(.home) }
            ))
        }

        if companionManager.isListeningPaused {
            items.append(Item(
                line: NotchLine(id: "paused", kind: .listeningPaused, title: "Listening is paused"),
                symbolName: "pause.circle", buttonTitle: "Resume",
                perform: { companionManager.setListeningPaused(false) }
            ))
        }

        if let event = upcomingEventMonitor.imminentEvent {
            items.append(Item(
                line: NotchLine(
                    id: "event", kind: .meeting, title: event.title,
                    detail: [UpcomingEventMonitor.countdownPhrase(until: event.startDate), event.location]
                        .compactMap { $0 }.joined(separator: " · ")
                ),
                symbolName: "calendar"
            ))
        }

        for record in taskRegistry.runningRecords where record.kind == .background {
            items.append(Item(
                line: NotchLine(
                    id: "running-\(record.id)", kind: .runningWork, title: NotchLinePolicy.plainTitle(record.title),
                    detail: record.status == .waitingForApproval
                        ? "Waiting for your OK"
                        : [Self.elapsedText(since: record.startedAt), record.steps.last?.summary].compactMap { $0 }.joined(separator: " · ")
                ),
                symbolName: "bolt", isWorking: true, buttonTitle: "Stop",
                perform: { taskRegistry.cancelTask(record.id) }
            ))
        }

        let finishedRecords = finishedWorkInbox.unseenRecords(in: taskRegistry)
        if let newestRecord = finishedRecords.first {
            let isOnlyOne = finishedRecords.count == 1
            let didSucceed = newestRecord.status == .succeeded
            items.append(Item(
                line: NotchLine(
                    id: "finished", kind: .finishedWork,
                    title: isOnlyOne ? NotchLinePolicy.plainTitle(newestRecord.title) : "\(finishedRecords.count) results are ready",
                    detail: isOnlyOne
                        ? (didSucceed ? Self.firstLine(of: newestRecord) : "Didn't finish")
                        : finishedRecords.map { NotchLinePolicy.plainTitle($0.title) }.joined(separator: ", ")
                ),
                symbolName: isOnlyOne && !didSucceed ? "exclamationmark.circle" : "checkmark.circle",
                buttonTitle: "Read",
                perform: {
                    finishedWorkInbox.markAllSeen()
                    WispWindowNavigator.open(.timeline)
                }
            ))
        }

        for watcher in screenWatcherStore.activeWatchers {
            items.append(Item(
                line: NotchLine(
                    id: "watch-\(watcher.id)", kind: .screenWatch,
                    title: "Watching until \(watcher.condition.summaryText)", detail: Self.elapsedText(since: watcher.startDate)
                ),
                symbolName: "eye", buttonTitle: "Stop",
                perform: { screenWatcherStore.stopWatching(watcherID: watcher.id) }
            ))
        }

        if let canvasDiff = jobsEngine.latestDiff {
            items.append(Item(
                line: NotchLine(
                    id: "canvas", kind: .canvasChange,
                    title: canvasDiff.isFirstSync ? "Added \(canvasDiff.added.count) Canvas items to Wisp" : canvasDiff.summaryLine,
                    detail: "Canvas"
                ),
                symbolName: "calendar.badge.clock", buttonTitle: "Open", perform: { WispWindowNavigator.open(.canvas) }
            ))
        }
        return items
    }

    /// "Message to Maya", from the person the job already looked up.
    private static func title(of heldAction: HeldAction) -> String {
        if heldAction.toolName == MessagingToolNames.sendIMessage {
            return ToolCallInspection.stringValue(forAnyOf: ["to"], in: heldAction.toolInput).map { "Message to \($0)" } ?? "Message"
        }
        return ToolCallInspection.stringValue(forAnyOf: ["title"], in: heldAction.toolInput).map { "Reminder: \($0)" } ?? "Reminder"
    }

    private static func elapsedText(since startDate: Date) -> String {
        let minutes = Int(Date().timeIntervalSince(startDate) / 60)
        return minutes < 1 ? "Just started" : "\(minutes) min"
    }

    private static func firstLine(of record: AgentTaskRecord) -> String {
        let answer = String(BuddyAnswerFormatting.attributedAnswer(record.displayedAnswer).characters)
        return answer.split(whereSeparator: \.isNewline).first.map(String.init) ?? "Done"
    }
}

/// An indeterminate ring: how much work is left isn't known, so it spins rather than fills.
/// Still when Reduce Motion is on.
struct NotchActivityRing: View {
    let diameter: CGFloat

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: WispMotion.prefersReducedMotion)) { timeline in
            let rotationDegrees = timeline.date.timeIntervalSinceReferenceDate
                .truncatingRemainder(dividingBy: 1.2) / 1.2 * 360
            ZStack {
                Circle()
                    .stroke(Color.white.opacity(0.15), lineWidth: 2)
                Circle()
                    .trim(from: 0, to: 0.3)
                    .stroke(WispColor.Brand.lavender, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .rotationEffect(.degrees(rotationDegrees))
            }
        }
        .frame(width: diameter, height: diameter)
    }
}

/// The panel's one small button: a flat pill, white when it is the thing to press.
struct NotchPillButton: View {
    var title: String?
    var symbolName: String?
    var isProminent = false
    var isEnabled = true
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let symbolName {
                    Image(systemName: symbolName).font(.system(size: 10, weight: .semibold))
                }
                if let title {
                    Text(title).font(.system(size: 11.5, weight: .medium)).lineLimit(1)
                }
            }
            .fixedSize()
            .foregroundColor(textColor)
            .padding(.horizontal, 11)
            .frame(height: 25)
            .background(Capsule(style: .continuous).fill(fillColor))
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(PressableScaleButtonStyle())
        .disabled(!isEnabled)
        .pointerCursor(isEnabled: isEnabled)
        .onHover { isHovered = $0 }
    }

    private var textColor: Color {
        guard isEnabled else { return WispColor.Island.textTertiary }
        return isProminent ? WispColor.Island.prominentText : WispColor.Island.textPrimary
    }

    private var fillColor: Color {
        if isProminent { return WispColor.Island.prominentFill.opacity(isHovered ? 0.88 : 1) }
        return isHovered && isEnabled ? WispColor.Island.controlFillHovered : WispColor.Island.controlFill
    }
}
