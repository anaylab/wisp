//
//  BuddyViews.swift
//  leanring-buddy
//
//  Drawn for the notch chat, which is gone (the schedule editor is still used): a buddy's
//  thread (its job, then each run with a status chip, time taken and
//  collapsible progress), the new-buddy form, and the schedule editor both use.
//  All drawn on the notch's dark surface.
//

import SwiftUI

// MARK: - Button style

/// The buddy pages' capsule buttons. These views are drawn in two places: the
/// notch, which is always dark (the glass style's white-on-dark colours are
/// right there), and the Wisp window, which follows the system appearance —
/// where that same glass style is white on near-white and almost invisible. So
/// dark keeps the glass look and light uses the window's native bordered
/// buttons, like the "New Buddy" button beside them.
private struct BuddyButtonStyleModifier: ViewModifier {
    let isProminent: Bool

    @Environment(\.colorScheme) private var colorScheme

    @ViewBuilder
    func body(content: Content) -> some View {
        if colorScheme == .dark {
            content.wispGlassButtonStyle(prominence: isProminent ? .prominent : .subtle, cornerRadius: 999)
        } else if isProminent {
            content
                .buttonStyle(.borderedProminent)
                .tint(WispColor.accentText)
                .buttonBorderShape(.capsule)
                .pointerCursor()
        } else {
            content
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .pointerCursor()
        }
    }
}

private extension View {
    func buddyButtonStyle(isProminent: Bool) -> some View {
        modifier(BuddyButtonStyleModifier(isProminent: isProminent))
    }
}

// MARK: - Schedule editor

/// "Repeat: Never / Every day / Every week", then the time (and weekday).
struct BuddyScheduleEditor: View {
    @Binding var schedule: BuddySchedule

    private enum RepeatKind: String, CaseIterable, Identifiable {
        case never = "Never"
        case daily = "Every day"
        case weekly = "Every week"
        var id: String { rawValue }
    }

    var body: some View {
        HStack(spacing: 8) {
            Text("Repeat")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundColor(DS.Colors.textSecondary)
                .fixedSize()
            Picker("Repeat", selection: repeatKindBinding) {
                ForEach(RepeatKind.allCases) { repeatKind in
                    Text(repeatKind.rawValue).tag(repeatKind)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .fixedSize()
            .pointerCursor()

            if case .weekly = schedule {
                Picker("Day", selection: weekdayBinding) {
                    ForEach(1...7, id: \.self) { weekday in
                        Text(Calendar.current.weekdaySymbols[weekday - 1]).tag(weekday)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .fixedSize()
                .pointerCursor()
            }

            if schedule.isRepeating {
                DatePicker("Time", selection: timeBinding, displayedComponents: .hourAndMinute)
                    .labelsHidden()
                    .datePickerStyle(.field)
                    .fixedSize()
            }
        }
    }

    private var repeatKindBinding: Binding<RepeatKind> {
        Binding(
            get: {
                switch schedule {
                case .once: return .never
                case .daily: return .daily
                case .weekly: return .weekly
                }
            },
            set: { newRepeatKind in
                let (hour, minute) = currentTime
                switch newRepeatKind {
                case .never: schedule = .once
                case .daily: schedule = .daily(hour: hour, minute: minute)
                case .weekly: schedule = .weekly(weekday: currentWeekday, hour: hour, minute: minute)
                }
            }
        )
    }

    private var weekdayBinding: Binding<Int> {
        Binding(
            get: { currentWeekday },
            set: { newWeekday in
                let (hour, minute) = currentTime
                schedule = .weekly(weekday: newWeekday, hour: hour, minute: minute)
            }
        )
    }

    private var timeBinding: Binding<Date> {
        Binding(
            get: {
                let (hour, minute) = currentTime
                return Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: Date()) ?? Date()
            },
            set: { newTime in
                let timeComponents = Calendar.current.dateComponents([.hour, .minute], from: newTime)
                let hour = timeComponents.hour ?? 9
                let minute = timeComponents.minute ?? 0
                switch schedule {
                case .once: break
                case .daily: schedule = .daily(hour: hour, minute: minute)
                case .weekly(let weekday, _, _): schedule = .weekly(weekday: weekday, hour: hour, minute: minute)
                }
            }
        )
    }

    /// The schedule's time, or 9:00 when it has none yet.
    private var currentTime: (hour: Int, minute: Int) {
        switch schedule {
        case .once: return (9, 0)
        case .daily(let hour, let minute): return (hour, minute)
        case .weekly(_, let hour, let minute): return (hour, minute)
        }
    }

    /// The schedule's weekday, or Monday when it has none yet.
    private var currentWeekday: Int {
        if case .weekly(let weekday, _, _) = schedule { return weekday }
        return 2
    }
}

// MARK: - Model editor

/// "Model: Same as Wisp / Local / Claude …". A cloud choice says plainly what
/// leaves this Mac, and what doesn't.
struct BuddyModelEditor: View {
    @Binding var modelChoice: BuddyModelChoice?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text("Model")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundColor(DS.Colors.textSecondary)
                    .fixedSize()
                Picker("Model", selection: $modelChoice) {
                    Text("Same as Wisp").tag(BuddyModelChoice?.none)
                    Divider()
                    ForEach(BuddyModelChoice.allChoices) { choice in
                        Text(menuLabel(for: choice)).tag(BuddyModelChoice?.some(choice))
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .fixedSize()
                .pointerCursor()
            }
            if let modelChoice, modelChoice.sendsDataOffThisMachine {
                Text(ProviderKeychainStore.hasAPIKey(for: modelChoice.providerKind)
                     ? "Its job, thread and notes go to \(modelChoice.providerKind.displayName). Your brain and memory stay here."
                     : "Add a \(modelChoice.providerKind.displayName) key in Settings → Model, or this buddy can't run.")
                    .font(.system(size: 10.5))
                    .foregroundColor(ProviderKeychainStore.hasAPIKey(for: modelChoice.providerKind)
                                     ? DS.Colors.textTertiary : DS.Colors.warningText)
                    // A minimum width, or the window's minimum-size pass wraps this
                    // one word per line and the page grows taller than the window.
                    .frame(minWidth: 280, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func menuLabel(for choice: BuddyModelChoice) -> String {
        choice.sendsDataOffThisMachine ? "\(choice.displayName) · cloud" : choice.displayName
    }
}

// MARK: - Hand-off editor (buddy flows)

/// "When its job finishes, hand the answer to": the buddy's hand-off links
/// (`BuddyFlow`). Refuses a loop, and asks before a link takes the answer
/// off this Mac, since nobody is there to ask when a scheduled job finishes.
struct BuddyHandOffEditor: View {
    let buddy: WispBuddy
    @ObservedObject private var buddyStore = BuddyStore.shared
    @State private var refusalText: String?

    var body: some View {
        let links = buddy.handOffs
        let linkableBuddies = buddyStore.orderedBuddies().filter { candidate in
            candidate.id != buddy.id && !candidate.isHiddenInList && !links.contains { $0.targetBuddyID == candidate.id }
        }
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("When its job finishes, hand the answer to")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(DS.Colors.textSecondary)
                Spacer(minLength: 4)
                if links.count < BuddyFlowGraph.maximumLinksPerBuddy, !linkableBuddies.isEmpty {
                    Menu("Add") {
                        ForEach(linkableBuddies) { candidate in
                            Button(candidate.name) { addLink(to: candidate) }
                        }
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .pointerCursor()
                }
            }
            if links.isEmpty {
                Text("No one. Its answer stays in its own chat.")
                    .font(.system(size: 11.5))
                    .foregroundColor(DS.Colors.textTertiary)
            }
            ForEach(links, id: \.targetBuddyID) { link in
                if let target = buddyStore.buddy(withID: link.targetBuddyID) {
                    HStack(spacing: 8) {
                        BuddyAvatar(colorIndex: target.colorIndex, size: 18)
                        Text(target.name).font(.system(size: 12.5)).foregroundColor(DS.Colors.textPrimary)
                        if link.acknowledgesLeavingThisMac {
                            Text("· leaves your Mac").font(.system(size: 11)).foregroundColor(DS.Colors.textTertiary)
                        }
                        if target.isHiddenInList {
                            Text("· hidden, skipped").font(.system(size: 11)).foregroundColor(DS.Colors.textTertiary)
                        }
                        Spacer(minLength: 4)
                        Button {
                            buddyStore.removeHandOffLink(fromBuddyWithID: buddy.id, toBuddyWithID: target.id)
                        } label: {
                            Image(systemName: "xmark").font(.system(size: 10, weight: .semibold))
                        }
                        .buttonStyle(.plain)
                        .foregroundColor(DS.Colors.textTertiary)
                        .pointerCursor()
                        .nativeTooltip("Stop handing its answer to \(target.name)")
                    }
                }
            }
            if let refusalText {
                Text(refusalText).font(.system(size: 11)).foregroundColor(DS.Colors.warningText)
                    .frame(minWidth: 280, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !links.isEmpty {
                Text("Only its job's answers go on (on its schedule or Run now), not your chats with it. A buddy that gets answers from several buddies waits for all of them.")
                    .font(.system(size: 10.5))
                    .foregroundColor(DS.Colors.textTertiary)
                    .frame(minWidth: 280, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func addLink(to target: WispBuddy) {
        refusalText = nil
        switch buddyStore.addHandOffLink(fromBuddyWithID: buddy.id, toBuddyWithID: target.id) {
        case .added, .alreadyLinked, .unknownBuddy:
            return
        case .wouldMakeLoop:
            refusalText = "That would make a loop: \(target.name)'s answers already come back to \(buddy.name)."
        case .tooManyLinks:
            refusalText = "A buddy can hand its answer to \(BuddyFlowGraph.maximumLinksPerBuddy) buddies at most."
        case .needsConfirmation(let providerNames):
            let alert = NSAlert()
            alert.messageText = "Hand \(buddy.name)'s answers to \(target.name)?"
            alert.informativeText = "\(target.name) runs on \(providerNames), so every time \(buddy.name)'s job finishes, its answer leaves your Mac. Nobody is asked each time."
            alert.addButton(withTitle: "Hand Them Over")
            alert.addButton(withTitle: "Cancel")
            if alert.runModal() == .alertFirstButtonReturn {
                buddyStore.addHandOffLink(fromBuddyWithID: buddy.id, toBuddyWithID: target.id, acknowledgesLeavingThisMac: true)
            }
        }
    }
}

// MARK: - Backup models editor

/// "Backups": models to fall back on, in order, when the buddy's own fails
/// before doing anything (`FailoverModelProvider`). Up to three.
struct BuddyBackupModelsEditor: View {
    let buddy: WispBuddy
    @ObservedObject private var buddyStore = BuddyStore.shared

    var body: some View {
        let backups = buddy.backupModels
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("Backups")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundColor(DS.Colors.textSecondary)
                    .fixedSize()
                if backups.count < BuddyFailoverPolicy.maximumBackupModels {
                    Menu("Add backup") {
                        ForEach(BuddyModelChoice.allChoices.filter { $0 != buddy.modelChoice && !backups.contains($0) }) { choice in
                            Button(choice.sendsDataOffThisMachine ? "\(choice.displayName) · cloud" : choice.displayName) {
                                buddyStore.updateBackupModels(ofBuddyWithID: buddy.id, to: backups + [choice])
                            }
                        }
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .pointerCursor()
                }
            }
            ForEach(Array(backups.enumerated()), id: \.element) { position, backup in
                HStack(spacing: 6) {
                    Text("\(position + 1). \(backup.displayName)\(backup.sendsDataOffThisMachine ? " · cloud" : "")")
                        .font(.system(size: 12))
                        .foregroundColor(DS.Colors.textPrimary)
                    Button {
                        buddyStore.updateBackupModels(ofBuddyWithID: buddy.id, to: backups.filter { $0 != backup })
                    } label: {
                        Image(systemName: "xmark").font(.system(size: 10, weight: .semibold))
                    }
                    .buttonStyle(.plain)
                    .foregroundColor(DS.Colors.textTertiary)
                    .pointerCursor()
                    .nativeTooltip("Remove this backup")
                }
            }
            if !backups.isEmpty {
                Text(noteText(for: backups))
                    .font(.system(size: 10.5))
                    .foregroundColor(DS.Colors.textTertiary)
                    .frame(minWidth: 280, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func noteText(for backups: [BuddyModelChoice]) -> String {
        var note = "If its model hits a limit or is down before it has started, the next backup takes over, and the failed one is skipped for 10 minutes."
        let ownModelIsLocal = !(buddy.modelChoice?.sendsDataOffThisMachine ?? BuddyChatProviderSelection.current.sendsScreenshotsOffThisMachine)
        if ownModelIsLocal, let cloudBackup = backups.first(where: \.sendsDataOffThisMachine) {
            note += " Because \(cloudBackup.providerKind.displayName) might answer, this buddy is kept away from your brain and memory, as a cloud buddy is."
        }
        return note
    }
}

// MARK: - Runtime editor

/// "Runs on · Wisp ▾": whether the buddy runs in Wisp's own loop or keeps its
/// own Claude Code session per conversation (`BuddyRuntimeKind`).
struct BuddyRuntimeEditor: View {
    let buddy: WispBuddy
    @ObservedObject private var buddyStore = BuddyStore.shared
    @State private var cliStatus: ClaudeSubscriptionStatus = .checking

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("Runs on")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundColor(DS.Colors.textSecondary)
                    .fixedSize()
                Picker("Runs on", selection: Binding(
                    get: { buddy.runtimeKind },
                    set: { buddyStore.updateRuntime(ofBuddyWithID: buddy.id, to: $0) }
                )) {
                    ForEach(BuddyRuntimeKind.allCases) { runtimeKind in
                        Text(runtimeKind.sendsDataOffThisMachine ? "\(runtimeKind.displayName) · cloud" : runtimeKind.displayName)
                            .tag(runtimeKind)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .fixedSize()
                .pointerCursor()
            }

            if buddy.runtimeKind == .claudeCodeSession {
                Text(noteText)
                    .font(.system(size: 10.5))
                    .foregroundColor(noteIsWarning ? DS.Colors.warningText : DS.Colors.textTertiary)
                    .frame(minWidth: 280, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Show Workspace in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([
                        BuddyWorkspace.preparedFolderURL(forBuddyWithID: buddy.id)
                    ])
                }
                .buttonStyle(WispPillButtonStyle(isProminent: false))
                .controlSize(.small)
                .pointerCursor()
            }
        }
        .task(id: buddy.runtimeKind) {
            guard buddy.runtimeKind == .claudeCodeSession else { return }
            cliStatus = await ClaudeSubscriptionStatus.current()
        }
    }

    private var noteIsWarning: Bool {
        cliStatus == .notInstalled || cliStatus == .signedOut
    }

    private var noteText: String {
        switch cliStatus {
        case .notInstalled:
            return "Install Claude Code and run `claude` once to sign in, or this buddy can't run."
        case .signedOut:
            return "Run `claude` in Terminal once to sign in with your subscription, or this buddy can't run."
        case .checking, .signedIn:
            let sessionsText = BuddySessionSummary.text(
                for: Array(BuddySessionStore.shared.records(ofBuddyWithID: buddy.id).values)
            )
            return "Keeps one Claude Code session per conversation, on your Claude subscription. Its job, threads and notes go to Anthropic. Claude Code's own tools stay off, so whatever it does goes through Wisp and still asks first. "
                + sessionsText
        }
    }
}

// MARK: - Tool access editor

/// "Tools · All tools ▸": what this buddy may use, as switches per group.
/// Collapsed it is one line; a buddy with no limit shows "All tools".
struct BuddyToolAccessEditor: View {
    @Binding var toolAccess: BuddyToolAccess?
    /// Whether the buddy's model runs off this Mac, which takes the brain and
    /// the user's memory off the table.
    let modelSendsDataOffThisMachine: Bool

    @ObservedObject private var toolRegistry = AgentToolRegistry.shared
    @ObservedObject private var buddyStore = BuddyStore.shared
    @State private var isExpanded: Bool

    init(toolAccess: Binding<BuddyToolAccess?>, modelSendsDataOffThisMachine: Bool, startsExpanded: Bool = false) {
        _toolAccess = toolAccess
        self.modelSendsDataOffThisMachine = modelSendsDataOffThisMachine
        _isExpanded = State(initialValue: startsExpanded)
    }

    /// Only groups that have a tool right now, so no switch does nothing.
    private var availableGroups: [BuddyToolGroup] {
        let registeredToolNames = toolRegistry.toolNames
        return BuddyToolGroup.allCases.filter { group in
            // Asking other buddies is a run-only tool, not in the registry: it
            // exists whenever there is more than this one buddy.
            if group == .delegation { return buddyStore.shownBuddies.count > 1 }
            return registeredToolNames.contains { BuddyToolGroup.group(forToolNamed: $0) == group }
        }
    }

    private var availableServerNames: [String] {
        BuddyToolAccessPolicy.serverNames(inToolNames: toolRegistry.toolNames)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(WispMotion.smooth) { isExpanded.toggle() }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    Text("Tools · \(BuddyToolAccessPolicy.summary(of: toolAccess))")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .foregroundColor(DS.Colors.textSecondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .pointerCursor()
            .nativeTooltip("Choose what it's allowed to use")

            if isExpanded {
                VStack(alignment: .leading, spacing: 7) {
                    Toggle(isOn: Binding(
                        get: { toolAccess == nil },
                        set: { allowsEveryTool in toolAccess = allowsEveryTool ? nil : BuddyToolAccess.nothing }
                    )) {
                        Text("Every tool")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundColor(DS.Colors.textPrimary)
                    }
                    .toggleStyle(.switch)
                    .controlSize(.mini)

                    if let limitedToolAccess = toolAccess {
                        ForEach(availableGroups) { group in
                            groupRow(
                                title: group.title,
                                summary: group.summary,
                                symbolName: group.symbolName,
                                isAllowed: limitedToolAccess.allows(group),
                                isUnavailable: group.isPrivateKnowledge && modelSendsDataOffThisMachine,
                                groupID: group.rawValue
                            )
                        }
                        ForEach(availableServerNames, id: \.self) { serverName in
                            groupRow(
                                title: serverName,
                                summary: "Connected app",
                                symbolName: "puzzlepiece.extension",
                                isAllowed: limitedToolAccess.allowsServer(named: serverName),
                                isUnavailable: false,
                                groupID: BuddyToolAccessPolicy.groupID(forServerNamed: serverName)
                            )
                        }
                    }
                }
                .padding(.leading, 14)
                .transition(.opacity)
            }
        }
    }

    private func groupRow(
        title: String, summary: String, symbolName: String,
        isAllowed: Bool, isUnavailable: Bool, groupID: String
    ) -> some View {
        Toggle(isOn: Binding(
            get: { isAllowed && !isUnavailable },
            set: { newValue in toolAccess = toolAccess?.setting(groupID: groupID, isAllowed: newValue) }
        )) {
            HStack(spacing: 6) {
                Image(systemName: symbolName)
                    .font(.system(size: 10.5))
                    .frame(width: 14)
                    .foregroundColor(DS.Colors.textTertiary)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(DS.Colors.textPrimary)
                    Text(isUnavailable ? "Not available to cloud models" : summary)
                        .font(.system(size: 10.5))
                        .foregroundColor(DS.Colors.textTertiary)
                }
            }
        }
        .toggleStyle(.switch)
        .controlSize(.mini)
        .disabled(isUnavailable)
        .opacity(isUnavailable ? 0.55 : 1)
    }
}

extension BuddyModelChoice {
    /// Whether a buddy with this choice (nil = follows Wisp) runs off this Mac.
    static func sendsDataOffThisMachine(_ choice: BuddyModelChoice?) -> Bool {
        choice?.sendsDataOffThisMachine ?? BuddyChatProviderSelection.current.sendsScreenshotsOffThisMachine
    }
}

// MARK: - Shared list pieces

/// The one-line status under a buddy's name in every buddy list:
/// "Working…", "Done · 10:39 PM", "Failed · 10:39 PM", "Next · Tue 9:00 AM", "Ready".
enum BuddyStatusText {
    /// `restingMoodWord` is the buddy's own word for how it feels (its personality's
    /// `moodWord`); it stands in for a plain "Ready" when nothing else needs saying.
    static func line(for buddy: WispBuddy, isRunning: Bool, latestRunRecord: AgentTaskRecord?, restingMoodWord: String? = nil) -> String {
        if isRunning { return "Working…" }
        if let latestRunRecord {
            let finishedText = (latestRunRecord.finishedAt ?? latestRunRecord.startedAt)
                .formatted(date: .omitted, time: .shortened)
            switch latestRunRecord.status {
            case .failed: return "Failed · \(finishedText)"
            case .succeeded where !buddy.schedule.isRepeating: return "Done · \(finishedText)"
            default: break
            }
        }
        if let nextScheduledRunAt = buddy.nextScheduledRunAt {
            let nextRunText = Calendar.current.isDateInToday(nextScheduledRunAt)
                ? nextScheduledRunAt.formatted(date: .omitted, time: .shortened)
                : nextScheduledRunAt.formatted(.dateTime.weekday(.abbreviated).hour().minute())
            return "Next · \(nextRunText)"
        }
        return restingMoodWord.map { $0.prefix(1).uppercased() + $0.dropFirst() } ?? "Ready"
    }
}

/// A buddy's actions, as Rakazo's bot menu: the list's right-click menu and
/// the ⋯ button on a buddy's page. Clearing and deleting only *ask* — the
/// host decides how to confirm, since a sheet can't hang off the notch panel.
struct BuddyActionsMenuItems: View {
    let buddy: WispBuddy
    let isRunning: Bool
    /// Read state only makes sense from the list; on its own page the buddy is
    /// read by definition.
    let showsReadState: Bool
    let onDuplicated: (UUID) -> Void
    let onRequestClearConversation: () -> Void
    let onRequestDeletion: () -> Void

    @ObservedObject private var buddyStore = BuddyStore.shared
    @ObservedObject private var taskRegistry = AgentTaskRegistry.shared

    var body: some View {
        if isRunning {
            Button("Stop", systemImage: "stop.fill") {
                buddyStore.stopRun(ofBuddyWithID: buddy.id)
            }
        } else {
            Button("Run Now", systemImage: "play.fill") {
                buddyStore.runNow(buddyWithID: buddy.id)
            }
        }

        Divider()

        Button(buddy.isPinnedInList ? "Unpin" : "Pin", systemImage: buddy.isPinnedInList ? "pin.slash" : "pin") {
            buddyStore.setPinned(buddyWithID: buddy.id, isPinned: !buddy.isPinnedInList)
        }
        if showsReadState {
            Button(buddy.isHiddenInList ? "Show in List" : "Hide", systemImage: buddy.isHiddenInList ? "eye" : "eye.slash") {
                buddyStore.setHidden(buddyWithID: buddy.id, isHidden: !buddy.isHiddenInList)
            }
            let isUnread = buddyStore.isUnread(buddy, in: taskRegistry)
            Button(isUnread ? "Mark as Read" : "Mark as Unread", systemImage: isUnread ? "circle" : "circle.fill") {
                buddyStore.setMarkedUnread(buddyWithID: buddy.id, isMarkedUnread: !isUnread)
            }
        }
        Toggle(isOn: Binding(
            get: { buddy.postsNotificationWhenFinished },
            set: { newValue in buddyStore.setNotifiesWhenFinished(buddyWithID: buddy.id, notifiesWhenFinished: newValue) }
        )) {
            Label("Notify When Finished", systemImage: "bell")
        }

        Divider()

        Button("Duplicate", systemImage: "plus.square.on.square") {
            if let duplicatedBuddy = buddyStore.duplicateBuddy(withID: buddy.id) {
                onDuplicated(duplicatedBuddy.id)
            }
        }

        Divider()

        Button("Clear Conversation…", systemImage: "eraser", action: onRequestClearConversation)
        Button("Delete…", systemImage: "trash", role: .destructive, action: onRequestDeletion)
    }
}

// MARK: - A buddy's thread

struct BuddyDetailView: View {
    let buddyID: UUID
    /// Space to leave at the top so nothing sits behind the physical notch.
    let topInset: CGFloat
    /// Shows a copy made from the ⋯ menu.
    var onDuplicated: (UUID) -> Void = { _ in }

    /// Clearing and deleting are confirmed inline, above the controls: this
    /// view also lives in the non-activating notch panel, where a sheet or
    /// alert has no window to attach to.
    private enum PendingConfirmation {
        case clearConversation
        case deletion
    }

    @ObservedObject private var advancedFeatures = WispAdvancedFeaturesPreference.shared
    @ObservedObject private var buddyStore = BuddyStore.shared
    @ObservedObject private var taskRegistry = AgentTaskRegistry.shared
    @ObservedObject private var threadStore = BuddyThreadStore.shared
    @ObservedObject private var memoryStore = BuddyMemoryStore.shared

    @State private var expandedRunIDs: Set<UUID> = []
    @State private var draftMessageText = ""
    @State private var isMemoryExpanded = false
    @FocusState private var isMessageFieldFocused: Bool
    @State private var isRenaming = false
    @State private var editedName = ""
    @State private var pendingConfirmation: PendingConfirmation?
    @State private var isEditingJob = false
    @State private var editedInstruction = ""
    @State private var didFailToStartRun = false
    @FocusState private var isNameFieldFocused: Bool

    private let threadBottomAnchorID = "buddy-thread-bottom"

    var body: some View {
        if let buddy = buddyStore.buddy(withID: buddyID) {
            content(for: buddy)
        } else {
            Color.clear
        }
    }

    private func content(for buddy: WispBuddy) -> some View {
        // The whole stored thread, not just the runs History still holds.
        let threadTaskIDs = BuddyListPolicy.threadTaskIDs(
            exchangeTaskIDs: BuddyThreadPolicy.exchanges(threadStore.exchanges(ofBuddyWithID: buddy.id), inThread: nil).map(\.taskID),
            runTaskIDs: buddy.runTaskIDs.filter { runID in
                !threadStore.exchanges(ofBuddyWithID: buddy.id).contains { $0.taskID == runID && $0.threadID != nil }
            }
        )
        let latestRunRecord = buddyStore.latestRunRecord(of: buddy, in: taskRegistry)
        let isRunning = buddyStore.isRunning(buddy, in: taskRegistry)
        return VStack(spacing: 0) {
            header(for: buddy, isRunning: isRunning)
                .padding(.top, topInset + 4)

            ScrollViewReader { scrollProxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        greetingBubble(for: buddy)
                        jobCard(for: buddy)
                        memorySection(for: buddy)
                        BuddyToolAccessEditor(
                            toolAccess: Binding(
                                get: { buddy.toolAccess },
                                set: { newToolAccess in buddyStore.updateToolAccess(ofBuddyWithID: buddy.id, to: newToolAccess) }
                            ),
                            modelSendsDataOffThisMachine: buddy.sendsDataOffThisMachine
                        )
                        if threadTaskIDs.isEmpty {
                            Text(buddy.schedule.isRepeating
                                 ? "Hasn't run yet — its first run is \(nextRunPhrase(for: buddy))."
                                 : "Hasn't run yet.")
                                .font(.system(size: 11.5))
                                .foregroundColor(DS.Colors.textTertiary)
                        }
                        ForEach(threadTaskIDs, id: \.self) { taskID in
                            threadEntryView(taskID: taskID, buddyID: buddy.id)
                        }
                        Color.clear
                            .frame(height: 1)
                            .id(threadBottomAnchorID)
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .onAppear {
                    scrollProxy.scrollTo(threadBottomAnchorID, anchor: .bottom)
                }
                .onChange(of: latestRunRecord.map { "\($0.id)|\($0.status.displayName)|\($0.steps.count)" } ?? "") { _, _ in
                    withAnimation(.easeOut(duration: 0.2)) {
                        scrollProxy.scrollTo(threadBottomAnchorID, anchor: .bottom)
                    }
                    // A run that finishes while its thread is open has been seen.
                    buddyStore.markRead(buddyWithID: buddy.id, in: taskRegistry)
                }
            }

            if let pendingConfirmation {
                confirmationStrip(for: buddy, confirmation: pendingConfirmation)
            }
            messageField(for: buddy, isRunning: isRunning)
            controlBar(for: buddy, isRunning: isRunning)
        }
        .onAppear {
            buddyStore.markRead(buddyWithID: buddy.id, in: taskRegistry)
        }
        .onChange(of: buddyID) { _, newBuddyID in
            buddyStore.markRead(buddyWithID: newBuddyID, in: taskRegistry)
            isRenaming = false
            isEditingJob = false
            pendingConfirmation = nil
            didFailToStartRun = false
            expandedRunIDs = []
            draftMessageText = ""
        }
    }

    // MARK: Header

    private func header(for buddy: WispBuddy, isRunning: Bool) -> some View {
        VStack(spacing: 5) {
            BuddyAvatar(colorIndex: buddy.colorIndex, size: 34, isWorking: isRunning)
            if isRenaming {
                TextField("Name", text: $editedName)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(DS.Colors.textPrimary)
                    .multilineTextAlignment(.center)
                    .focused($isNameFieldFocused)
                    .frame(width: 180)
                    .padding(.vertical, 4)
                    .background(Capsule(style: .continuous).fill(WispColor.surface2))
                    .onSubmit {
                        buddyStore.rename(buddyWithID: buddy.id, to: editedName)
                        isRenaming = false
                    }
                    .onAppear { isNameFieldFocused = true }
            } else {
                Button {
                    editedName = buddy.name
                    isRenaming = true
                } label: {
                    HStack(spacing: 4) {
                        Text(buddy.name)
                            .font(.system(size: 12, weight: .semibold))
                        Image(systemName: "pencil")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundColor(DS.Colors.textTertiary)
                    }
                    .foregroundColor(DS.Colors.textPrimary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Capsule(style: .continuous).fill(WispColor.surface2))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .pointerCursor()
                .nativeTooltip("Rename this buddy")
                .overlay(alignment: .trailing) {
                    // Beside the name, outside its capsule, so the name stays centred.
                    actionsMenu(for: buddy, isRunning: isRunning)
                        .offset(x: 30)
                }
            }
        }
        .padding(.bottom, 4)
    }

    private func actionsMenu(for buddy: WispBuddy, isRunning: Bool) -> some View {
        Menu {
            BuddyActionsMenuItems(
                buddy: buddy,
                isRunning: isRunning,
                showsReadState: false,
                onDuplicated: onDuplicated,
                onRequestClearConversation: { pendingConfirmation = .clearConversation },
                onRequestDeletion: { pendingConfirmation = .deletion }
            )
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(DS.Colors.textSecondary)
                .frame(width: 24, height: 24)
                .background(Circle().fill(WispColor.surface2))
                .contentShape(Circle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .pointerCursor()
        .nativeTooltip("More")
    }

    // MARK: Thread

    private func greetingBubble(for buddy: WispBuddy) -> some View {
        Text("Hi, I'm \(buddy.name). This is my one job, and I'll keep at it for you.")
            .font(.system(size: 12.5))
            .foregroundColor(DS.Colors.textSecondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(WispColor.surface2)
            )
    }

    private func jobCard(for buddy: WispBuddy) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: "lightbulb")
                    .font(.system(size: 10, weight: .medium))
                Text("Its job")
                    .font(.system(size: 10.5, weight: .medium))
                Spacer(minLength: 0)
                if !isEditingJob {
                    Button {
                        editedInstruction = buddy.instruction
                        isEditingJob = true
                    } label: {
                        Label("Edit", systemImage: "pencil")
                            .font(.system(size: 10.5, weight: .medium))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .pointerCursor()
                    .nativeTooltip("Change this buddy's job — its thread and notes stay")
                }
            }
            .foregroundColor(DS.Colors.textTertiary)

            VStack(alignment: .leading, spacing: 5) {
                if isEditingJob {
                    jobEditor(for: buddy)
                } else {
                    Text(buddy.instruction)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(DS.Colors.textPrimary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(scheduleLine(for: buddy))
                    .font(.system(size: 11.5))
                    .foregroundColor(DS.Colors.textSecondary)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(BuddyAppearance.deepColor(forColorIndex: buddy.colorIndex).opacity(0.16))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(BuddyAppearance.deepColor(forColorIndex: buddy.colorIndex).opacity(0.35), lineWidth: 1)
            )
        }
    }

    private func jobEditor(for buddy: WispBuddy) -> some View {
        let trimmedInstruction = editedInstruction.trimmingCharacters(in: .whitespacesAndNewlines)
        return VStack(alignment: .trailing, spacing: 6) {
            TextField("What should it do?", text: $editedInstruction, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(DS.Colors.textPrimary)
                .lineLimit(2...6)
                .onSubmit { saveEditedJob(of: buddy) }
            HStack(spacing: 6) {
                Button("Cancel") { isEditingJob = false }
                    .font(.system(size: 11.5, weight: .medium))
                    .buddyButtonStyle(isProminent: false)
                Button("Save") { saveEditedJob(of: buddy) }
                    .font(.system(size: 11.5, weight: .semibold))
                    .buddyButtonStyle(isProminent: true)
                    .disabled(trimmedInstruction.isEmpty)
                    .opacity(trimmedInstruction.isEmpty ? 0.5 : 1)
            }
        }
    }

    private func saveEditedJob(of buddy: WispBuddy) {
        buddyStore.updateInstruction(ofBuddyWithID: buddy.id, to: editedInstruction)
        isEditingJob = false
    }

    /// What the buddy has chosen to remember. Hidden until it has saved
    /// something; each note can be forgotten.
    @ViewBuilder
    private func memorySection(for buddy: WispBuddy) -> some View {
        let savedNotes = memoryStore.facts(ofBuddyWithID: buddy.id)
        if !savedNotes.isEmpty {
            VStack(alignment: .leading, spacing: 5) {
                Button {
                    withAnimation(WispMotion.smooth) { isMemoryExpanded.toggle() }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                            .rotationEffect(.degrees(isMemoryExpanded ? 90 : 0))
                        Text(savedNotes.count == 1 ? "Remembers 1 thing" : "Remembers \(savedNotes.count) things")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .foregroundColor(DS.Colors.textSecondary)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .pointerCursor()

                if isMemoryExpanded {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(savedNotes, id: \.self) { savedNote in
                            HStack(alignment: .top, spacing: 6) {
                                Text(savedNote)
                                    .font(.system(size: 11.5))
                                    .foregroundColor(DS.Colors.textSecondary)
                                    .textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 4)
                                Button {
                                    memoryStore.forgetExactFact(savedNote, forBuddyWithID: buddy.id)
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 9, weight: .semibold))
                                        .foregroundColor(DS.Colors.textTertiary)
                                }
                                .buttonStyle(.plain)
                                .pointerCursor()
                                .nativeTooltip("Forget this")
                            }
                        }
                    }
                    .padding(.leading, 14)
                    .transition(.opacity)
                }
            }
        }
    }

    private func scheduleLine(for buddy: WispBuddy) -> String {
        guard buddy.schedule.isRepeating else { return buddy.schedule.summary() }
        return "\(buddy.schedule.summary()) · next \(nextRunPhrase(for: buddy)) · while Wisp is running"
    }

    private func nextRunPhrase(for buddy: WispBuddy) -> String {
        guard let nextScheduledRunAt = buddy.nextScheduledRunAt else { return "when you ask" }
        let calendar = Calendar.current
        let timeText = nextScheduledRunAt.formatted(date: .omitted, time: .shortened)
        if calendar.isDateInToday(nextScheduledRunAt) { return "today at \(timeText)" }
        if calendar.isDateInTomorrow(nextScheduledRunAt) { return "tomorrow at \(timeText)" }
        return nextScheduledRunAt.formatted(.dateTime.weekday(.wide)) + " at \(timeText)"
    }

    /// One exchange of the thread. While History still holds its run, the run
    /// shows live (progress, status, timing); once the run has aged out of
    /// History the thread's own copy of the question and answer is shown.
    private func threadEntryView(taskID: UUID, buddyID: UUID) -> some View {
        let runRecord = taskRegistry.records.first { $0.id == taskID }
        let exchange = threadStore.exchange(forTaskID: taskID, ofBuddyWithID: buddyID)
        return VStack(alignment: .leading, spacing: 7) {
            // A run of the buddy's own job needs no bubble (the job card says it);
            // one the user started with a message shows what they said.
            if let exchange, exchange.origin != .job {
                userMessageBubble(
                    exchange.origin == .delegated ? BuddyFlowPolicy.displayText(ofHandOffMessage: exchange.userText) : exchange.userText,
                    senderName: exchange.origin == .delegated ? exchange.requesterName : nil
                )
            }
            if let runRecord {
                if !runRecord.steps.isEmpty {
                    progressDisclosure(for: runRecord)
                }
                runOutcome(runRecord)
                HStack(spacing: 8) {
                    statusChip(for: runRecord.status)
                    Text(runTimingText(runRecord))
                        .font(.system(size: 10.5).monospacedDigit())
                        .foregroundColor(DS.Colors.textTertiary)
                }
            } else if let exchange {
                if let answerText = exchange.answerText, !answerText.isEmpty {
                    answerBubble(answerText)
                } else {
                    Text("No answer was kept for this run.")
                        .font(.system(size: 11.5))
                        .foregroundColor(DS.Colors.textTertiary)
                }
                Text(startedText(exchange.startedAt))
                    .font(.system(size: 10.5).monospacedDigit())
                    .foregroundColor(DS.Colors.textTertiary)
            }
        }
    }

    /// The buddy's answer, with its markdown (bold, links, code) drawn inline.
    private func answerBubble(_ answerText: String) -> some View {
        Text(BuddyAnswerFormatting.attributedAnswer(answerText))
            .font(.system(size: 12.5))
            .foregroundColor(DS.Colors.textPrimary)
            .tint(WispColor.Brand.lavender)
            .lineSpacing(2)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(WispColor.surface2)
            )
    }

    /// What was asked: the user's message, or — with `senderName` — another
    /// buddy's request, labelled so it isn't mistaken for the user's.
    private func userMessageBubble(_ messageText: String, senderName: String? = nil) -> some View {
        VStack(alignment: .trailing, spacing: 3) {
            if let senderName {
                Text("From \(senderName)")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundColor(DS.Colors.textTertiary)
            }
            Text(messageText)
                .font(.system(size: 12.5))
                .foregroundColor(DS.Colors.textPrimary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(senderName == nil ? WispColor.Brand.sage.opacity(0.22) : WispColor.surface3)
                )
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    private func progressDisclosure(for runRecord: AgentTaskRecord) -> some View {
        let isExpanded = expandedRunIDs.contains(runRecord.id)
        return VStack(alignment: .leading, spacing: 5) {
            Button {
                withAnimation(WispMotion.smooth) {
                    if isExpanded {
                        expandedRunIDs.remove(runRecord.id)
                    } else {
                        expandedRunIDs.insert(runRecord.id)
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    Text(runRecord.steps.count == 1 ? "1 progress message" : "\(runRecord.steps.count) progress messages")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .foregroundColor(DS.Colors.textSecondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .pointerCursor()

            if isExpanded {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(runRecord.steps) { step in
                        HStack(alignment: .top, spacing: 6) {
                            Circle()
                                .fill(step.isError ? DS.Colors.destructive : DS.Colors.textTertiary)
                                .frame(width: 4, height: 4)
                                .padding(.top, 5)
                            Text(step.summary)
                                .font(.system(size: 11))
                                .foregroundColor(DS.Colors.textTertiary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(.leading, 14)
                .transition(.opacity)
            }
        }
    }

    @ViewBuilder
    private func runOutcome(_ runRecord: AgentTaskRecord) -> some View {
        let answerText = AnswerDisplayText.cleaned(runRecord.finalText ?? "")
        switch runRecord.status {
        case .running, .waitingForApproval:
            HStack(spacing: 7) {
                ProgressView().controlSize(.small)
                Text(runRecord.status == .waitingForApproval
                     ? "Waiting for your ok"
                     : (runRecord.steps.last?.summary ?? "Working on it…"))
                    .font(.system(size: 12))
                    .foregroundColor(DS.Colors.textSecondary)
                    .lineLimit(2)
            }
        case .succeeded:
            answerBubble(answerText.isEmpty ? "Done." : answerText)
        case .failed(let failureReason):
            Text(answerText.isEmpty ? failureReason : answerText)
                .font(.system(size: 12))
                .foregroundColor(DS.Colors.destructiveText)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        case .cancelled, .interrupted:
            EmptyView()
        }
    }

    /// The monospaced, outlined status tag.
    private func statusChip(for status: AgentTaskRecord.Status) -> some View {
        let (chipText, chipColor): (String, Color) = {
            switch status {
            case .running: return ("WORKING", WispColor.Brand.lavender)
            case .waitingForApproval: return ("NEEDS YOUR OK", DS.Colors.warning)
            case .succeeded: return ("DONE", DS.Colors.success)
            case .failed: return ("FAILED", DS.Colors.destructive)
            case .cancelled: return ("STOPPED BY YOU", DS.Colors.textTertiary)
            case .interrupted: return ("INTERRUPTED", DS.Colors.textTertiary)
            }
        }()
        return Text(chipText)
            .font(.system(size: 9.5, weight: .medium, design: .monospaced))
            .tracking(0.8)
            .foregroundColor(chipColor)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(chipColor.opacity(0.5), lineWidth: 1)
            )
    }

    /// "5m 10s · 10:39 PM" (or "Yesterday 10:39 PM").
    private func runTimingText(_ runRecord: AgentTaskRecord) -> String {
        let totalSeconds = Int(runRecord.elapsedSeconds.rounded())
        let durationText = totalSeconds >= 60
            ? "\(totalSeconds / 60)m \(totalSeconds % 60)s"
            : "\(totalSeconds)s"
        return "\(durationText) · \(startedText(runRecord.startedAt))"
    }

    /// "10:39 PM" today, "Sep 28, 10:39 PM" before.
    private func startedText(_ startedAt: Date) -> String {
        if Calendar.current.isDateInToday(startedAt) {
            return startedAt.formatted(date: .omitted, time: .shortened)
        }
        return startedAt.formatted(.dateTime.month(.abbreviated).day().hour().minute())
    }

    // MARK: Controls

    /// Reply to the buddy. It answers in the same thread, remembering the
    /// earlier exchanges; disabled while it is mid-run.
    private func messageField(for buddy: WispBuddy, isRunning: Bool) -> some View {
        let trimmedDraft = draftMessageText.trimmingCharacters(in: .whitespacesAndNewlines)
        return HStack(spacing: 8) {
            // Typing stays open while it works; only sending waits, since a
            // buddy answers one thing at a time.
            TextField(isRunning ? "\(buddy.name) is working — reply when it's done" : "Message \(buddy.name)", text: $draftMessageText)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .foregroundColor(DS.Colors.textPrimary)
                .focused($isMessageFieldFocused)
                .onSubmit {
                    guard !isRunning else { return }
                    sendDraftMessage(to: buddy)
                }
            Button {
                sendDraftMessage(to: buddy)
            } label: {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 18))
                    .foregroundColor(trimmedDraft.isEmpty || isRunning ? DS.Colors.textTertiary : WispColor.Brand.sage)
            }
            .buttonStyle(.plain)
            .pointerCursor()
            .disabled(trimmedDraft.isEmpty || isRunning)
            .nativeTooltip("Send")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(Capsule(style: .continuous).fill(WispColor.surface2))
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(isMessageFieldFocused ? WispColor.Brand.sage.opacity(0.7) : DS.Colors.borderSubtle, lineWidth: 1)
        )
        .padding(.horizontal, 16)
        .padding(.top, 6)
    }

    private func sendDraftMessage(to buddy: WispBuddy) {
        let didStart = buddyStore.sendMessage(draftMessageText, toBuddyWithID: buddy.id)
        didFailToStartRun = !didStart && !draftMessageText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if didStart { draftMessageText = "" }
    }

    /// "Clear Gmail Digest's conversation? … [Cancel] [Clear]", above the controls.
    private func confirmationStrip(for buddy: WispBuddy, confirmation: PendingConfirmation) -> some View {
        let (questionText, detailText, confirmTitle): (String, String, String) = {
            switch confirmation {
            case .clearConversation:
                return ("Clear \(buddy.name)'s conversation?",
                        "It starts fresh. Its job, notes and settings stay, and its runs stay in History.",
                        "Clear")
            case .deletion:
                return ("Delete \(buddy.name)?",
                        "Its thread and notes are removed. Its runs stay in History.",
                        "Delete")
            }
        }()
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(questionText)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(DS.Colors.textPrimary)
                Text(detailText)
                    .font(.system(size: 10.5))
                    .foregroundColor(DS.Colors.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            Button("Cancel") { pendingConfirmation = nil }
                .font(.system(size: 11.5, weight: .medium))
                .buddyButtonStyle(isProminent: false)
            Button(confirmTitle) {
                switch confirmation {
                case .clearConversation:
                    buddyStore.clearConversation(ofBuddyWithID: buddy.id)
                    expandedRunIDs = []
                case .deletion:
                    buddyStore.deleteBuddy(withID: buddy.id)
                }
                pendingConfirmation = nil
            }
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundColor(DS.Colors.destructiveText)
            .buddyButtonStyle(isProminent: false)
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(WispColor.surface3)
        )
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .transition(.opacity)
    }

    private func controlBar(for buddy: WispBuddy, isRunning: Bool) -> some View {
        HStack(spacing: 10) {
            if isRunning {
                Button {
                    buddyStore.stopRun(ofBuddyWithID: buddy.id)
                } label: {
                    Label("Stop", systemImage: "stop.fill")
                        .font(.system(size: 12, weight: .semibold))
                }
                .buddyButtonStyle(isProminent: false)
            } else {
                Button {
                    didFailToStartRun = !buddyStore.runNow(buddyWithID: buddy.id)
                } label: {
                    Label("Run now", systemImage: "play.fill")
                        .font(.system(size: 12, weight: .semibold))
                }
                .buddyButtonStyle(isProminent: true)
                .nativeTooltip(didFailToStartRun
                    ? "This buddy's model is busy with other runs — try again when one finishes"
                    : "Do its job now")
            }

            VStack(alignment: .leading, spacing: 6) {
                BuddyScheduleEditor(schedule: Binding(
                    get: { buddy.schedule },
                    set: { newSchedule in buddyStore.updateSchedule(ofBuddyWithID: buddy.id, to: newSchedule) }
                ))
                if advancedFeatures.isEnabled {
                    BuddyModelEditor(modelChoice: Binding(
                        get: { buddy.modelChoice },
                        set: { newModelChoice in buddyStore.updateModelChoice(ofBuddyWithID: buddy.id, to: newModelChoice) }
                    ))
                }
            }

            Spacer(minLength: 0)

            if didFailToStartRun {
                Text("Busy — try again soon")
                    .font(.system(size: 10.5))
                    .foregroundColor(DS.Colors.warningText)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 14)
    }
}

// MARK: - New buddy

struct NewBuddyForm: View {
    let topInset: CGFloat
    let onCreated: (UUID) -> Void
    let onCancel: () -> Void

    @ObservedObject private var advancedFeatures = WispAdvancedFeaturesPreference.shared
    @ObservedObject private var buddyStore = BuddyStore.shared

    @State private var instructionText = ""
    @State private var schedule: BuddySchedule = .once
    /// Once the user picks a schedule themselves, stop guessing it from the text.
    @State private var hasChosenScheduleByHand = false
    @State private var modelChoice: BuddyModelChoice?
    @State private var toolAccess: BuddyToolAccess?
    @State private var personality: BuddyPersonality = .coach
    @FocusState private var isInstructionFieldFocused: Bool

    private var trimmedInstruction: String {
        instructionText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var previewName: String {
        guard !trimmedInstruction.isEmpty else { return "New buddy" }
        return BuddyNameGenerator.name(forInstruction: trimmedInstruction, existingNames: buddyStore.buddies.map(\.name))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                BuddyAvatar(colorIndex: buddyStore.nextColorIndex(), size: 46, isWorking: false)
                VStack(alignment: .leading, spacing: 3) {
                    Text(previewName)
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                        .foregroundColor(DS.Colors.textPrimary)
                        .animation(.easeOut(duration: 0.15), value: previewName)
                    Text("A buddy takes one job and keeps at it — once, or on a schedule. Its runs happen in the background.")
                        .font(.system(size: 11.5))
                        .foregroundColor(DS.Colors.textSecondary)
                        // Same reason as the model note: without a minimum width the
                        // window's minimum-size pass makes this text enormously tall.
                        .frame(minWidth: 280, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            TextField(
                "What should it do? e.g. Every morning, summarize what's new on Hacker News",
                text: $instructionText,
                axis: .vertical
            )
            .textFieldStyle(.plain)
            .font(.system(size: 13))
            .foregroundColor(DS.Colors.textPrimary)
            .lineLimit(3...6)
            .focused($isInstructionFieldFocused)
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(WispColor.surface2)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(isInstructionFieldFocused ? WispColor.Brand.sage.opacity(0.7) : DS.Colors.borderSubtle, lineWidth: 1)
            )
            .onChange(of: instructionText) { _, newInstructionText in
                guard !hasChosenScheduleByHand else { return }
                schedule = BuddySchedule.inferred(fromInstruction: newInstructionText)
            }

            if trimmedInstruction.isEmpty {
                starterJobs
            }

            BuddyScheduleEditor(schedule: Binding(
                get: { schedule },
                set: { newSchedule in
                    hasChosenScheduleByHand = true
                    schedule = newSchedule
                }
            ))

            BuddyPersonalityPicker(selection: $personality)

            if advancedFeatures.isEnabled {
                BuddyModelEditor(modelChoice: $modelChoice)
            }
            BuddyToolAccessEditor(
                toolAccess: $toolAccess,
                modelSendsDataOffThisMachine: BuddyModelChoice.sendsDataOffThisMachine(modelChoice)
            )

            Spacer(minLength: 0)

            HStack(spacing: 8) {
                Spacer(minLength: 0)
                Button("Cancel", action: onCancel)
                    .font(.system(size: 12, weight: .medium))
                    .buddyButtonStyle(isProminent: false)
                Button {
                    let newBuddy = buddyStore.createBuddy(
                        instruction: trimmedInstruction,
                        schedule: schedule,
                        modelChoice: modelChoice,
                        toolAccess: toolAccess,
                        personality: personality,
                        runImmediately: !schedule.isRepeating
                    )
                    onCreated(newBuddy.id)
                } label: {
                    Label(schedule.isRepeating ? "Create" : "Create & run", systemImage: "sparkles")
                        .font(.system(size: 12, weight: .semibold))
                }
                .buddyButtonStyle(isProminent: true)
                .disabled(trimmedInstruction.isEmpty)
                .opacity(trimmedInstruction.isEmpty ? 0.5 : 1)
            }
        }
        .padding(.horizontal, 22)
        .padding(.top, topInset + 16)
        .padding(.bottom, 16)
        .onAppear {
            isInstructionFieldFocused = true
        }
    }

    /// A few ready-made jobs for a blank form, so a first buddy is one click.
    /// Picking one fills the field (and its wording sets the schedule).
    private var starterJobs: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Or start from one of these")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundColor(DS.Colors.textTertiary)
            ForEach(BuddyListPolicy.starterJobs, id: \.instruction) { starterJob in
                Button {
                    instructionText = starterJob.instruction
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: starterJob.symbolName)
                            .font(.system(size: 11, weight: .medium))
                            .frame(width: 16)
                            .foregroundColor(DS.Colors.textTertiary)
                        Text(starterJob.instruction)
                            .font(.system(size: 12))
                            .foregroundColor(DS.Colors.textSecondary)
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(WispColor.surface2)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(PressableScaleButtonStyle())
                .pointerCursor()
            }
        }
        .transition(.opacity)
    }
}
