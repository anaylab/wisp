//
//  WispNavigation.swift
//  leanring-buddy
//
//  Where things live in the Wisp window, and how the rest of the app asks for
//  one of them.
//
//  Wisp is notch-first: the notch is where you use it, and this one window is
//  where you manage it. It replaced three surfaces that had grown to overlap —
//  the dashboard, the pop-out conversation window and the settings pages inside
//  the notch — so every setting now has exactly one home.
//
//  The window is a chat with past chats beside it. Everything else sits behind three rows of the
//  sidebar (`WispSection`): Jobs (jobs, routines, workflows), Library (Today, mail, meetings, Study,
//  History) and Settings, plus Buddies while they are shown and Brain, inside Library, while
//  Advanced features is on. A section with several pages (`WispPage`) shows them as a segmented
//  control over the page; Settings, Brain and Buddies swap their own list into the sidebar instead.
//  ⌘K finds any of it by name (`CommandBarView`). Anything that wants the window open at a page (the
//  notch's gear, the menu bar menu) calls `WispWindowNavigator.open(_:)`.
//
//  `.home` is an empty new chat, where Needs you is shown; `.chat` is the chat a follow-up would
//  continue, or the past one picked in the sidebar (`WispWindowRouter.openChatID`). While Buddies are
//  hidden (`WispBuddiesPreference`) a request for their page lands on `.home` and Library gains Past
//  buddy chats.
//

import AppKit
import Combine
import SwiftUI

extension Notification.Name {
    /// Collapses the notch's quick panel and any other transient surface, e.g.
    /// when push-to-talk starts or the Wisp window opens.
    static let wispDismissPanel = Notification.Name("wispDismissPanel")
    /// Closes the chat workspace in the notch, if it's open.
    static let wispCloseNotchWorkspace = Notification.Name("wispCloseNotchWorkspace")
}

/// The Wisp window's sidebar destinations, in sidebar order.
enum WispSection: String, CaseIterable, Identifiable {
    case chat
    case buddies
    case jobs
    case library
    /// Opened from Library; its own section because its seven pages fill the sidebar.
    case brain
    case settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .chat: return "Chat"
        case .buddies: return "Buddies"
        case .jobs: return "Jobs"
        case .library: return "Library"
        case .brain: return "Brain"
        case .settings: return "Settings"
        }
    }

    var symbolName: String {
        switch self {
        case .chat: return "bubble.left"
        case .buddies: return "person.2"
        case .jobs: return "bolt"
        case .library: return "books.vertical"
        case .brain: return "brain"
        case .settings: return "gearshape"
        }
    }

    /// Every page the section can hold, in order. The first is the default.
    private var allPages: [WispPage] {
        switch self {
        case .chat: return [.home, .chat]
        case .buddies: return [.buddies]
        case .jobs: return [.automations, .routines, .workflows]
        case .library: return [.today, .mail, .meetings, .study, .timeline, .pastBuddyChats]
        // What Wisp knows, how it got there, and how to steer it.
        case .brain: return [.brainPages, .brainGraph, .brainReview, .brainInbox, .brainHealth, .brainLog, .brainSettings]
        case .settings: return [.general, .shortcuts, .dictation, .agent, .model, .marketplace, .tools, .sources, .canvas]
        }
    }

    static func visibleSections(advancedEnabled: Bool, buddiesHidden: Bool = WispBuddiesPreference.isHiddenNow) -> [WispSection] {
        allCases.filter { section in
            switch section {
            case .buddies: return !buddiesHidden
            case .brain: return advancedEnabled
            default: return true
            }
        }
    }

    func pages(buddiesHidden: Bool = WispBuddiesPreference.isHiddenNow) -> [WispPage] {
        allPages.filter { $0 != .pastBuddyChats || buddiesHidden }
    }

    /// The section a page belongs to, whether or not it shows right now.
    static func section(of page: WispPage) -> WispSection {
        allCases.first { $0.allPages.contains(page) } ?? .chat
    }

    /// Whether the section lists its own pages in the sidebar, with a Back button.
    var takesOverSidebar: Bool { [.buddies, .brain, .settings].contains(self) }
}

/// One page of the Wisp window.
enum WispPage: String, CaseIterable, Identifiable {
    /// A new, empty chat.
    case home
    /// The open chat, or the past one picked in the sidebar.
    case chat
    /// The day at a glance: checklist, calendar, next runs, recent answers.
    case today
    /// The email inbox (Mail.app), not the Brain's file inbox.
    case mail
    /// The meeting note taker.
    case meetings
    case buddies
    case automations
    /// The canvas of chained triggers, buddies and outputs (translated from OpenBot's workflows).
    case workflows
    /// The old Jobs page (Canvas feed link, daily checklist, study blocks).
    case canvas
    /// Pomodoro-style focus timer that holds distractions back.
    case study
    /// Chats with buddies, read-only. Reachable only while Buddies are hidden.
    case pastBuddyChats
    case routines
    case brainPages
    case brainGraph
    /// What Wisp filed on its own, waiting for a quick check.
    case brainReview
    case brainInbox
    case brainHealth
    case brainLog
    case brainSettings
    case timeline
    case marketplace
    case tools
    case sources
    case general
    case shortcuts
    case dictation
    case agent
    case model

    var id: String { rawValue }

    /// The section this page lives under in the sidebar.
    var section: WispSection { WispSection.section(of: self) }

    /// Only the Brain pages have no home while Advanced is off; buddies are
    /// first-class.
    var isHiddenWhenAdvancedIsOff: Bool {
        switch self {
        case .brainPages, .brainGraph, .brainReview, .brainInbox, .brainHealth, .brainLog, .brainSettings:
            return true
        default:
            return false
        }
    }

    var symbolName: String {
        switch self {
        case .home: return "square.and.pencil"
        case .chat: return "bubble.left"
        case .today: return "sun.max"
        case .mail: return "envelope"
        case .meetings: return "waveform"
        case .buddies: return "person.2"
        case .automations: return "bolt"
        case .canvas: return "graduationcap"
        case .workflows: return "point.3.connected.trianglepath.dotted"
        case .study: return "hourglass"
        case .pastBuddyChats: return "archivebox"
        case .routines: return "bolt.circle"
        case .brainPages: return "doc.text"
        case .brainGraph: return "point.3.connected.trianglepath.dotted"
        case .brainReview: return "checkmark.seal"
        case .brainInbox: return "tray"
        case .brainHealth: return "stethoscope"
        case .brainLog: return "list.bullet.rectangle"
        case .brainSettings: return "slider.horizontal.3"
        case .timeline: return "clock.arrow.circlepath"
        case .marketplace: return "square.grid.2x2"
        case .tools: return "wrench.and.screwdriver"
        case .sources: return "antenna.radiowaves.left.and.right"
        case .general: return "gearshape"
        case .shortcuts: return "command"
        case .dictation: return "textformat"
        case .agent: return "sparkles"
        case .model: return "cpu"
        }
    }

    /// The page's name in the segmented control and the sidebar.
    var title: String {
        switch self {
        case .home: return "New chat"
        case .chat: return "Chat"
        case .today: return "Today"
        case .mail: return "Inbox"
        case .meetings: return "Meetings"
        case .buddies: return "Buddies"
        case .automations: return "Jobs"
        case .workflows: return "Workflows"
        case .canvas: return "Canvas"
        case .study: return "Study"
        case .pastBuddyChats: return "Past buddy chats"
        case .routines: return "Routines"
        case .brainPages: return "Pages"
        case .brainGraph: return "Graph"
        case .brainReview: return "Review"
        case .brainInbox: return "Inbox"
        case .brainHealth: return "Health"
        case .brainLog: return "Log"
        case .brainSettings: return "Settings"
        case .timeline: return "History"
        case .marketplace: return "Marketplace"
        case .tools: return "Servers & Tools"
        case .sources: return "Sources"
        case .general: return "General"
        case .shortcuts: return "Shortcuts"
        case .dictation: return "Dictation"
        case .agent: return "Agent"
        case .model: return "Model"
        }
    }
}

/// The window's current page, shared so anything can move it.
@MainActor
final class WispWindowRouter: ObservableObject {
    static let shared = WispWindowRouter()

    @Published private(set) var selectedPage: WispPage = WispBuddiesPreference.isHiddenNow ? .home : .buddies

    /// The past chat the Chat page shows, or nil for the open one.
    @Published private(set) var openChatID: UUID?
    /// Whether the ⌘K bar is up.
    @Published var isCommandBarPresented = false

    /// A buddy another page asked the Buddies page to show (Today's Buddies
    /// tile). The Buddies page takes it and clears it.
    @Published var buddyIDToOpen: UUID?
    /// The buddy whose chat the Buddies page is showing, so the sidebar can
    /// mark it. The Buddies page keeps this current.
    @Published var activeBuddyID: UUID?
    /// A buddy the sidebar's context menu asked to clear or delete, awaiting the
    /// sidebar's confirmation dialog.
    @Published var buddyIDPendingClear: UUID?
    @Published var buddyIDPendingDeletion: UUID?
    /// Today's "+" asked the Buddies page to open the new-buddy form.
    @Published var isNewBuddyFormRequested = false
    /// A group chat the sidebar asked the Buddies page to show; the page takes it and clears it.
    @Published var groupIDToOpen: UUID?
    /// The group chat the Buddies page is showing (nil while a buddy or the creation flow is), so the sidebar can mark it.
    @Published var activeGroupID: UUID?
    /// The sidebar's "New group" asked the Buddies page to open the group editor.
    @Published var isNewGroupRequested = false
    /// A group the sidebar's context menu asked to delete, awaiting its confirmation.
    @Published var groupIDPendingDeletion: UUID?

    /// An automation the Today page, the notch or a buddy's page asked the
    /// Automations page to open. The page takes it and clears it.
    @Published var automationIDToOpen: UUID?
    /// "New automation" was chosen (menu bar, Buddies "+"). The page takes it
    /// and clears it.
    @Published var isNewAutomationRequested = false
    /// A parsed draft (quick add, "save as automation") for the page to show
    /// pre-filled. The page takes it and clears it.
    @Published var pendingAutomationDraft: AutomationDraft?
    /// Asks the window to show the first-run setup over a new chat.
    @Published var isFirstRunSetupRequested = false
    /// Asks the window to show the review that comes before hiding Buddies.
    @Published var isBuddyReviewPresented = false

    func presentAutomationDraft(_ draft: AutomationDraft) {
        pendingAutomationDraft = draft
        select(.automations)
    }

    func presentNewAutomation() {
        isNewAutomationRequested = true
        select(.automations)
    }

    /// The page last open in each section, so returning to Settings lands on
    /// Dictation again rather than resetting to the section's first page.
    private var lastPageBySection: [WispSection: WispPage] = [:]

    /// Whether Advanced features are on, read live so the window reacts the
    /// moment the switch moves (views also observe the preference itself).
    private var advancedEnabled: Bool { WispAdvancedFeaturesPreference.isEnabledNow }

    var selectedSection: WispSection { selectedPage.section }

    /// Where a request for `requested` actually lands: Brain pages
    /// fall back to Settings while Advanced is off. Everything else is returned as asked.
    func resolvedPage(
        _ requested: WispPage, advancedEnabled: Bool, buddiesHidden: Bool = WispBuddiesPreference.isHiddenNow
    ) -> WispPage {
        if buddiesHidden && requested == .buddies { return .home }
        if !buddiesHidden && requested == .pastBuddyChats { return .buddies }
        if !advancedEnabled && requested.isHiddenWhenAdvancedIsOff {
            return .general
        }
        return requested
    }

    func select(_ page: WispPage) {
        let landingPage = resolvedPage(page, advancedEnabled: advancedEnabled)
        let section = landingPage.section
        if section.takesOverSidebar, !selectedSection.takesOverSidebar {
            placeBeforeSidebarList = (selectedPage, openChatID)
        }
        openChatID = nil
        selectedPage = landingPage
        lastPageBySection[section] = landingPage
    }

    func select(_ section: WispSection) {
        select(lastPageBySection[section] ?? section.pages()[0])
    }

    /// Shows a past chat from the sidebar or ⌘K.
    func openChat(_ chatID: UUID) {
        select(WispPage.chat)
        openChatID = chatID
    }

    /// Where the Back button of Settings, Brain and Buddies returns to.
    private var placeBeforeSidebarList: (page: WispPage, chatID: UUID?) = (.home, nil)

    func leaveSidebarList() {
        let place = placeBeforeSidebarList
        select(place.page)
        openChatID = place.chatID
    }

    /// Called when the Advanced or Buddies switch moves, so a page that just became hidden
    /// is not left on screen.
    func reconcileWithVisibleSections() {
        guard resolvedPage(selectedPage, advancedEnabled: advancedEnabled) != selectedPage else { return }
        select(selectedPage)
    }
}

/// Opens the Wisp window at a page, from anywhere in the app.
@MainActor
enum WispWindowNavigator {
    static func open(_ page: WispPage) {
        // The notch's quick panel and chat workspace get out of the way: the
        // window is now where the user is working.
        NotificationCenter.default.post(name: .wispDismissPanel, object: nil)
        NotificationCenter.default.post(name: .wispCloseNotchWorkspace, object: nil)
        WispWindowRouter.shared.select(page)
        WispWindowController.shared?.showWindow()
    }
    /// Closes the window, then runs `action` once the user's previous app is back in front, for a
    /// routine that works on what is on their screen.
    static func runOnUsersWork(_ action: @escaping @MainActor () -> Void) {
        WispWindowController.shared?.closeWindow()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { action() }
    }
}
