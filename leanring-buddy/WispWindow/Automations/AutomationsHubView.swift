//
//  AutomationsHubView.swift
//  leanring-buddy
//
//  The Jobs page: a "Say it" box, every job in one of three groups (Needs you, Runs on its own,
//  When you ask; `JobListPolicy` decides which), and the ready-made gallery. "Job" is only the
//  word on screen; in code and on disk a job is an `Automation`.
//
//  Three ways in, one card out. Saying it, picking a template and "Save as job" on a
//  History answer all end in `AutomationDraftCardView`, so there is a single place where a
//  job is looked over and saved. Other parts of the app ask for the card through
//  `WispWindowRouter` (`pendingAutomationDraft`, `isNewAutomationRequested`,
//  `automationIDToOpen`); this view takes each request and clears it.
//

import SwiftUI

/// One open draft card. A new session id makes the card rebuild its state when a different
/// draft replaces the current one.
private struct AutomationDraftSession: Identifiable {
    let id = UUID()
    let draft: AutomationDraft
    let existingAutomationID: UUID?
    let initiallyOpenField: AutomationDraftField?
}

struct AutomationsHubView: View {
    @ObservedObject private var automationStore = AutomationStore.shared
    @ObservedObject private var automationEngine = AutomationEngine.shared
    @ObservedObject private var buddyStore = BuddyStore.shared
    @ObservedObject private var buddiesPreference = WispBuddiesPreference.shared
    @ObservedObject private var heldActionStore = HeldActionStore.shared
    @ObservedObject private var router = WispWindowRouter.shared

    @State private var sayItText = ""
    @State private var sayItMessage: String?
    /// What the user typed when it didn't read as an automation, kept so "make it manual" can use it.
    @State private var unparsedSayItText: String?
    @State private var draftSession: AutomationDraftSession?
    @State private var expandedAutomationID: UUID?
    @State private var isGalleryExpanded: Bool?
    @State private var automationIDPendingDeletion: UUID?

    @FocusState private var isSayItFocused: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                sayItBox
                if let draftSession {
                    AutomationDraftCardView(
                        draft: draftSession.draft,
                        onSave: { savedAutomation in finishDraft(saving: savedAutomation) },
                        onCancel: { closeDraft() },
                        existingAutomationID: draftSession.existingAutomationID,
                        initiallyOpenField: draftSession.initiallyOpenField
                    )
                    .id(draftSession.id)
                    .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
                }
                jobSections
                gallerySection
            }
            .padding(20)
            .frame(maxWidth: 760, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .background(WispColor.windowBackground)
        .animation(WispMotion.island, value: draftSession?.id)
        .onChange(of: router.pendingAutomationDraft, initial: true) { _, pendingDraft in
            guard let pendingDraft else { return }
            beginDraft(pendingDraft)
            router.pendingAutomationDraft = nil
        }
        .onChange(of: router.isNewAutomationRequested, initial: true) { _, isRequested in
            guard isRequested else { return }
            beginDraft(AutomationDraftSaving.blankDraft())
            router.isNewAutomationRequested = false
            isSayItFocused = false
        }
        .onChange(of: router.automationIDToOpen, initial: true) { _, automationIDToOpen in
            guard let automationIDToOpen else { return }
            expandedAutomationID = automationIDToOpen
            router.automationIDToOpen = nil
        }
        .confirmationDialog(
            "Delete this job?",
            isPresented: Binding(
                get: { automationIDPendingDeletion != nil },
                set: { if !$0 { automationIDPendingDeletion = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                if let automationID = automationIDPendingDeletion {
                    delete(automationID: automationID)
                }
                automationIDPendingDeletion = nil
            }
            Button("Keep it", role: .cancel) { automationIDPendingDeletion = nil }
        } message: {
            Text("Its history goes with it. Anything it already wrote to Reminders or Calendar stays.")
        }
    }

    // MARK: - Say it

    private var sayItBox: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: "text.bubble")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(WispColor.accentText)
                TextField(
                    "Say it: “every weekday at 8, tell me what's due”",
                    text: $sayItText,
                    axis: .vertical
                )
                .textFieldStyle(.plain)
                .font(WispFont.body)
                .lineLimit(1...3)
                .focused($isSayItFocused)
                .onSubmit { handleSayIt() }
                .onChange(of: sayItText) { _, _ in
                    sayItMessage = nil
                    unparsedSayItText = nil
                }

                Button {
                    handleSayIt()
                } label: {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 11, weight: .bold))
                }
                .buttonStyle(WispPillButtonStyle())
                .controlSize(.small)
                .disabled(sayItText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .pointerCursor(isEnabled: !sayItText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityLabel("Make job")

                Button {
                    beginDraft(AutomationDraftSaving.blankDraft())
                } label: {
                    Label("New", systemImage: "plus")
                }
                .buttonStyle(WispPillButtonStyle(isProminent: false))
                .controlSize(.small)
                .pointerCursor()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .wispBentoSurface()

            if let sayItMessage {
                HStack(spacing: 10) {
                    Text(sayItMessage)
                        .font(WispFont.callout)
                        .foregroundStyle(WispColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let unparsedSayItText {
                        Button("Make it a manual one") {
                            beginDraft(manualDraft(from: unparsedSayItText))
                            sayItText = ""
                        }
                        .buttonStyle(WispPillButtonStyle(isProminent: false))
                        .controlSize(.small)
                        .pointerCursor()
                    }
                }
                .padding(.leading, 4)
                .transition(.opacity)
            }
        }
    }

    private func handleSayIt() {
        let spokenText = sayItText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !spokenText.isEmpty else { return }

        let buddyReferences = buddyStore.shownBuddies.map {
            AutomationBuddyReference(id: $0.id, name: $0.name, specialty: $0.specialty)
        }
        let parseResult = AutomationDraftParser.parse(spokenText, now: Date(), calendar: .current, buddies: buddyReferences)

        switch parseResult {
        case .draft(let parsedDraft):
            beginDraft(parsedDraft)
            sayItText = ""
        case .needsChoice(let parsedDraft, let field, let question):
            beginDraft(parsedDraft, initiallyOpenField: field)
            sayItText = ""
            sayItMessage = question
        case .unsure(let parsedDraft):
            beginDraft(parsedDraft)
            sayItText = ""
            sayItMessage = "I wasn't sure about this one. Check each part before saving."
        case .notAnAutomation:
            sayItMessage = "That reads like a question. Say when it should happen too."
            unparsedSayItText = spokenText
        }
    }

    private func manualDraft(from spokenText: String) -> AutomationDraft {
        AutomationDraft(
            originalText: spokenText,
            name: AutomationDraftNaming.name(fromInstruction: spokenText),
            trigger: .manual,
            action: .askBuddy(instruction: spokenText),
            outputs: [.notchCard],
            notify: .always
        )
    }

    // MARK: - Drafts

    private func beginDraft(_ draft: AutomationDraft, existingAutomationID: UUID? = nil, initiallyOpenField: AutomationDraftField? = nil) {
        // A saved job keeps what it has, so bringing Buddies back restores it.
        let draft = existingAutomationID == nil && buddiesPreference.isHidden ? draft.withoutBuddy : draft
        withAnimation(WispMotion.island) {
            draftSession = AutomationDraftSession(
                draft: draft,
                existingAutomationID: existingAutomationID,
                initiallyOpenField: initiallyOpenField
            )
        }
    }

    private func closeDraft() {
        withAnimation(WispMotion.island) { draftSession = nil }
    }

    private func finishDraft(saving automation: Automation) {
        let savedAutomation = AutomationDraftSaving.save(automation)
        sayItMessage = nil
        withAnimation(WispMotion.island) {
            draftSession = nil
            expandedAutomationID = savedAutomation.id
        }
    }

    private func delete(automationID: UUID) {
        automationEngine.delete(automationID: automationID)
        if expandedAutomationID == automationID { expandedAutomationID = nil }
    }

    // MARK: - Jobs

    @ViewBuilder
    private var jobSections: some View {
        let groups = JobListPolicy.groups(
            from: automationStore.automations,
            attentionItems: automationEngine.needsYou,
            nextRunDates: Dictionary(
                automationEngine.nextRuns.map { ($0.automationID, $0.date) },
                uniquingKeysWith: { firstDate, _ in firstDate }
            ),
            approvalDates: Dictionary(
                heldActionStore.actions.map { ($0.automationID, $0.createdAt) }
                    + heldActionStore.results.filter(\.needsLook).map { ($0.automationID, $0.resolvedAt) },
                uniquingKeysWith: max
            )
        )
        jobSection(title: "Needs you", jobs: groups.needsYou, needsTheUser: true)
        jobSection(title: "Runs on its own", jobs: groups.runsOnItsOwn, needsTheUser: false)
        jobSection(title: "When you ask", jobs: groups.whenYouAsk, needsTheUser: false)
    }

    @ViewBuilder
    private func jobSection(title: String, jobs: [Automation], needsTheUser: Bool) -> some View {
        if !jobs.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                AutomationSectionTitle(title: title, detail: "\(jobs.count)")
                ForEach(jobs) { automation in
                    JobListRow(
                        automation: automation,
                        needsTheUser: needsTheUser,
                        isExpanded: expandedAutomationID == automation.id,
                        onToggleExpanded: {
                            withAnimation(WispMotion.smooth) {
                                expandedAutomationID = expandedAutomationID == automation.id ? nil : automation.id
                            }
                        },
                        onDismiss: { dismissFromNeedsYou(automation) },
                        onEdit: {
                            beginDraft(AutomationDraft(from: automation), existingAutomationID: automation.id)
                        },
                        onDelete: { automationIDPendingDeletion = automation.id }
                    )
                }
            }
        }
    }

    /// Sends a job back to its own group. One that Wisp paused stays paused; the user has now
    /// seen why, so from here on it is simply a paused job.
    private func dismissFromNeedsYou(_ automation: Automation) {
        withAnimation(WispMotion.smooth) {
            for attentionItem in automationEngine.needsYou where attentionItem.automationID == automation.id {
                automationEngine.dismissAttentionItem(id: attentionItem.id)
            }
            if JobListPolicy.wasPausedByWisp(automation) {
                automationStore.setPausedReason(nil, forAutomationID: automation.id)
            }
        }
    }

    // MARK: - Gallery

    private var isGalleryOpen: Bool {
        isGalleryExpanded ?? automationStore.automations.isEmpty
    }

    private var gallerySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(WispMotion.smooth) { isGalleryExpanded = !isGalleryOpen }
            } label: {
                HStack(spacing: 6) {
                    AutomationSectionTitle(title: "Ready-made", detail: "pick one, then look it over")
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(WispColor.textTertiary)
                        .rotationEffect(.degrees(isGalleryOpen ? 0 : -90))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .pointerCursor()
            .accessibilityLabel("Ready-made jobs")
            .accessibilityValue(isGalleryOpen ? "Expanded" : "Collapsed")

            if isGalleryOpen {
                AutomationTemplateGallery { pickedTemplate in
                    beginDraft(AutomationDraftSaving.draft(for: pickedTemplate))
                }
                .transition(.opacity)
            }
        }
    }
}

// MARK: - Page

/// `WispPage.automations`, "Jobs" on screen: the hub as a page.
struct AutomationsPage: View {
    init() {}

    var body: some View {
        AutomationsHubView()
    }
}

// MARK: - Row

/// One job: its name, when it runs and how it last went, with Run in reach. Opened, it shows what
/// the job does, its history, and Edit / Delete.
private struct JobListRow: View {
    let automation: Automation
    /// Listed under Needs you: the last line is a problem, and the row can be dismissed.
    let needsTheUser: Bool
    let isExpanded: Bool
    let onToggleExpanded: () -> Void
    let onDismiss: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void

    @ObservedObject private var automationEngine = AutomationEngine.shared
    @ObservedObject private var runHistoryStore = AutomationRunHistoryStore.shared
    @ObservedObject private var buddyStore = BuddyStore.shared
    @ObservedObject private var buddiesPreference = WispBuddiesPreference.shared
    @ObservedObject private var heldActionStore = HeldActionStore.shared

    /// In Needs you for a problem, not (only) for an action waiting for a yes or no.
    private var canDismiss: Bool {
        automationEngine.needsYou.contains { $0.automationID == automation.id } || JobListPolicy.wasPausedByWisp(automation)
    }

    private var isRunning: Bool {
        automationEngine.runningAutomationIDs.contains(automation.id)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            headerRow
            HeldActionList(automationID: automation.id)
                .padding(.horizontal, 14)
            if isExpanded {
                VStack(alignment: .leading, spacing: 12) {
                    Divider().opacity(0.5)
                    detailRows
                    if buddiesPreference.isHidden {
                        switch automation.action {
                        case .syncCanvas: JobsTab(part: .canvas)
                        case .buildDailyChecklist: JobsTab(part: .checklist)
                        default: EmptyView()
                        }
                    }
                    if case .askBuddy = automation.action {
                        AutomationNotesEditor(automationID: automation.id)
                    }
                    AutomationRunHistoryView(automationID: automation.id)
                    HStack(spacing: 8) {
                        Button("Edit", action: onEdit)
                            .buttonStyle(WispPillButtonStyle(isProminent: false))
                            .controlSize(.small)
                            .pointerCursor()
                        Button("Delete", action: onDelete)
                            .buttonStyle(WispPillButtonStyle.destructive)
                            .controlSize(.small)
                            .pointerCursor()
                    }
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 14)
                .transition(.opacity)
            }
        }
        .wispBentoSurface(isInteractive: false, isLive: isRunning)
    }

    // MARK: - Header

    private var headerRow: some View {
        HStack(spacing: 10) {
            Button(action: onToggleExpanded) {
                HStack(spacing: 10) {
                    ownerFace
                    VStack(alignment: .leading, spacing: 2) {
                        Text(automation.name)
                            .font(WispFont.bodyMedium)
                            .foregroundStyle(automation.isEnabled ? WispColor.textPrimary : WispColor.textTertiary)
                            .lineLimit(1)
                        if let whenLine {
                            Text(whenLine)
                                .font(WispFont.caption)
                                .foregroundStyle(WispColor.textSecondary)
                                .lineLimit(1)
                        }
                        // Redrawn each minute, or "Just now" would stay for as long as the page is open.
                        TimelineView(.everyMinute) { _ in
                            Text(lastResultLine)
                                .font(WispFont.caption)
                                .foregroundStyle(needsTheUser && !isRunning ? WispColor.warningText : WispColor.textTertiary)
                                .lineLimit(needsTheUser ? 3 : 1)
                                .multilineTextAlignment(.leading)
                        }
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(WispColor.textTertiary)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .pointerCursor()
            .accessibilityLabel([automation.name, whenLine, lastResultLine].compactMap { $0 }.joined(separator: ". "))
            .accessibilityHint(isExpanded ? "Collapses the details." : "Shows what it does, its history and options.")

            runButton
            // A job the user starts has nothing to pause from here; its switch is in the details.
            if automation.trigger != .manual {
                pauseSwitch
            }
            if needsTheUser, canDismiss {
                dismissButton
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }

    private var runButton: some View {
        Button {
            Task { _ = await automationEngine.run(automationID: automation.id, reason: .manual, parameterValues: nil) }
        } label: {
            if isRunning {
                ProgressView().controlSize(.mini)
            } else if automation.trigger == .manual {
                Text("Run")
            } else {
                Image(systemName: "play.fill").font(.system(size: 9, weight: .bold))
            }
        }
        .buttonStyle(WispPillButtonStyle(isProminent: false))
        .controlSize(.small)
        .disabled(isRunning)
        .pointerCursor(isEnabled: !isRunning)
        .help("Run now")
        .accessibilityLabel("Run \(automation.name) now")
    }

    private var pauseSwitch: some View {
        Toggle("", isOn: Binding(
            get: { automation.isEnabled },
            set: { isOn in automationEngine.setPaused(!isOn, forAutomationID: automation.id) }
        ))
        .labelsHidden()
        .toggleStyle(.switch)
        .controlSize(.small)
        .pointerCursor()
        .accessibilityLabel("\(automation.name) enabled")
    }

    private var dismissButton: some View {
        Button(action: onDismiss) {
            Image(systemName: "xmark")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(WispColor.textTertiary)
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointerCursor()
        .help("Dismiss")
        .accessibilityLabel("Dismiss \(automation.name)")
    }

    @ViewBuilder
    private var ownerFace: some View {
        if let buddy = buddyStore.shownBuddy(withID: automation.buddyID) {
            BuddyAvatar(
                colorIndex: buddy.colorIndex,
                size: 30,
                isWorking: automationEngine.activeBuddyIDs.contains(buddy.id) && isRunning
            )
        } else {
            Image(systemName: automation.symbolName)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(WispColor.accentText)
                .frame(width: 30, height: 30)
                .background(Circle().fill(WispColor.accentText.opacity(0.14)))
        }
    }

    // MARK: - Lines

    private var nextRunDate: Date? {
        automationEngine.nextRuns.first { $0.automationID == automation.id }?.date ?? automation.nextRunAt
    }

    /// What starts it, and when that is next. Nil for a job with a Run button, which says it already.
    private var whenLine: String? {
        let triggerText = AutomationDisplayText.triggerSummary(automation.trigger)
        if !automation.isEnabled { return "Paused · \(triggerText)" }
        if automationEngine.automationIDsWaitingForInternet.contains(automation.id) {
            return "Waiting for the internet · runs when it's back"
        }
        if case .schedule = automation.trigger, let nextRunDate {
            return "\(triggerText) · next \(AutomationDisplayText.whenText(nextRunDate))"
        }
        return automation.trigger == .manual ? nil : triggerText
    }

    /// Running, Wisp's reason for pausing it, or how the last run went.
    private var lastResultLine: String {
        if isRunning { return "Running…" }
        let heldActions = heldActionStore.actions(ofAutomationWithID: automation.id)
        let waitingCount = heldActions.filter { $0.state == .waiting }.count
        if waitingCount > 0 { return waitingCount == 1 ? "1 action needs your OK" : "\(waitingCount) actions need your OK" }
        if let unansweredState = heldActions.first?.state { return unansweredState.statusText }
        if JobListPolicy.wasPausedByWisp(automation), let pausedReason = automation.pausedReason { return pausedReason }
        let lastAnswer = heldActionStore.results(ofAutomationWithID: automation.id).max { $0.resolvedAt < $1.resolvedAt }
        let lastEvent = JobListPolicy.lastEvent(
            of: automation,
            recordsNewestFirst: runHistoryStore.records(forAutomationID: automation.id),
            lastAnswerAt: lastAnswer?.resolvedAt
        )
        switch lastEvent {
        case .neverRan:
            return "Hasn't run yet"
        case .ran(let date):
            return "Last run \(AutomationDisplayText.midSentence(AutomationDisplayText.agoText(date)))"
        case .finished(let record):
            return "\(AutomationDisplayText.agoText(record.finishedAt ?? record.startedAt)) · \(AutomationDisplayText.outcomeText(record.outcome))"
        case .answeredApproval:
            return lastAnswer.map(AutomationDisplayText.answeredApprovalLine) ?? "Hasn't run yet"
        }
    }

    // MARK: - Details

    private var detailRows: some View {
        Grid(alignment: .topLeading, horizontalSpacing: 14, verticalSpacing: 6) {
            detailRow("Does", AutomationDisplayText.actionDetail(automation.action))
            detailRow("When", AutomationDisplayText.triggerSummary(automation.trigger))
            detailRow("Uses", AutomationDisplayText.sourceSummary(automation.source))
            if case .askBuddy = automation.action {
                let settings = AutomationSettingsResolver.resolve(
                    automation.settings,
                    buddy: automation.buddyID.flatMap { buddyStore.buddy(withID: $0) }
                )
                detailRow("Model", AutomationDisplayText.modelSummary(settings))
                detailRow("Tools", BuddyToolAccessPolicy.summary(of: settings.toolAccess))
                if let filesSummary = AutomationDisplayText.filesSummary(automation.settings) { detailRow("Files", filesSummary) }
                detailRow("May do", AutomationDisplayText.approvalLevelTitle(AutomationSettingsResolver.approvalLevel(of: automation)))
            }
            detailRow("Then", AutomationDisplayText.outputsList(automation.outputs))
            detailRow("Tells you", AutomationDisplayText.notifyTitle(automation.notify))
        }
    }

    private func detailRow(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label)
                .foregroundStyle(WispColor.textTertiary)
                .gridColumnAlignment(.leading)
            Text(value)
                .foregroundStyle(WispColor.textSecondary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(WispFont.callout)
        .accessibilityElement(children: .combine)
    }
}
