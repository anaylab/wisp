//
//  NotchHUDView.swift
//  leanring-buddy
//
//  The SwiftUI content of the notch HUD. It fills a fixed-size window (the
//  controller never resizes it) and morphs a top-anchored surface between two
//  states with a single spring:
//
//   • Collapsed — a black rounded pill that merges with the physical notch (or
//     floats just under the menu bar on a non-notch Mac), showing the wisp
//     glyph and a small live state dot.
//   • Expanded — one box to ask in. An answer sits above it with three buttons;
//     otherwise one line says what is most pressing (`NotchLineList`). A focus
//     timer shows while one runs. Everything else is in the Wisp window.
//
//  The expanded content is laid out at its full size regardless of the surface
//  frame and merely clipped/faded while collapsed, so nothing reflows during the
//  animation — that, plus the window staying put, is what keeps the morph smooth.
//  Expand/collapse itself is decided by the controller from the global mouse
//  position; this view only reflects `viewModel.isExpanded`.
//

import Combine
import SwiftUI

struct NotchHUDView: View {
    @ObservedObject var viewModel: NotchViewModel
    @ObservedObject var companionManager: CompanionManager
    @ObservedObject private var voiceOutputPreference = VoiceOutputPreference.shared
    @ObservedObject private var islandStylePreference = NotchIslandStylePreference.shared
    @ObservedObject private var replyPanelPreference = ReplyPanelPreference.shared
    /// Observed so background work starting or finishing re-renders the
    /// island's ambient state — `islandState` reads the registry, but a computed
    /// property can't tell SwiftUI that on its own.
    @ObservedObject private var taskRegistry = AgentTaskRegistry.shared
    @ObservedObject private var upcomingEventMonitor = UpcomingEventMonitor.shared
    @ObservedObject private var finishedWorkInbox = FinishedWorkInbox.shared
    @ObservedObject private var quietModeMonitor = QuietModeMonitor.shared
    @ObservedObject private var screenWatcherStore = ScreenWatcherStore.shared
    /// The buddy whose automation or run is in flight shows its character in the
    /// left flank, so these are observed to redraw when one starts or finishes.
    @ObservedObject private var automationEngine = AutomationEngine.shared
    @ObservedObject private var buddyStore = BuddyStore.shared
    @ObservedObject private var buddiesPreference = WispBuddiesPreference.shared
    @ObservedObject private var themeStore = WispThemeStore.shared

    /// Mirrors whether a Study session runs. The tick-driven views observe the controller themselves.
    @State private var isStudySessionActive = StudySessionController.shared.isSessionActive

    /// The buddy shown in the left flank: the one working now, kept for a moment
    /// after it finishes so its bounce can be seen before the flank goes back to
    /// the mark.
    @State private var flankBuddyID: UUID?
    /// Change to make the flank buddy bounce (a run finished, Playful on).
    @State private var flankBuddyBounceTrigger = 0

    /// The measured natural height of the quick panel's middle sections, so it
    /// wraps short content and scrolls only once it would overflow the window.
    @State private var quickPanelSectionsHeight: CGFloat = 0

    /// Whether the line under the box is unfolded into everything going on.
    @State private var showsAllLines = false
    @State private var isWordmarkHovered = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // The glass container lets the pill and panel render as one Liquid Glass
        // element and morph fluidly between the collapsed and expanded frames.
        GlassEffectContainer {
            ZStack(alignment: .top) {
                Color.clear
                // The glass surface stays flush with the screen's top edge so it
                // WRAPS the physical notch and reads as part of it. At idle nothing
                // shows — the notch is untouched. When Wisp is active a small
                // status surface hugs the notch, its content flanking the cutout on
                // the left and right (never behind the camera); larger interactions
                // let it expand downward. Visibility fades in/out with a spring.
                hudSurface
                    // Liquid emergence: the island squeezes out of the notch
                    // like a droplet — starting narrow and short, anchored to
                    // the bezel — rather than just fading in. Reduce Motion
                    // keeps the plain fade.
                    .scaleEffect(
                        x: islandIsVisible || reduceMotion ? 1 : 0.72,
                        y: islandIsVisible || reduceMotion ? 1 : 0.35,
                        anchor: .top
                    )
                    .opacity(islandIsVisible ? 1 : 0)

                if showsLiveCaption {
                    NotchLiveCaptionCard(
                        transcript: companionManager.liveTranscript
                            .trimmingCharacters(in: .whitespacesAndNewlines),
                        isThinking: companionManager.voiceState == .processing
                    )
                    .frame(width: compactMessageWidth)
                    .wispNotchIslandSurface(
                        in: RoundedRectangle(cornerRadius: 20, style: .continuous),
                        style: islandStylePreference.surfaceStyle
                    )
                    .padding(.top, viewModel.collapsedSize.height + 6)
                    .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
                }
            }
            .frame(
                width: viewModel.expandedSize.width,
                height: viewModel.expandedSize.height,
                alignment: .top
            )
            .animation(
                reduceMotion ? WispMotion.smooth : WispMotion.islandMorph(expanding: viewModel.isExpanded),
                value: viewModel.isExpanded
            )
            .animation(.spring(response: 0.36, dampingFraction: 0.84), value: islandIsVisible)
            .animation(.spring(response: 0.3, dampingFraction: 0.85), value: showsLiveCaption)
        }
        .onReceive(StudySessionController.shared.$session.map { $0 != nil }.removeDuplicates()) { isActive in
            isStudySessionActive = isActive
        }
        .onChange(of: viewModel.isExpanded) { _, isExpanded in
            if !isExpanded { showsAllLines = false }
        }
        // A finished result counts as seen once its line was on show and the panel closed again.
        .onChange(of: viewModel.isFullPanel) { wasFullPanel, isFullPanel in
            if wasFullPanel, !isFullPanel, viewModel.isFinishedWorkOnShow { finishedWorkInbox.markAllSeen() }
        }
        // The dynamic island is always dark, regardless of the system's light or
        // dark appearance, so the Liquid Glass renders its dark variant and the
        // near-white text stays legible instead of flipping to a washed-out
        // light frost.
        .environment(\.colorScheme, .dark)
    }

    // MARK: - Morphing surface

    private var hudSurface: some View {
        ZStack(alignment: .top) {
            // Both states are always present; only opacity and the surface frame
            // animate. The expanded content is given a fixed width but a NATURAL
            // height, so the glass surface wraps however much content there is —
            // small when idle (just the header and footer) and taller
            // when an answer is showing. The window itself never resizes; the
            // unused area below simply stays transparent.
            droppedContent
                .frame(width: droppedWidth, alignment: .top)
                // The controller keeps the panel open while the pointer is over what it really covers.
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { viewModel.droppedHeight = $0 }
                .opacity(viewModel.isExpanded ? 1 : 0)

            collapsedContent
                .frame(width: collapsedPillWidth, height: viewModel.collapsedSize.height)
                .opacity(viewModel.isExpanded ? 0 : 1)
        }
        // Expanded: fix the width but let the height wrap the content (nil). The
        // content is capped/scrolled internally so it never exceeds the window.
        // Collapsed: pin to the collapsed pill size, clipping the faded-out
        // dropped content. The dropped width depends on whether this is the compact
        // message or the full panel; the collapsed width wraps the notch.
        .frame(
            width: viewModel.isExpanded ? droppedWidth : collapsedPillWidth,
            height: viewModel.isExpanded ? nil : viewModel.collapsedSize.height,
            alignment: .top
        )
        .animation(WispMotion.island, value: collapsedPillWidth)
        .animation(WispMotion.island, value: droppedWidth)
        // Solid black by default, like Apple's Dynamic Island, so on a notched
        // Mac the surface is indistinguishable from the camera cutout; Liquid
        // Glass is the opt-in alternative (`NotchIslandStylePreference`). The
        // shape has FLUSH (square) top corners so the surface sits under the
        // bezel and reads as the physical notch itself extending downward; only
        // the bottom corners are rounded, like the real notch and the Dynamic
        // Island.
        .wispNotchIslandSurface(in: notchSurfaceShape, style: islandStylePreference.surfaceStyle)
        // Glass only: a subtle stroke defines the translucent panel's edge
        // against a busy background. Black needs none, just like the notch.
        .overlay(
            notchSurfaceShape
                .strokeBorder(
                    DS.Colors.borderSubtle.opacity(isGlassIslandExpanded ? 1 : 0),
                    lineWidth: 1
                )
        )
        .clipShape(notchSurfaceShape)
        // A soft colour wash rising from the bottom edge names the state of a
        // pending decision or a success / error moment; nothing for ordinary
        // activity, which the rim and mark already carry.
        .overlay(
            WispStateWash(color: companionManager.islandState.washColor)
                .clipShape(notchSurfaceShape)
                .opacity(viewModel.isExpanded ? 1 : 0)
        )
        // The rim carries state: lavender light travelling around it while Wisp
        // works, and the whole rim lighting up for a pending decision or a
        // success / error flash. On glass it also catches a specular highlight
        // (lit from below, since the top edge is under the bezel).
        .wispLiquidRim(
            in: notchSurfaceShape,
            light: companionManager.islandState.rimLight,
            highlightEdge: .bottom,
            showsSpecularHighlight: islandStylePreference.surfaceStyle == .liquidGlass
        )
    }

    /// On a notched Mac the wrap shows no words, so while the user is talking (and
    /// until the reply card drops) the heard sentence hangs below the notch,
    /// wrapped, instead of staying invisible.
    private var showsLiveCaption: Bool {
        viewModel.hasNotch && !viewModel.isExpanded && isShowingLiveTranscript
    }

    private var isGlassIslandExpanded: Bool {
        viewModel.isExpanded && islandStylePreference.surfaceStyle == .liquidGlass
    }

    /// What drops down from the notch when expanded: the panel, or the drop invitation while a
    /// file is held over it.
    @ViewBuilder
    private var droppedContent: some View {
        if isShowingFileDrop {
            fileDropContent
        } else {
            expandedContent
        }
    }

    private var isShowingFileDrop: Bool {
        viewModel.isFileDragNearby || viewModel.fileDropFeedback != nil
    }

    /// What the island shows while a file is dragged to it, and briefly after a
    /// drop: the invitation, then the result.
    private var fileDropContent: some View {
        HStack(spacing: 10) {
            Image(systemName: viewModel.fileDropFeedback == nil ? "tray.and.arrow.down" : "checkmark.circle")
                .font(.system(size: 15, weight: .medium))
                .foregroundColor(WispColor.Island.textSecondary)
            Text(viewModel.fileDropFeedback ?? "Drop to add to your brain")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundColor(WispColor.Island.textPrimary)
        }
        .frame(maxWidth: .infinity, minHeight: Self.compactMessageMinimumHeight - 24, alignment: .center)
        .padding(.horizontal, 12)
        .padding(.bottom, 12)
        .padding(.top, notchContentTopInset + 8)
    }

    private var droppedWidth: CGFloat {
        isShowingFileDrop ? compactMessageWidth : viewModel.expandedSize.width
    }

    /// The width of the small cards (what Wisp is hearing, a file drop): a touch wider than the
    /// notch-wrap, so they read as the wrap growing down.
    private var compactMessageWidth: CGFloat {
        min(viewModel.expandedSize.width, max(collapsedPillWidth, 340))
    }

    private static let compactMessageMinimumHeight: CGFloat = 76

    /// The bottom corner radius of the notch surface. Kept close to the physical
    /// notch's own curvature while collapsed so the idle pill and the grown live
    /// activity both read as the notch; a little rounder when expanded so the
    /// hanging panel feels like a panel.
    private var notchBottomCornerRadius: CGFloat {
        return viewModel.isExpanded ? 24 : 18
    }

    /// The notch-matched surface shape: square at the top (flush with the screen's
    /// top bezel, exactly like the physical notch) and rounded only at the bottom.
    /// Shared by the collapsed pill and the expanded panel so the morph between
    /// them stays one continuous surface hanging from the notch.
    private var notchSurfaceShape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(
            topLeadingRadius: 0,
            bottomLeadingRadius: notchBottomCornerRadius,
            bottomTrailingRadius: notchBottomCornerRadius,
            topTrailingRadius: 0,
            style: .continuous
        )
    }

    /// How far below the screen's top edge the island's surface begins. On a
    /// notched Mac this equals the notch height, so all content clears the camera
    /// housing and the surface hangs from the notch's bottom edge. On a non-notch
    /// Mac there is no cutout to clear, so it stays 0 (the floating-pill fallback).
    private var notchContentTopInset: CGFloat {
        viewModel.hasNotch ? viewModel.collapsedSize.height : 0
    }

    /// Whether the island should be showing at all. On a notched Mac it stays
    /// hidden at idle so the notch is just the notch, and drops in when Wisp is
    /// active (listening / thinking / responding), when an answer is lingering, or
    /// when the panel is expanded on hover. On a non-notch Mac there is no cutout
    /// to serve as the resting affordance, so the floating pill stays visible.
    private var islandIsVisible: Bool {
        !viewModel.hasNotch
            || viewModel.isExpanded
            || companionManager.voiceState != .idle
            || companionManager.islandFlash != nil
            || hasAnswer
            || hasAmbientActivity
    }

    // MARK: - Live activities (executing + ambient)

    /// A browser task is carrying out the request right now.
    private var isExecutingBrowserTask: Bool {
        companionManager.islandState == .executing
    }

    /// Background tasks still running, newest first.
    private var runningBackgroundTasks: [AgentTaskRecord] {
        taskRegistry.records.filter { $0.kind == .background && !$0.status.isTerminal }
    }

    /// Something worth a glance while Wisp is otherwise idle: background work in
    /// flight, or a meeting about to start. Keeps the island showing on a notched
    /// Mac, where it would otherwise disappear into the notch at rest.
    private var hasAmbientActivity: Bool {
        !runningBackgroundTasks.isEmpty
            || upcomingEventMonitor.imminentEvent != nil
            || !finishedWorkInbox.unseenTaskIDs.isEmpty
            || !screenWatcherStore.activeWatchers.isEmpty
            || flankBuddyID != nil
            || isStudySessionActive
    }

    /// Whether a flank is showing a label (step count, task count, countdown)
    /// rather than a lone glyph — the wrap widens a little to fit it.
    private var isShowingFlankLabel: Bool {
        if isExecutingBrowserTask { return true }
        guard companionManager.voiceState == .idle else { return false }
        return hasAmbientActivity
    }

    /// A small ring + number for a flank, e.g. the spinning ring beside "4".
    private func flankActivityLabel(_ text: String) -> some View {
        HStack(spacing: 5) {
            NotchActivityRing(diameter: 11)
            Text(text)
                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                .foregroundColor(WispColor.Island.textPrimary)
                .lineLimit(1)
        }
    }

    /// The calendar glyph + "12m" countdown for the right flank.
    private func flankEventCountdown(_ event: CalendarGlanceEvent) -> some View {
        HStack(spacing: 4) {
            Image(systemName: "calendar")
                .font(.system(size: 10, weight: .semibold))
            Text(UpcomingEventMonitor.compactCountdownText(until: event.startDate))
                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                .lineLimit(1)
        }
        .foregroundColor(WispColor.Island.textSecondary)
    }

    /// The left flank: the living mark, except while idle with background work
    /// running, when it shows that work (spinner + how many tasks). Work on the
    /// left, time on the right.
    @ViewBuilder
    private var notchLeftFlank: some View {
        Group {
            if companionManager.voiceState == .idle && !isExecutingBrowserTask,
               let flankBuddy = buddyStore.shownBuddy(withID: flankBuddyID) {
                // The buddy doing the work, instead of an anonymous spinner.
                BuddyAvatar(
                    colorIndex: flankBuddy.colorIndex,
                    size: 20,
                    isWorking: workingBuddyID == flankBuddy.id,
                    bounceTrigger: flankBuddyBounceTrigger,
                    accessibilityDescription: workingBuddyID == flankBuddy.id ? "\(flankBuddy.name) is working" : "\(flankBuddy.name) is done"
                )
                .nativeTooltip(workingBuddyID == flankBuddy.id ? "\(flankBuddy.name) is working" : "\(flankBuddy.name) is done")
            } else if companionManager.voiceState == .idle && !isExecutingBrowserTask && isStudySessionActive {
                NotchStudyLeadingGlyph()
            } else if companionManager.voiceState == .idle && !isExecutingBrowserTask && !runningBackgroundTasks.isEmpty {
                flankActivityLabel("\(runningBackgroundTasks.count)")
                    .nativeTooltip(runningBackgroundTasks.count == 1
                        ? "1 task running in the background"
                        : "\(runningBackgroundTasks.count) tasks running in the background")
            } else {
                WispMark(state: companionManager.islandState.markState, size: 15)
            }
        }
        .onAppear { flankBuddyID = flankBuddyID ?? workingBuddyID }
        .onChange(of: workingBuddyID) { _, newWorkingBuddyID in
            if let newWorkingBuddyID {
                flankBuddyID = newWorkingBuddyID
            } else if themeStore.allowsPlayfulMotion {
                // Linger so the finish bounce is seen, then give the flank back.
                let finishedFlankBuddyID = flankBuddyID
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(2.5))
                    if flankBuddyID == finishedFlankBuddyID && workingBuddyID == nil { flankBuddyID = nil }
                }
            } else {
                flankBuddyID = nil
            }
        }
        .onChange(of: automationEngine.finishedBounceTrigger) { _, _ in
            // A buddy with a composed personality (Chill, Deadpan) doesn't bounce.
            let celebrationLevel = flankBuddyID.flatMap { buddyStore.buddy(withID: $0)?.personality?.reaction.celebrationLevel } ?? 1
            if themeStore.allowsPlayfulMotion, celebrationLevel > 0 {
                flankBuddyBounceTrigger += 1
            }
        }
    }

    /// The buddy with a run in flight right now: an automation of theirs is
    /// running, or their own job or a message to them is.
    private var workingBuddyID: UUID? {
        buddyStore.shownBuddies.first { buddy in
            automationEngine.activeBuddyIDs.contains(buddy.id) || buddyStore.isRunning(buddy, in: taskRegistry)
        }?.id
    }

    /// An eye in the right flank while a screen watch runs, with a count when
    /// there is more than one.
    private func flankScreenWatchIndicator(watcherCount: Int) -> some View {
        HStack(spacing: 3) {
            Image(systemName: "eye")
                .font(.system(size: 10, weight: .semibold))
                .foregroundColor(WispColor.Brand.lavender)
            if watcherCount > 1 {
                Text("\(watcherCount)")
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .foregroundColor(WispColor.Island.textSecondary)
            }
        }
        .nativeTooltip(watcherCount == 1
            ? "Watching your screen — hover to see for what"
            : "\(watcherCount) screen watches running — hover to see them")
    }

    /// "2 new" in the right flank: background results waiting to be seen.
    private func flankUnseenResultsBadge(count: Int) -> some View {
        Text("\(count) new")
            .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
            .foregroundColor(WispColor.Island.textPrimary)
            .padding(.horizontal, 6)
            .frame(height: 16)
            .background(Capsule(style: .continuous).fill(WispColor.Brand.lavender.opacity(0.35)))
            .lineLimit(1)
            .nativeTooltip(count == 1
                ? "A background task finished — hover to see it"
                : "\(count) background tasks finished — hover to see them")
    }

    /// A moon in the panel header while quiet mode holds announcements back.
    private func quietModeIndicator(_ quietReason: QuietModeReason) -> some View {
        Image(systemName: "moon.fill")
            .font(.system(size: 11, weight: .medium))
            .foregroundColor(WispColor.Brand.lavender)
            .frame(width: 22, height: 22)
            .nativeTooltip("\(quietReason.summary), so Wisp is keeping quiet. Finished tasks wait here instead of notifying you.")
    }

    // MARK: - Collapsed live activity

    /// The collapsed (mini) live activity. On a notched Mac it WRAPS the notch —
    /// content sits to the left and right of the cutout, never behind the camera.
    /// On a non-notch Mac there is no cutout, so it falls back to the old centred
    /// pill that grows with its text.
    @ViewBuilder
    private var collapsedContent: some View {
        if viewModel.hasNotch {
            notchWrapContent
        } else {
            floatingPillContent
        }
    }

    /// The notch-wrapping status surface: the living mark hugs the notch's left
    /// edge and the state indicator hugs its right edge, with the exact width of
    /// the physical notch reserved between them so nothing is ever occluded by the
    /// camera. Kept intentionally minimal — the mark's motion plus the indicator
    /// (waveform while listening, pulsing dots while thinking, a dot at rest) carry
    /// the state; details live in the downward expansion.
    private var notchWrapContent: some View {
        HStack(spacing: 0) {
            notchLeftFlank
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.trailing, 12)

            // Reserve the physical notch's width so content only ever flanks it.
            Color.clear.frame(width: viewModel.collapsedSize.width)

            collapsedIndicator
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 12)
        }
        .frame(height: viewModel.collapsedSize.height)
    }

    /// The non-notch fallback: a centred pill that shows the mark, a one-line live
    /// activity (what Wisp is hearing / a status word / the reply preview) and the
    /// state indicator, growing with its text.
    private var floatingPillContent: some View {
        HStack(spacing: 7) {
            WispMark(state: companionManager.islandState.markState, size: 13)
            if let collapsedPrimaryText {
                Text(collapsedPrimaryText)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundColor(WispColor.Island.textSecondary)
                    .lineLimit(1)
                    .truncationMode(collapsedTruncationMode)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .transition(.opacity)
            }
            collapsedIndicator
        }
        .padding(.horizontal, collapsedPrimaryText == nil ? 0 : 11)
    }

    /// The right-hand indicator in the collapsed pill, matched to the state so the
    /// pill reads as alive at a glance: a live micro-waveform while listening or
    /// responding, pulsing dots while thinking, and a single status dot at rest.
    @ViewBuilder
    private var collapsedIndicator: some View {
        if isExecutingBrowserTask {
            // Steps taken so far; the ring spins because the total isn't known.
            flankActivityLabel("\(max(companionManager.browserTaskStepCount, 1))")
                .nativeTooltip(companionManager.browserActivityText)
        } else {
            switch companionManager.voiceState {
            case .listening, .responding:
                collapsedMicroWaveform
            case .processing:
                collapsedThinkingDots
            case .idle:
                // A running study session owns the flank; otherwise the most
                // time-sensitive first: a meeting about to start, then results
                // waiting to be seen, then a screen watch.
                if isStudySessionActive {
                    NotchStudyFlank()
                } else if let imminentEvent = upcomingEventMonitor.imminentEvent {
                    flankEventCountdown(imminentEvent)
                        .nativeTooltip(imminentEvent.title)
                } else if !finishedWorkInbox.unseenTaskIDs.isEmpty {
                    flankUnseenResultsBadge(count: finishedWorkInbox.unseenTaskIDs.count)
                } else if !screenWatcherStore.activeWatchers.isEmpty {
                    flankScreenWatchIndicator(watcherCount: screenWatcherStore.activeWatchers.count)
                } else {
                    stateDot
                }
            }
        }
    }

    /// Three dots that pulse in sequence while Wisp is thinking, tinted with the
    /// island's active accent — a compact "working on it" signal beside the heard
    /// prompt, distinct from the listening waveform.
    private var collapsedThinkingDots: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: false)) { timeline in
            let elapsedSeconds = timeline.date.timeIntervalSinceReferenceDate
            HStack(spacing: 2.5) {
                ForEach(0..<3, id: \.self) { dotIndex in
                    Circle()
                        .fill(companionManager.islandState.accent)
                        .frame(width: 3.5, height: 3.5)
                        .opacity(0.3 + 0.7 * ((sin(elapsedSeconds * 4 + Double(dotIndex) * 0.9) + 1) / 2))
                }
            }
        }
        .frame(height: 12)
    }

    /// Three tiny bars that ripple while active, tinted with the cursor colour.
    private var collapsedMicroWaveform: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: false)) { timeline in
            let elapsedSeconds = timeline.date.timeIntervalSinceReferenceDate
            HStack(spacing: 2) {
                ForEach(0..<3, id: \.self) { barIndex in
                    Capsule()
                        .fill(CursorAppearanceStore.shared.color)
                        .frame(
                            width: 2,
                            height: 4 + 6 * CGFloat((sin(elapsedSeconds * 7 + Double(barIndex) * 1.4) + 1) / 2)
                        )
                }
            }
        }
        .frame(height: 12)
    }

    /// The first line of the latest reply, or nil when there is none. Drives the
    /// compact preview in the collapsed pill.
    private var collapsedReplySnippet: String? {
        let reply = companionManager.currentReplyText
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !reply.isEmpty else { return nil }
        let firstLine = reply.split(separator: "\n", maxSplits: 1).first.map(String.init) ?? reply
        return firstLine
    }

    /// The one line of text the collapsed live-activity pill shows, chosen by
    /// state: the words Wisp is hearing while listening or thinking (falling back
    /// to a status label before any words land), the reply preview while
    /// responding or lingering afterwards, and nothing at rest.
    private var collapsedPrimaryText: String? {
        switch companionManager.voiceState {
        case .listening:
            let heardSoFar = companionManager.liveTranscript
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return heardSoFar.isEmpty ? "Listening…" : heardSoFar
        case .processing:
            // A running browser task says what it is doing, which is more useful
            // mid-task than echoing the request back.
            let browserActivity = companionManager.browserActivityText
            if !browserActivity.isEmpty { return browserActivity }
            let heardSoFar = companionManager.liveTranscript
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return heardSoFar.isEmpty ? "Thinking…" : heardSoFar
        case .responding:
            return collapsedReplySnippet ?? "Responding…"
        case .idle:
            return collapsedReplySnippet ?? ambientSummaryText
        }
    }

    /// The non-notch pill's line while idle with nothing to preview: the meeting
    /// about to start, else how much background work is running.
    private var ambientSummaryText: String? {
        if let imminentEvent = upcomingEventMonitor.imminentEvent {
            let countdownText = UpcomingEventMonitor.compactCountdownText(until: imminentEvent.startDate)
            return "\(imminentEvent.title) · \(countdownText)"
        }
        let runningCount = runningBackgroundTasks.count
        if runningCount > 0 {
            return runningCount == 1 ? "1 task running" : "\(runningCount) tasks running"
        }
        let unseenCount = finishedWorkInbox.unseenTaskIDs.count
        if unseenCount > 0 {
            return unseenCount == 1 ? "1 new result" : "\(unseenCount) new results"
        }
        if let firstScreenWatcher = screenWatcherStore.activeWatchers.first {
            return "Watching until \(firstScreenWatcher.condition.summaryText)"
        }
        return nil
    }

    /// Whether the pill is currently showing the live transcript of speech. When
    /// it is, the tail is truncated so the most recent words stay visible as the
    /// user keeps talking; otherwise the start is kept (normal reply preview).
    private var isShowingLiveTranscript: Bool {
        switch companionManager.voiceState {
        case .listening:
            return !companionManager.liveTranscript
                .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .processing:
            return companionManager.browserActivityText.isEmpty
                && !companionManager.liveTranscript
                    .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .responding, .idle:
            return false
        }
    }

    private var collapsedTruncationMode: Text.TruncationMode {
        isShowingLiveTranscript ? .head : .tail
    }

    /// How far the notch-wrapping surface extends past each side of the physical
    /// notch, giving the mark and the indicator room to sit in the menu bar beside
    /// the cutout. A little wider when a flank carries a label ("4", "12m")
    /// rather than a lone glyph, so the text isn't crowded against the notch.
    private var notchWrapSideExtension: CGFloat {
        isStudySessionActive ? 74 : (isShowingFlankLabel ? 58 : 44)
    }

    /// The collapsed surface's width. On a notched Mac it is the notch width plus a
    /// fixed extension on each side (so the surface wraps the notch and content
    /// flanks it) — a constant while active, so it doesn't reflow as the transcript
    /// streams. On a non-notch Mac it grows with the pill's text.
    private var collapsedPillWidth: CGFloat {
        if viewModel.hasNotch {
            return min(
                viewModel.expandedSize.width,
                viewModel.collapsedSize.width + notchWrapSideExtension * 2
            )
        }
        let bareWidth = viewModel.collapsedSize.width
        guard collapsedPrimaryText != nil else { return bareWidth }
        let liveActivityWidth: CGFloat = 320
        return min(viewModel.expandedSize.width, max(bareWidth, liveActivityWidth))
    }

    /// A small dot that reflects the current voice state, so the collapsed pill
    /// is a live status indicator rather than dead chrome.
    private var stateDot: some View {
        Circle()
            .fill(stateDotColor)
            .frame(width: 6, height: 6)
    }

    private var stateDotColor: Color {
        let state = companionManager.islandState
        return state.isActive ? state.accent : WispColor.Island.textTertiary
    }

    // MARK: - The panel

    private var expandedContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            // The header lives in the notch band itself, flanking the cutout.
            notchFlankingHeader

            VStack(alignment: .leading, spacing: 12) {
                // Scrolls once it would outgrow the window, so the box always stays in reach.
                if hasPanelContentAboveBox {
                    ScrollView {
                        contentAboveBox
                            .background(
                                GeometryReader { proxy in
                                    Color.clear.preference(key: QuickPanelSectionsHeightKey.self, value: proxy.size.height)
                                }
                            )
                    }
                    .scrollIndicators(.never)
                    .frame(height: min(max(quickPanelSectionsHeight, 1), contentAboveBoxMaxHeight))
                    .onPreferenceChange(QuickPanelSectionsHeightKey.self) { measuredHeight in
                        quickPanelSectionsHeight = measuredHeight
                    }
                    .animation(.spring(response: 0.3, dampingFraction: 0.85), value: quickPanelSectionsHeight)
                }

                // A walkthrough has its own Next and Stop, and a new question would end it.
                if !isWalkthroughShowing {
                    // Outside the scrolling part, so a long answer never pushes them out of view.
                    if showsReplyActions { AnswerActionRow(companionManager: companionManager, askBox: viewModel.askBox) }
                    VStack(alignment: .leading, spacing: 0) {
                        NotchAskBox(model: viewModel.askBox, placeholder: askPlaceholder) {
                            companionManager.askFromBox($0, isFollowUp: hasAnswer)
                        }
                        NotchLineList(
                            companionManager: companionManager, viewModel: viewModel, hasAnswer: hasAnswer,
                            maximumHeight: isStudySessionActive ? 140 : 260, showsAll: $showsAllLines
                        )
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 6)
            .padding(.bottom, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    /// The tallest the answer and focus timer may grow together: the window less the header, the
    /// answer's buttons, the box at its tallest, and the padding.
    private var contentAboveBoxMaxHeight: CGFloat {
        let headerHeight = viewModel.hasNotch ? notchContentTopInset : 36
        return viewModel.expandedSize.height - headerHeight - (showsReplyActions ? 159 : 122)
    }

    private var hasPanelContentAboveBox: Bool { isStudySessionActive || hasAnswer }

    private var contentAboveBox: some View {
        VStack(alignment: .leading, spacing: 10) {
            if isStudySessionActive { NotchStudyPanelSection() }
            if hasAnswer { AnswerContent(companionManager: companionManager) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var isWalkthroughShowing: Bool {
        hasAnswer && companionManager.guidedWalkthrough.isActive
    }

    private var askPlaceholder: String {
        if companionManager.voiceState == .listening { return "Listening…" }
        return hasAnswer ? "Ask a follow-up" : "Ask anything"
    }

    /// Whether the notch has the current turn's reply or glance card to show. Never while answers
    /// open in the corner card (the default): then the notch only asks.
    private var hasAnswer: Bool {
        !replyPanelPreference.isEnabled
            && (companionManager.hasReplyText || companionManager.resolvedGlanceCard != nil)
    }

    private var showsReplyActions: Bool { hasAnswer && companionManager.hasReplyText }

    /// The panel header, laid out in the notch band so it flanks the cutout: the name on the left
    /// (it opens the window), one control on the right, with the notch's own width reserved
    /// between them.
    private var notchFlankingHeader: some View {
        HStack(spacing: 0) {
            Button { WispWindowNavigator.open(.home) } label: {
                HStack(spacing: 7) {
                    WispMark(state: companionManager.islandState.markState, size: 16)
                    // Beside a notch there is no room for "Working…"; the mark and the rim say it.
                    Text("Wisp")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(isWordmarkHovered ? WispColor.Island.textPrimary : WispColor.Island.textPrimary.opacity(0.85))
                        .lineLimit(1)
                    if isWordmarkHovered {
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundColor(WispColor.Island.textSecondary)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .pointerCursor()
            .onHover { isWordmarkHovered = $0 }
            .nativeTooltip("Open the Wisp window")
            .accessibilityLabel("Open Wisp")
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 14)

            // Reserve the physical notch's width so the header only ever flanks it
            // (zero on a non-notch Mac, where the two clusters simply split the row).
            Color.clear.frame(width: viewModel.hasNotch ? viewModel.collapsedSize.width : 0)

            HStack(spacing: 3) {
                if let activeQuietReason = quietModeMonitor.activeQuietReason {
                    quietModeIndicator(activeQuietReason)
                }
                if hasAnswer {
                    dismissAnswerButton
                } else {
                    voiceOutputToggle
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.trailing, 12)
        }
        .frame(height: viewModel.hasNotch ? notchContentTopInset : 36)
    }

    private var dismissAnswerButton: some View {
        Button {
            companionManager.dismissCurrentAnswer()
            // Nothing left to show, so the notch goes back to being the notch.
            NotificationCenter.default.post(name: .wispDismissPanel, object: nil)
        } label: {
            Image(systemName: "xmark")
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(WispColor.Island.textSecondary)
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointerCursor()
        .nativeTooltip("Dismiss this message")
        .accessibilityLabel("Dismiss message")
    }

    /// Voice / silent mode toggle in the header. When voice is off (silent
    /// mode), replies are never spoken, only shown.
    private var voiceOutputToggle: some View {
        let isVoiceOn = voiceOutputPreference.isReplySpeechEnabled
        return Button {
            voiceOutputPreference.isReplySpeechEnabled.toggle()
        } label: {
            Image(systemName: isVoiceOn ? "speaker.wave.2.fill" : "speaker.slash.fill")
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(isVoiceOn ? WispColor.Island.textPrimary : WispColor.Island.textTertiary)
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointerCursor()
        .nativeTooltip(isVoiceOn
            ? "Voice mode — replies are spoken. Click for silent mode."
            : "Silent mode — replies are only shown. Click to enable voice.")
        .accessibilityLabel(isVoiceOn ? "Replies are spoken" : "Replies are silent")
    }

}

/// Carries the quick panel's middle sections' natural height up to
/// `NotchHUDView`, so it can size itself to them.
private struct QuickPanelSectionsHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}
