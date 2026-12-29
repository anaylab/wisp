//
//  WispWindowView.swift
//  leanring-buddy
//
//  The Wisp window's shell: a sidebar down the left (`WispSidebar`: new chat, search, a few places,
//  past chats, Settings) and the open page beside it, under a slim strip that names the page's
//  section when it has several and shows what Wisp is doing only while it is doing something.
//
//  The window is full-size-content with a transparent title bar, so the sidebar
//  runs to the top with the traffic lights over its first row, and the top strip
//  doubles as the drag handle. Each page is an existing view (`ChatPage`,
//  `RoutinesTab`, …), so moving a page between sections never touches its code.
//  ⌘K lays `CommandBarView` over all of it.
//

import SwiftUI

struct WispWindowView: View {
    @ObservedObject var companionManager: CompanionManager
    @ObservedObject var taskRegistry: AgentTaskRegistry
    @ObservedObject var metricsRecorder: PerfMetricsRecorder
    @ObservedObject var router: WispWindowRouter
    @ObservedObject private var advancedFeatures = WispAdvancedFeaturesPreference.shared
    @ObservedObject private var buddiesPreference = WispBuddiesPreference.shared
    @ObservedObject private var boundaryStore = ConversationBoundaryStore.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var pageTransition: AnyTransition {
        .asymmetric(
            insertion: .opacity.combined(with: .offset(y: 8)),
            removal: .opacity
        )
    }

    var body: some View {
        // The themed backdrop supplies the window's base colour and the glass
        // container lets cards and pills refract it, so the shell itself paints
        // no opaque background of its own.
        WispThemedWindowSurface {
            HStack(spacing: 0) {
                WispSidebar(companionManager: companionManager, taskRegistry: taskRegistry, router: router)

                // The page sits in its own inset rounded panel on the window's surface, as in OpenBot.
                VStack(spacing: 0) {
                    contentTopBar
                    BuddyToJobBanner()
                    // Each page gets its own identity so switching pages crossfades
                    // with a small lift instead of swapping in place.
                    ZStack {
                        BrainLockGate(page: router.selectedPage) {
                            pageContent(router.selectedPage)
                        }
                            .id(pageIdentity)
                            .transition(pageTransition)
                    }
                    .animation(reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.9), value: pageIdentity)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .background(panelColor, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(WispColor.cardSeparator.opacity(0.5), lineWidth: 0.5))
                .padding(.trailing, 8)
                .padding(.bottom, 8)
            }
        }
        .overlay {
            if router.isCommandBarPresented {
                CommandBarView(companionManager: companionManager, taskRegistry: taskRegistry, router: router)
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : WispMotion.quick, value: router.isCommandBarPresented)
        .tint(WispColor.accentText)
        .ignoresSafeArea(.container, edges: .top)
        // Turning Advanced off while on a Brain page moves the window
        // to Settings instead of leaving a hidden page on screen.
        .onChange(of: advancedFeatures.isEnabled) { _, _ in
            router.reconcileWithVisibleSections()
        }
        // Buddies may have been hidden (a new install) after the router picked its first page.
        .onAppear { router.reconcileWithVisibleSections() }
        .onChange(of: buddiesPreference.isHidden) { _, isHidden in
            // Hiding them shows what they became.
            if isHidden { router.select(.automations) } else { router.reconcileWithVisibleSections() }
        }
        .sheet(isPresented: $router.isBuddyReviewPresented) {
            BuddyToJobReviewView { router.isBuddyReviewPresented = false }
        }
    }

    // MARK: - Content top bar

    /// Height of the strip along the top of the window, which the sidebar's own
    /// traffic-light row matches so the lights sit level with it.
    static let topBarHeight: CGFloat = 46

    /// A new chat and the open one are the same page, so asking doesn't crossfade it.
    private var pageIdentity: WispPage { router.selectedPage == .home ? .chat : router.selectedPage }

    /// Pages made of cards paint `windowBackground` behind them, so the strip above does too; without
    /// this the strip shows as a lighter band.
    private var panelColor: Color {
        if router.selectedPage == .workflows { return WispColor.background }
        // Only themes with their own neutrals give these pages a second colour; in the others the
        // default is a warm cream that clashes with the white of every other page.
        let hasOwnPanel = WispThemeStore.currentThemeNow.neutrals != nil
        return hasOwnPanel && [.home, .chat, .buddies, .study].contains(router.selectedPage) ? WispColor.background : WispColor.windowBackground
    }

    /// The section's pages, or the chat's title, then Wisp's state. Also the window's drag handle.
    private var contentTopBar: some View {
        HStack(spacing: 12) {
            if sectionTabs.count > 1 {
                ViewThatFits(in: .horizontal) {
                    WispSegmented(options: sectionTabs, title: tabTitle, selection: selectedTab)
                    Picker("Page", selection: selectedTab) {
                        ForEach(sectionTabs) { Text(tabTitle($0)).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
            } else if let chatTitle {
                Text(chatTitle)
                    .font(WispFont.bodyMedium)
                    .foregroundStyle(WispColor.textSecondary)
                    .lineLimit(1)
                    .allowsHitTesting(false)
            }
            Spacer(minLength: 8)
            WispWindowStatus(companionManager: companionManager, router: router)
        }
        .padding(.horizontal, 16)
        .frame(height: Self.topBarHeight)
        .background(WindowDragArea())
    }

    private var chatTitle: String? {
        guard router.selectedPage == .chat else { return nil }
        return router.chatDisplay(records: taskRegistry.records, boundaries: boundaryStore.boundaries).session?.listTitle
    }

    /// Jobs and Library show their pages here. Brain opens from Library but brings its own list to
    /// the sidebar, like Settings.
    private var sectionTabs: [WispPage] {
        switch router.selectedSection {
        case .jobs: return WispSection.jobs.pages()
        case .library:
            var pages = WispSection.library.pages()
            if advancedFeatures.isEnabled { pages.insert(.brainPages, at: pages.firstIndex(of: .timeline) ?? pages.count) }
            return pages
        default: return []
        }
    }

    /// Brain's first page is called "Pages", which says nothing among Library's tabs.
    private func tabTitle(_ page: WispPage) -> String {
        page == .brainPages ? WispSection.brain.title : page.title
    }

    private var selectedTab: Binding<WispPage> {
        Binding(get: { router.selectedPage }, set: { $0 == .brainPages ? router.select(WispSection.brain) : router.select($0) })
    }

    // MARK: - Pages

    @ViewBuilder
    private func pageContent(_ page: WispPage) -> some View {
        switch page {
        case .home, .chat:
            ChatPage(companionManager: companionManager, taskRegistry: taskRegistry, router: router)
        case .today:
            HomeTab(
                taskRegistry: taskRegistry,
                companionManager: companionManager,
                onSelectPage: { router.select($0) }
            )
        case .mail:
            MailInboxPage()
        case .meetings:
            MeetingsPage()
        case .buddies:
            BuddiesPage(taskRegistry: taskRegistry)
        case .automations:
            AutomationsHubView()
        case .canvas:
            // The old Jobs page, kept whole: Canvas feed link, daily checklist
            // and study blocks. The Canvas and checklist jobs show their part of it too.
            JobsTab()
        case .workflows:
            WorkflowsPage()
        case .study:
            StudyPage()
        case .pastBuddyChats:
            PastBuddyChatsPage()
        case .routines:
            RoutinesTab(companionManager: companionManager)
        case .timeline:
            HistoryTab(
                taskRegistry: taskRegistry,
                companionManager: companionManager,
                onSelectPage: { router.select($0) }
            )
        case .brainPages:
            BrainPagesPage()
        case .brainGraph:
            BrainGraphPage()
        case .brainReview:
            BrainReviewPage()
        case .brainInbox:
            BrainInboxPage()
        case .brainHealth:
            BrainHealthPage()
        case .brainLog:
            BrainLogPage()
        case .brainSettings:
            BrainSettingsPage()
        case .marketplace:
            MarketplaceTab()
        case .tools:
            ToolsTab()
        case .sources:
            SourcesTab()
        case .general:
            GeneralSettingsPage(companionManager: companionManager)
        case .shortcuts:
            ShortcutsTab()
        case .dictation:
            DictationTab()
        case .agent:
            AgentTab(companionManager: companionManager)
        case .model:
            PerformanceTab(metricsRecorder: metricsRecorder, companionManager: companionManager)
        }
    }
}

/// What Wisp is doing, shown only while it is doing something or is paused, and a cloud whenever
/// answers come from off this Mac. Which model it is lives in Settings.
private struct WispWindowStatus: View {
    @ObservedObject var companionManager: CompanionManager
    @ObservedObject var router: WispWindowRouter
    @ObservedObject private var stackReadout = ActiveStackReadout.shared

    var body: some View {
        let islandState = companionManager.islandState
        HStack(spacing: 10) {
            if companionManager.isListeningPaused || islandState.isActive {
                HStack(spacing: 7) {
                    WispMark(state: islandState.markState, size: 16, ink: WispColor.textPrimary).frame(width: 18, height: 18)
                    Text(companionManager.isListeningPaused ? "Listening paused" : islandState.label)
                        .font(.system(size: 12))
                        .foregroundStyle(WispColor.textSecondary)
                        .lineLimit(1)
                }
                .transition(.opacity)
            }
            if !stackReadout.isChatModelLocal {
                Button { router.select(.model) } label: {
                    Image(systemName: "cloud")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(WispColor.textSecondary)
                        .frame(width: 26, height: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .pointerCursor()
                .accessibilityLabel("Answers come from \(stackReadout.chatModelName), off this Mac")
                .nativeTooltip("Answers come from \(stackReadout.chatModelName), off this Mac")
            }
        }
        .animation(WispMotion.smooth, value: islandState.isActive)
    }
}

/// A transparent strip that moves the window when dragged. The title bar is
/// transparent and the top bar sits in it, so this is what makes the bar behave
/// like one.
struct WindowDragArea: NSViewRepresentable {
    private final class DragView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }
    }

    func makeNSView(context: Context) -> NSView { DragView() }
    func updateNSView(_ nsView: NSView, context: Context) {}
}
