//
//  AnswerViews.swift
//  leanring-buddy
//
//  An answer and the buttons under it, drawn the same in the corner card (`ReplyPanelView`, where
//  answers open by default) and in the notch (`NotchHUDView`, when Settings puts them there).
//

import AppKit
import SwiftUI

/// The reply, its glance card, or the checklist when the answer is walked through step by step.
/// Doesn't scroll itself; both surfaces put it in a scroll view.
struct AnswerContent: View {
    @ObservedObject var companionManager: CompanionManager
    /// Observed on its own: `CompanionManager` doesn't announce a walkthrough starting or ending.
    @ObservedObject private var guidedWalkthrough: GuidedWalkthroughSession

    init(companionManager: CompanionManager) {
        self.companionManager = companionManager
        guidedWalkthrough = companionManager.guidedWalkthrough
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if guidedWalkthrough.isActive {
                GuidedWalkthroughChecklistView(
                    guidedWalkthrough: guidedWalkthrough,
                    onDoItForMe: { companionManager.performCurrentGuidedStepForUser() },
                    onReplan: { companionManager.replanGuidedWalkthrough() },
                    onNextStep: { companionManager.completeGuidedWalkthroughStep() },
                    onStop: { companionManager.endGuidedWalkthrough() }
                )
            } else {
                if companionManager.hasReplyText {
                    NotchReplyText(replyText: companionManager.currentReplyText)
                }
                glanceCard
                if companionManager.hasReplyText, isShowingMutedReplyNotice { mutedReplyNotice }
            }
        }
        .padding(.vertical, 2)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var glanceCard: some View {
        if let resolvedCard = companionManager.resolvedGlanceCard {
            switch resolvedCard {
            case let .generic(card): GlanceCardView(card: card)
            case let .weather(state): WeatherCardView(state: state)
            case let .calendar(state): CalendarCardView(state: state)
            case let .nowPlaying(state): NowPlayingCardView(state: state)
            case let .places(state): PlacesCardView(state: state)
            case let .source(state): SourceCardView(state: state)
            case let .reminders(state): RemindersCardView(state: state)
            case let .timer(state): TimerCardView(state: state)
            }
        }
    }

    /// The answer was meant to be spoken but the Mac's sound is off, so it went to the clipboard.
    private var isShowingMutedReplyNotice: Bool {
        companionManager.mutedReplyNoticeText != nil
            && companionManager.mutedReplyNoticeText == companionManager.currentReplyText
    }

    private var mutedReplyNotice: some View {
        HStack(spacing: 8) {
            Image(systemName: "speaker.slash.fill")
                .font(.system(size: 10, weight: .semibold))
                .foregroundColor(WispColor.Island.textSecondary)
            Text("Your Mac is muted, so it's on the clipboard")
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(WispColor.Island.textSecondary)
                .lineLimit(1)
            Spacer(minLength: 4)
            Button("Turn sound on") { companionManager.turnSoundOnAfterMutedReply() }
                .buttonStyle(WispIslandButtonStyle())
                .font(.system(size: 11, weight: .medium))
                .controlSize(.small)
                .pointerCursor()
                .accessibilityHint("Unmutes your Mac's sound output")
        }
    }
}

/// Copy, Insert and Open in Wisp. A fourth button appears only when the turn could be replayed
/// without the model; its save card shows the exact steps before anything is kept.
struct AnswerActionRow: View {
    @ObservedObject var companionManager: CompanionManager
    @ObservedObject var askBox: AskBoxModel

    /// Shown on the button that was clicked, for a moment.
    private enum Feedback: Equatable { case copied, inserted, insertFailed, shortcutSaved }

    @State private var feedback: Feedback?
    /// The app an Insert would type into; nil when that would be Wisp itself. Followed as the user
    /// switches apps, since the card can stay up for a long time.
    @State private var insertTargetAppName: String?

    var body: some View {
        HStack(spacing: 6) {
            NotchPillButton(title: feedback == .copied ? "Copied" : "Copy", action: copy)

            NotchPillButton(title: insertTitle, isEnabled: insertTargetAppName != nil, action: insert)
                .nativeTooltip(insertTargetAppName.map { "Type this answer at the cursor in \($0)" }
                    ?? "Click into a text field in another app first")

            if companionManager.learnedShortcutOffer != nil || feedback == .shortcutSaved {
                NotchPillButton(
                    symbolName: feedback == .shortcutSaved ? "checkmark" : "bookmark",
                    isEnabled: companionManager.learnedShortcutOffer != nil
                ) {
                    if companionManager.saveLearnedShortcutFromOffer() { show(.shortcutSaved) }
                }
                .nativeTooltip("Save as a shortcut — next time Wisp does this without asking the model")
                .accessibilityLabel("Save as a shortcut")
            }

            Spacer(minLength: 0)

            NotchPillButton(title: "Open in Wisp") { companionManager.openConversationWindow() }
        }
        .onAppear { updateInsertTarget(NSWorkspace.shared.frontmostApplication) }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didActivateApplicationNotification)) {
            updateInsertTarget($0.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)
        }
        .onChange(of: companionManager.currentReplyText) { _, _ in
            // A new answer shouldn't inherit the last one's "Copied".
            feedback = nil
        }
    }

    private var insertTitle: String {
        switch feedback {
        case .inserted: return "Inserted"
        case .insertFailed: return "Didn't work"
        default: return "Insert"
        }
    }

    private func updateInsertTarget(_ application: NSRunningApplication?) {
        let isWisp = application?.bundleIdentifier == Bundle.main.bundleIdentifier
        insertTargetAppName = isWisp ? nil : application?.localizedName
    }

    private func copy() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(companionManager.currentReplyText, forType: .string)
        show(.copied)
    }

    private func insert() {
        // Mid-typing the box has the keyboard, so the user's text field gets it back first.
        let isKeyboardInBox = askBox.isTyping
        askBox.endTyping?()
        Task { @MainActor in
            if isKeyboardInBox { try? await Task.sleep(for: .milliseconds(200)) }
            let insertionMethod = DictatedTextInserter.insert(companionManager.currentReplyText)
            show(insertionMethod == .failed ? .insertFailed : .inserted)
        }
    }

    private func show(_ newFeedback: Feedback) {
        feedback = newFeedback
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.6))
            if feedback == newFeedback { feedback = nil }
        }
    }
}

extension CompanionManager {
    var hasReplyText: Bool {
        !currentReplyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// The one way an answer is put away by hand. History and the chat still keep it.
    func dismissCurrentAnswer() {
        // The checklist is the only place to stop a walkthrough, so it ends with its answer.
        if guidedWalkthrough.isActive { endGuidedWalkthrough() }
        currentReplyText = ""
        resolvedGlanceCard = nil
    }

    /// A question typed into the notch's box or under an answer.
    func askFromBox(_ question: String, isFollowUp: Bool) {
        // Out of the way first: the answer opens again when it lands. The old text goes too, or the
        // same answer twice in a row would look like no change and stay hidden.
        NotificationCenter.default.post(name: .wispDismissPanel, object: nil)
        currentReplyText = ""
        // A question under an answer belongs to its chat, however long the answer has been up.
        if isFollowUp { ConversationBoundaryStore.shared.markContinuation() }
        askTypedQuestion(question, keepingFocusedScreenRegion: isFollowUp)
    }
}
