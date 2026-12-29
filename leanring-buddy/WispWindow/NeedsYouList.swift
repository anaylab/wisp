//
//  NeedsYouList.swift
//  leanring-buddy
//
//  "Needs you" on the main page: approvals first, then problems that block Wisp (each with its
//  fix), then work that finished while the user was away. `WispInboxPolicy` orders and caps it.
//  Plain rows under one heading; only a saved approval, which has words to read and edit, is a card.
//  Draws nothing at all when nothing is waiting.
//

import AppKit
import Combine
import SwiftUI

/// Alerts dismissed since launch, kept apart from the view because the main page comes and goes.
@MainActor
final class NeedsYouDismissals: ObservableObject {
    static let shared = NeedsYouDismissals()
    @Published var alerts = WispInboxDismissals()
}

struct NeedsYouList: View {
    @ObservedObject var companionManager: CompanionManager
    @ObservedObject var taskRegistry: AgentTaskRegistry
    @ObservedObject var router: WispWindowRouter
    @ObservedObject private var voiceOutputPreference = VoiceOutputPreference.shared
    @ObservedObject private var automationEngine = AutomationEngine.shared
    @ObservedObject private var heldActionStore = HeldActionStore.shared
    @ObservedObject private var finishedWorkInbox = FinishedWorkInbox.shared
    @ObservedObject private var mailInboxEngine = MailInboxEngine.shared
    @ObservedObject private var mailInboxPreferences = MailInboxPreferences.shared
    @ObservedObject private var dismissals = NeedsYouDismissals.shared

    @State private var localServicesHealth = LocalServicesHealth.unknown
    /// Whether the list shows everything instead of its few most pressing items.
    @State private var isExpanded = false

    private let refreshIntervalSeconds: UInt64 = 30

    var body: some View {
        let alerts = needsYouAlerts
        let layout = WispInboxPolicy.layout(
            of: alerts.map { WispInboxEntry(id: $0.id, kind: $0.kind, occurredAt: $0.occurredAt) },
            showsAll: isExpanded
        )
        let shownAlerts = layout.shownIDs.compactMap { shownID in alerts.first { $0.id == shownID } }
        VStack(alignment: .leading, spacing: 0) {
            if !shownAlerts.isEmpty {
                HStack {
                    MainPageHeading("Needs you")
                    Spacer(minLength: 0)
                    if layout.hiddenCount > 0 || isExpanded {
                        MainPageLink(isExpanded ? "Show less" : "\(layout.hiddenCount) more") {
                            withAnimation(WispMotion.island) { isExpanded.toggle() }
                        }
                    }
                }
                ForEach(shownAlerts) { alert in
                    Group {
                        if let heldAction = alert.heldAction {
                            HeldActionCard(heldAction: heldAction, showsJobName: true).padding(.vertical, 6)
                        } else {
                            row(alert)
                        }
                    }
                    .transition(.opacity)
                }
            }
        }
        .animation(WispMotion.island, value: shownAlerts.map(\.id))
        .task {
            while !Task.isCancelled {
                localServicesHealth = await LocalServicesHealth.check()
                if !localServicesHealth.isLocalModelUnreachable { dismissals.alerts.conditionCleared(id: "ollama") }
                if !localServicesHealth.isVoiceServerUnreachable { dismissals.alerts.conditionCleared(id: "tts") }
                try? await Task.sleep(nanoseconds: refreshIntervalSeconds * 1_000_000_000)
            }
        }
    }

    private func row(_ alert: NeedsYouAlert) -> some View {
        HStack(spacing: 12) {
            Image(systemName: alert.symbolName)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(alert.kind == .result ? WispColor.textSecondary : WispColor.warningText)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text(alert.title)
                    .font(WispFont.bodyMedium)
                    .foregroundStyle(WispColor.textPrimary)
                    .lineLimit(1)
                Text(alert.detail)
                    .font(WispFont.callout)
                    .foregroundStyle(WispColor.textSecondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            if let actionTitle = alert.actionTitle, let action = alert.action {
                Button(actionTitle, action: action)
                    .buttonStyle(WispPillButtonStyle(isProminent: false))
                    .controlSize(.small)
                    .pointerCursor()
            }
            Button {
                withAnimation(WispMotion.island) { dismissals.alerts.dismiss(id: alert.id) }
                if let automationAttentionItemID = alert.automationAttentionItemID {
                    automationEngine.dismissAttentionItem(id: automationAttentionItemID)
                }
                if let heldActionResultID = alert.heldActionResultID {
                    heldActionStore.markSeen(resultID: heldActionResultID)
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(WispColor.textTertiary)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .pointerCursor()
            .accessibilityLabel("Dismiss")
            .nativeTooltip("Dismiss")
        }
        .padding(.vertical, 8)
        .overlay(alignment: .bottom) { MainPageHairline() }
    }

    // MARK: - What is waiting

    /// One problem blocking Wisp, with the action that fixes it.
    private struct NeedsYouAlert: Identifiable {
        let id: String
        let symbolName: String
        let title: String
        let detail: String
        let actionTitle: String?
        let action: (() -> Void)?
        /// Set for an automation's failure or approval request, so dismissing
        /// the card also tells the engine and it stays gone.
        var automationAttentionItemID: UUID? = nil
        /// An action a job saved for the user; drawn as its own card with Allow and No.
        var heldAction: HeldAction? = nil
        /// An action the user allowed that didn't happen.
        var heldActionResultID: UUID? = nil
        /// Where it sorts in the inbox: approvals first, finished results last.
        var kind: WispInboxKind = .system
        var occurredAt: Date = .distantPast
    }

    private var needsYouAlerts: [NeedsYouAlert] {
        var alerts: [NeedsYouAlert] = []

        if companionManager.isListeningPaused {
            alerts.append(NeedsYouAlert(
                id: "listening-paused",
                symbolName: "pause.circle",
                title: "Listening is paused",
                detail: "The talk shortcut is off until you resume.",
                actionTitle: "Resume",
                action: { companionManager.setListeningPaused(false) }
            ))
        }

        if localServicesHealth.isLocalModelUnreachable {
            alerts.append(NeedsYouAlert(
                id: "ollama",
                symbolName: "cpu",
                title: "The local model isn't running",
                detail: "Start Ollama with `ollama serve` in Terminal.",
                actionTitle: "Copy command",
                action: {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString("ollama serve", forType: .string)
                }
            ))
        }

        if localServicesHealth.isVoiceServerUnreachable && voiceOutputPreference.isReplySpeechEnabled {
            alerts.append(NeedsYouAlert(
                id: "tts",
                symbolName: "speaker.slash",
                title: "The voice server isn't running",
                detail: "Replies show in the notch but won't be spoken.",
                actionTitle: "Use silent mode",
                action: { voiceOutputPreference.isReplySpeechEnabled = false }
            ))
        }

        if let confirmation = companionManager.pendingToolConfirmation {
            alerts.append(NeedsYouAlert(
                id: WispInboxDismissals.approvalID(forConfirmationWithID: confirmation.id),
                symbolName: "hand.raised",
                title: "Wisp is waiting for your ok",
                detail: "The request is under the notch — allow it or cancel it there.",
                actionTitle: nil,
                action: nil,
                kind: .approval,
                occurredAt: Date()
            ))
        }

        for heldAction in heldActionStore.actions {
            alerts.append(NeedsYouAlert(
                id: "held-\(heldAction.id.uuidString)",
                symbolName: "hand.raised",
                title: AutomationDisplayText.heldActionTitle(toolName: heldAction.toolName),
                detail: "",
                actionTitle: nil,
                action: nil,
                heldAction: heldAction,
                kind: .approval,
                occurredAt: heldAction.createdAt
            ))
        }

        for result in heldActionStore.results where result.needsLook {
            alerts.append(NeedsYouAlert(
                id: "held-result-\(result.id.uuidString)",
                symbolName: "exclamationmark.triangle",
                title: AutomationDisplayText.heldActionTitle(toolName: result.toolName),
                detail: AutomationDisplayText.heldActionResultText(result),
                actionTitle: "Open",
                action: {
                    router.automationIDToOpen = result.automationID
                    router.select(.automations)
                },
                heldActionResultID: result.id,
                kind: .failure,
                occurredAt: result.resolvedAt
            ))
        }

        if let recentFailure = mostRecentUnfinishedTask {
            alerts.append(NeedsYouAlert(
                id: "failure-\(recentFailure.id.uuidString)",
                symbolName: "exclamationmark.triangle",
                title: "Didn't finish: \(recentFailure.title)",
                detail: failureDetail(for: recentFailure),
                actionTitle: "See in History",
                action: { router.select(.timeline) },
                kind: .failure,
                occurredAt: recentFailure.finishedAt ?? recentFailure.startedAt
            ))
        }

        // Automations that failed, or were declined because they needed an OK
        // nobody was there to give. The engine decides what belongs here; Today
        // only renders it.
        for attentionItem in automationEngine.needsYou {
            alerts.append(NeedsYouAlert(
                id: "automation-\(attentionItem.id.uuidString)",
                symbolName: "exclamationmark.arrow.triangle.2.circlepath",
                title: attentionItem.title,
                detail: attentionItem.detail,
                actionTitle: "Open",
                action: {
                    router.automationIDToOpen = attentionItem.automationID
                    router.select(.automations)
                },
                automationAttentionItemID: attentionItem.id,
                kind: .failure,
                occurredAt: attentionItem.occurredAt
            ))
        }

        // Important mail waiting, and replies Wisp wrote ahead for it.
        if mailInboxPreferences.isEnabled && mailInboxEngine.importantWaitingCount > 0 {
            let waitingCount = mailInboxEngine.importantWaitingCount
            let draftCount = mailInboxEngine.draftsReadyCount
            alerts.append(NeedsYouAlert(
                id: "mail-\(waitingCount)-\(draftCount)",
                symbolName: "envelope.badge",
                title: waitingCount == 1 ? "1 important email" : "\(waitingCount) important emails",
                detail: draftCount == 0 ? "Waiting in your Inbox." : (draftCount == 1 ? "A reply is written and waiting for you." : "\(draftCount) replies are written and waiting for you."),
                actionTitle: "Open Inbox",
                action: { router.select(.mail) },
                kind: .result,
                occurredAt: mailInboxEngine.lastSyncAt ?? .distantPast
            ))
        }

        // Work that finished while the user was away. Nothing is wrong, so it sorts last
        // and goes away once the user has looked at it.
        for finishedRecord in finishedWorkInbox.unseenRecords(in: taskRegistry) {
            alerts.append(NeedsYouAlert(
                id: "finished-\(finishedRecord.id.uuidString)",
                symbolName: "checkmark.circle",
                title: "Finished: \(finishedRecord.title)",
                detail: "Ready to read in History.",
                actionTitle: "See result",
                action: {
                    finishedWorkInbox.markAllSeen()
                    router.select(.timeline)
                },
                kind: .result,
                occurredAt: finishedRecord.finishedAt ?? finishedRecord.startedAt
            ))
        }

        return alerts.filter { !dismissals.alerts.isDismissed(id: $0.id) }
    }

    /// The newest task from the last two hours that failed or was cut off by a
    /// quit — worth a nudge, where an older one is just history.
    private var mostRecentUnfinishedTask: AgentTaskRecord? {
        let oldestRelevantDate = Date().addingTimeInterval(-2 * 60 * 60)
        return taskRegistry.records.first { record in
            let didNotFinish: Bool
            switch record.status {
            case .failed, .interrupted: didNotFinish = true
            default: didNotFinish = false
            }
            return didNotFinish && (record.finishedAt ?? record.startedAt) >= oldestRelevantDate
        }
    }

    private func failureDetail(for record: AgentTaskRecord) -> String {
        switch record.status {
        case .failed(let reason): return reason
        case .interrupted: return "Wisp quit while this was running."
        default: return ""
        }
    }
}

/// Whether the local services Wisp relies on are answering. Only services the
/// current setup actually uses are checked: the local model only when the
/// selected provider is local Ollama, the voice server only when the build uses
/// Chatterbox. Everything here is an HTTP request to `localhost`.
private struct LocalServicesHealth {
    var isLocalModelUnreachable: Bool
    var isVoiceServerUnreachable: Bool

    static let unknown = LocalServicesHealth(isLocalModelUnreachable: false, isVoiceServerUnreachable: false)

    @MainActor
    static func check() async -> LocalServicesHealth {
        let isUsingLocalModel = BuddyChatProviderSelection.current == .localOllama
        let isUsingLocalVoiceServer = AppBundleConfiguration
            .stringValue(forKey: "VoiceTTSProvider")?.lowercased() == "chatterbox"

        async let localModelReachable: Bool = isUsingLocalModel
            ? SystemReadouts.ollamaResidency() != .unreachable
            : true
        async let voiceServerReachable: Bool = isUsingLocalVoiceServer
            ? isServerAnswering(
                baseURLString: AppBundleConfiguration.stringValue(forKey: "ChatterboxTTSServerURL")
                    ?? "http://localhost:8004"
            )
            : true

        return LocalServicesHealth(
            isLocalModelUnreachable: !(await localModelReachable),
            isVoiceServerUnreachable: !(await voiceServerReachable)
        )
    }

    /// Any HTTP response counts as up; only a connection failure is down.
    private static func isServerAnswering(baseURLString: String) async -> Bool {
        guard let serverURL = URL(string: baseURLString) else { return false }
        var healthRequest = URLRequest(url: serverURL)
        healthRequest.timeoutInterval = 3
        do {
            _ = try await URLSession.shared.data(for: healthRequest)
            return true
        } catch {
            return false
        }
    }
}
