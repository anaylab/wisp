//
//  CommandBarView.swift
//  leanring-buddy
//
//  ⌘K: one bar over the window that finds anything in Wisp by name (pages, settings, jobs,
//  routines, past chats) or asks what was typed. Up and down move, Return opens, Esc or a click
//  outside closes. What is listed and what Return does is `CommandBarPolicy`'s decision.
//

import SwiftUI

struct CommandBarView: View {
    @ObservedObject var companionManager: CompanionManager
    @ObservedObject var taskRegistry: AgentTaskRegistry
    @ObservedObject var router: WispWindowRouter

    @State private var query = ""
    @State private var highlightedIndex = 0
    /// Read once when the bar opens, so the list doesn't shift under the pointer.
    @State private var items: [CommandBarItem] = []
    @FocusState private var isFieldFocused: Bool

    private var results: [CommandBarItem] { CommandBarPolicy.results(for: query, in: items) }

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.opacity(0.28)
                .contentShape(Rectangle())
                .onTapGesture(perform: close)
                .accessibilityHidden(true)
            bar
                .frame(maxWidth: 580)
                .padding(.horizontal, 40)
                .padding(.top, 96)
        }
        .onAppear {
            items = CommandBarCatalog.items(taskRegistry: taskRegistry)
        }
        // Not in onAppear: the field isn't in the window yet, so the cursor stayed where it was.
        .task {
            try? await Task.sleep(for: .milliseconds(30))
            isFieldFocused = true
        }
        // Escape closes the bar wherever the cursor is. (A key-press handler on the field closed it
        // in the middle of a view update.)
        .background {
            Button("", action: close)
                .keyboardShortcut(.cancelAction)
                .opacity(0)
                .accessibilityHidden(true)
        }
        .onChange(of: query) { _, _ in highlightedIndex = 0 }
    }

    private var bar: some View {
        let results = results
        return VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(WispColor.textTertiary)
                TextField("Ask Wisp, or find anything", text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 16))
                    .focused($isFieldFocused)
                    .onSubmit { open(at: highlightedIndex) }
                    .onKeyPress(.downArrow) { moveHighlight(by: 1) }
                    .onKeyPress(.upArrow) { moveHighlight(by: -1) }
            }
            .padding(.horizontal, 18)
            .frame(height: 54)
            MainPageHairline()
            VStack(spacing: 1) {
                ForEach(Array(results.enumerated()), id: \.element.id) { index, item in
                    row(item, isHighlighted: index == highlightedIndex)
                        .onHover { if $0 { highlightedIndex = index } }
                        .onTapGesture { open(at: index) }
                }
            }
            .padding(8)
        }
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(WispColor.background))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(WispColor.cardSeparator, lineWidth: 1))
        .shadow(color: .black.opacity(0.3), radius: 30, y: 12)
        .accessibilityAddTraits(.isModal)
    }

    private func row(_ item: CommandBarItem, isHighlighted: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: item.symbolName)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(WispColor.textSecondary)
                .frame(width: 20)
            Text(item.title)
                .font(.system(size: 13.5))
                .foregroundStyle(WispColor.textPrimary)
                .lineLimit(1)
            Spacer(minLength: 12)
            Text(item.detail)
                .font(WispFont.callout)
                .foregroundStyle(WispColor.textTertiary)
                .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .frame(height: 36)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(isHighlighted ? WispColor.surface3 : .clear))
        .contentShape(Rectangle())
        .pointerCursor()
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isHighlighted ? [.isButton, .isSelected] : .isButton)
    }

    private func moveHighlight(by step: Int) -> KeyPress.Result {
        guard !results.isEmpty else { return .handled }
        highlightedIndex = (highlightedIndex + step + results.count) % results.count
        return .handled
    }

    private func close() { router.isCommandBarPresented = false }

    private func open(at index: Int) {
        guard results.indices.contains(index) else { return }
        let item = results[index]
        close()
        if item.kind == .ask {
            companionManager.startNewConversation()
            router.select(WispPage.chat)
            companionManager.askTypedQuestion(item.title)
        } else {
            CommandBarCatalog.open(item, companionManager: companionManager, router: router)
        }
    }
}

/// Everything the bar can find, and what opening each one does. Ids are "kind:value".
@MainActor
enum CommandBarCatalog {
    static func items(taskRegistry: AgentTaskRegistry) -> [CommandBarItem] {
        let advancedEnabled = WispAdvancedFeaturesPreference.isEnabledNow
        var items = [
            CommandBarItem(id: "action:new-chat", kind: .action, title: "New chat", detail: "⌘N", symbolName: "square.and.pencil", isSuggested: true),
            CommandBarItem(id: "action:new-job", kind: .action, title: "New job", symbolName: "plus", keywords: ["automation", "schedule", "create"], isSuggested: true),
            CommandBarItem(id: "action:focus", kind: .action, title: "Start a focus session", symbolName: "hourglass", keywords: ["study", "pomodoro", "timer"], isSuggested: true),
            CommandBarItem(
                id: "action:speak", kind: .action,
                title: VoiceOutputPreference.shared.isReplySpeechEnabled ? "Stop speaking replies" : "Speak replies",
                symbolName: VoiceOutputPreference.shared.isReplySpeechEnabled ? "speaker.slash" : "speaker.wave.2",
                keywords: ["voice", "silent", "mute", "sound"]
            ),
        ]
        for section in WispSection.visibleSections(advancedEnabled: advancedEnabled) where section != .chat {
            for page in section.pages() {
                items.append(CommandBarItem(
                    id: "page:\(page.rawValue)", kind: .page, title: page.title,
                    detail: section.title == page.title ? "" : section.title, symbolName: page.symbolName,
                    keywords: [section.title] + keywords(for: page), isSuggested: [.today, .automations].contains(page)
                ))
            }
        }
        for automation in AutomationStore.shared.automations {
            items.append(CommandBarItem(id: "job:\(automation.id.uuidString)", kind: .job, title: automation.name, detail: "Job", symbolName: "bolt"))
        }
        for routine in RoutineStore.shared.routines {
            items.append(CommandBarItem(id: "routine:\(routine.id.uuidString)", kind: .routine, title: routine.name, detail: "Run routine", symbolName: routine.symbolName))
        }
        let sessions = NotchConversationSessionGrouper.sessions(from: taskRegistry.records, boundaries: ConversationBoundaryStore.shared.boundaries)
        for (index, session) in sessions.enumerated() {
            items.append(CommandBarItem(
                id: "chat:\(session.id.uuidString)", kind: .chat, title: session.listTitle,
                detail: dayText(for: session.lastActivityAt), symbolName: "bubble.left",
                searchText: session.exchanges.map { $0.title + "\n" + $0.displayedAnswer }.joined(separator: "\n"), isSuggested: index < 3
            ))
        }
        return items
    }

    static func open(_ item: CommandBarItem, companionManager: CompanionManager, router: WispWindowRouter) {
        let parts = item.id.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return }
        switch (item.kind, UUID(uuidString: parts[1])) {
        case (.page, _):
            if let page = WispPage(rawValue: parts[1]) { router.select(page) }
        case (.job, let jobID?):
            router.automationIDToOpen = jobID
            router.select(.automations)
        case (.routine, let routineID?):
            WispWindowNavigator.runOnUsersWork { companionManager.runRoutine(withID: routineID) }
        case (.chat, let chatID?):
            router.openChat(chatID)
        case (.action, _):
            switch parts[1] {
            case "new-chat": router.select(.home)
            case "new-job": router.presentNewAutomation()
            case "focus": router.select(.study)
            case "speak": VoiceOutputPreference.shared.isReplySpeechEnabled.toggle()
            default: break
            }
        default:
            break
        }
    }

    private static func dayText(for date: Date) -> String {
        switch ChatListPeriod.period(of: date, now: Date()) {
        case .today: return ChatListPeriod.today.rawValue
        case .yesterday: return ChatListPeriod.yesterday.rawValue
        case .previousWeek: return date.formatted(.dateTime.weekday(.wide))
        case .earlier: return date.formatted(.dateTime.month(.abbreviated).day())
        }
    }

    private static func keywords(for page: WispPage) -> [String] {
        switch page {
        case .general: return ["appearance", "theme", "light", "dark mode", "permissions", "buddies", "advanced", "notch", "marker colour color"]
        case .shortcuts: return ["keyboard", "hotkey", "keys"]
        case .dictation: return ["speech", "language", "dictionary", "microphone"]
        case .agent: return ["tools", "permissions", "working folder", "chrome tabs", "learned shortcuts"]
        case .model: return ["claude", "ollama", "chatgpt", "gemini", "api key", "provider", "usage", "cost"]
        case .marketplace: return ["connect", "apps", "integrations", "mcp", "composio"]
        case .tools: return ["mcp", "servers"]
        case .sources: return ["weather", "live data", "cards"]
        case .canvas: return ["school", "assignments", "checklist", "calendar feed"]
        case .mail: return ["email", "mail"]
        case .meetings: return ["notes", "calls", "recording", "transcript"]
        case .study: return ["focus", "pomodoro", "timer"]
        case .timeline: return ["past answers", "activity"]
        case .today: return ["home", "calendar", "checklist"]
        case .automations: return ["automations", "schedule"]
        default: return []
        }
    }
}
