//
//  ReplyPanelWindowController.swift
//  leanring-buddy
//
//  Where Wisp's answers appear: a card at the right edge of the screen, under
//  the menu bar, instead of dropping out of the notch. The notch only asks, so
//  a long reply never crowds it. The panel is non-activating and takes the
//  keyboard only while the user types in its follow-up box; it opens when a
//  reply or glance card lands and goes away on ✕ or when the next question
//  clears the screen.
//

import AppKit
import Combine
import SwiftUI

/// Whether answers open in the on-screen reply panel (default) or, as before,
/// in the notch island.
@MainActor
final class ReplyPanelPreference: ObservableObject {
    static let shared = ReplyPanelPreference()

    private static let userDefaultsKey = "wisp.replyPanel.isEnabled"

    @Published var isEnabled: Bool {
        didSet { UserDefaults.standard.set(isEnabled, forKey: Self.userDefaultsKey) }
    }

    private init() {
        // On unless the user switched it off.
        if UserDefaults.standard.object(forKey: Self.userDefaultsKey) == nil {
            isEnabled = true
        } else {
            isEnabled = UserDefaults.standard.bool(forKey: Self.userDefaultsKey)
        }
    }
}

@MainActor
final class ReplyPanelWindowController {
    private var panel: NotchPanel?
    private let askBox = AskBoxModel()
    private let companionManager: CompanionManager
    private var cancellables = Set<AnyCancellable>()
    private var dismissObserver: NSObjectProtocol?
    private var resignKeyObserver: NSObjectProtocol?
    /// The reply the user closed, so a card refresh of the same answer doesn't
    /// pop the panel back open.
    private var dismissedReplyText: String?

    private static let panelWidth: CGFloat = 380
    private static let edgeMargin: CGFloat = 14
    private static let maxPanelHeight: CGFloat = 640

    init(companionManager: CompanionManager) {
        self.companionManager = companionManager
    }

    deinit {
        if let dismissObserver {
            NotificationCenter.default.removeObserver(dismissObserver)
        }
        if let resignKeyObserver {
            NotificationCenter.default.removeObserver(resignKeyObserver)
        }
    }

    func start() {
        askBox.beginTyping = { [weak self] in self?.beginTyping() }
        askBox.endTyping = { [weak self] in self?.endTyping() }
        // A click in another app takes the keyboard there, so the box goes back to plain text.
        resignKeyObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification, object: nil, queue: .main
        ) { [weak self] notification in
            let window = notification.object as? NSWindow
            MainActor.assumeIsolated {
                guard let self, let window, window === self.panel else { return }
                self.endTyping()
            }
        }

        Publishers.CombineLatest3(
            companionManager.$currentReplyText.removeDuplicates(),
            companionManager.$resolvedGlanceCard.map { $0 != nil }.removeDuplicates(),
            ReplyPanelPreference.shared.$isEnabled.removeDuplicates()
        )
        .receive(on: RunLoop.main)
        .sink { [weak self] replyText, hasCard, isEnabled in
            self?.update(replyText: replyText, hasCard: hasCard, isEnabled: isEnabled)
        }
        .store(in: &cancellables)

        // Push-to-talk clears Wisp's surfaces so they aren't in the screenshot.
        dismissObserver = NotificationCenter.default.addObserver(
            forName: .wispDismissPanel,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.hide() }
        }
    }

    private func update(replyText: String, hasCard: Bool, isEnabled: Bool) {
        let trimmed = replyText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isEnabled, !trimmed.isEmpty || hasCard else {
            if trimmed.isEmpty { dismissedReplyText = nil }
            hide()
            return
        }
        if let dismissedReplyText, dismissedReplyText == trimmed { return }
        show()
    }

    private func show() {
        if panel == nil { createPanel() }
        guard let panel else { return }
        position(panel, height: panel.frame.height)
        if !panel.isVisible {
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.18
                panel.animator().alphaValue = 1
            }
        }
    }

    private func hide() {
        guard let panel else { return }
        endTyping()
        self.panel = nil
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.14
            panel.animator().alphaValue = 0
        }, completionHandler: {
            panel.orderOut(nil)
        })
    }

    private func close() {
        dismissedReplyText = companionManager.currentReplyText
            .trimmingCharacters(in: .whitespacesAndNewlines)
        companionManager.dismissCurrentAnswer()
        hide()
    }

    // MARK: - Typing in the follow-up box

    private func beginTyping() {
        guard let panel, !askBox.isTyping else { return }
        panel.takeKeyboard()
        askBox.isTyping = true
    }

    private func endTyping() {
        guard let panel, askBox.isTyping else { return }
        askBox.isTyping = false
        panel.giveBackKeyboard()
    }

    private func createPanel() {
        let rootView = ReplyPanelView(
            companionManager: companionManager,
            guidedWalkthrough: companionManager.guidedWalkthrough,
            askBox: askBox,
            onClose: { [weak self] in self?.close() },
            onContentHeight: { [weak self] height in self?.resize(toContentHeight: height) }
        )
        .frame(width: Self.panelWidth)

        let hostingView = FirstMouseHostingView(rootView: rootView)
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = .clear

        let replyPanel = NotchPanel(
            contentRect: NSRect(x: 0, y: 0, width: Self.panelWidth, height: 160),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        replyPanel.isFloatingPanel = true
        replyPanel.level = .floating
        replyPanel.isOpaque = false
        replyPanel.backgroundColor = .clear
        replyPanel.hasShadow = true
        replyPanel.hidesOnDeactivate = false
        replyPanel.isExcludedFromWindowsMenu = true
        replyPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        replyPanel.contentView = hostingView
        // Esc leaves the box; the answer stays until it is closed or replaced.
        replyPanel.onEscapePressed = { [weak self] in self?.endTyping() }
        self.panel = replyPanel
    }

    private func resize(toContentHeight contentHeight: CGFloat) {
        guard let panel else { return }
        let height = min(max(contentHeight, 80), Self.maxPanelHeight)
        position(panel, height: height)
    }

    /// Top-right of the menu bar screen, just under the menu bar.
    private func position(_ panel: NSPanel, height: CGFloat) {
        guard let screen = NSScreen.screens.first else { return }
        let visibleFrame = screen.visibleFrame
        let frame = NSRect(
            x: visibleFrame.maxX - Self.panelWidth - Self.edgeMargin,
            y: visibleFrame.maxY - height - Self.edgeMargin,
            width: Self.panelWidth,
            height: height
        )
        if panel.frame != frame {
            panel.setFrame(frame, display: true)
        }
    }
}

private struct ReplyPanelHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private struct ReplyPanelBodyHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

struct ReplyPanelView: View {
    @ObservedObject var companionManager: CompanionManager
    @ObservedObject var guidedWalkthrough: GuidedWalkthroughSession
    let askBox: AskBoxModel
    let onClose: () -> Void
    let onContentHeight: (CGFloat) -> Void

    @State private var bodyHeight: CGFloat = 40

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            ScrollView {
                AnswerContent(companionManager: companionManager)
                    .background(
                        GeometryReader { proxy in
                            Color.clear.preference(key: ReplyPanelBodyHeightKey.self, value: proxy.size.height)
                        }
                    )
            }
            .frame(height: min(max(bodyHeight, 1), 420))
            .onPreferenceChange(ReplyPanelBodyHeightKey.self) { bodyHeight = $0 }
            .scrollBounceBehavior(.basedOnSize)
            // A walkthrough has its own Next and Stop, and a new question would end it.
            if !guidedWalkthrough.isActive {
                if companionManager.hasReplyText { AnswerActionRow(companionManager: companionManager, askBox: askBox) }
                NotchAskBox(model: askBox, placeholder: "Ask a follow-up") {
                    companionManager.askFromBox($0, isFollowUp: true)
                }
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(WispColor.Island.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
        )
        .environment(\.colorScheme, .dark)
        // The natural height of the card, so the window hugs a short answer.
        .background(
            GeometryReader { proxy in
                Color.clear.preference(key: ReplyPanelHeightKey.self, value: proxy.size.height)
            }
        )
        .onPreferenceChange(ReplyPanelHeightKey.self) { onContentHeight($0) }
    }

    private var header: some View {
        HStack(spacing: 7) {
            WispMark(state: companionManager.islandState.markState, size: 15)
            Text("Wisp")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundColor(WispColor.Island.textPrimary)
            Spacer(minLength: 0)
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundColor(WispColor.Island.textSecondary)
                    .frame(width: 22, height: 22)
                    .background(Circle().fill(WispColor.Island.controlFill))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help("Close")
        }
    }
}
