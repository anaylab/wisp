//
//  MeetingPanelController.swift
//  leanring-buddy
//
//  A small floating card at the bottom right of the main screen for the meeting note taker: the
//  offer ("Zoom call · Take notes / Not now") when a call starts, then a recording pill with the
//  timer and one-click Stop, then "Writing notes…" and "Notes ready". Never takes focus, so the
//  call app stays in front.
//

import AppKit
import Combine
import SwiftUI

@MainActor
final class MeetingPanelController {
    static let shared = MeetingPanelController()

    private var panel: ReplyPanel?
    private var cancellables = Set<AnyCancellable>()
    /// A finished meeting shown as "Notes ready" for a few seconds.
    private var readyMeetingID: UUID?
    private var readyHideTask: Task<Void, Never>?
    private var previousStatuses: [UUID: MeetingStatus] = [:]

    private static let panelWidth: CGFloat = 320
    private static let edgeMargin: CGFloat = 16

    private init() {}

    func start() {
        let session = MeetingSession.shared
        Publishers.CombineLatest3(
            MeetingDetectionMonitor.shared.$offer,
            session.$recordingMeetingID,
            session.$meetings.map { meetings in meetings.map { ($0.id, $0.status) } }
        )
        .receive(on: RunLoop.main)
        .sink { [weak self] _, _, statuses in
            self?.noticeFinishedMeetings(statuses)
            self?.refresh()
        }
        .store(in: &cancellables)
    }

    private func noticeFinishedMeetings(_ statuses: [(UUID, MeetingStatus)]) {
        for (meetingID, status) in statuses {
            if previousStatuses[meetingID] == .summarizing, status == .done || status == .failed {
                readyMeetingID = meetingID
                readyHideTask?.cancel()
                readyHideTask = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(12))
                    guard !Task.isCancelled else { return }
                    self?.readyMeetingID = nil
                    self?.refresh()
                }
            }
            previousStatuses[meetingID] = status
        }
    }

    private var hasSomethingToShow: Bool {
        let session = MeetingSession.shared
        return MeetingDetectionMonitor.shared.offer != nil
            || session.recordingMeetingID != nil
            || session.meetings.contains { $0.status == .summarizing }
            || readyMeetingID != nil
    }

    private func refresh() {
        guard hasSomethingToShow else {
            hide()
            return
        }
        if panel == nil { createPanel() }
        guard let panel else { return }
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
        self.panel = nil
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.14
            panel.animator().alphaValue = 0
        }, completionHandler: {
            panel.orderOut(nil)
        })
    }

    fileprivate func openNotes(meetingID: UUID?) {
        MeetingSession.shared.meetingIDToOpen = meetingID
        WispWindowNavigator.open(.meetings)
        if readyMeetingID == meetingID {
            readyMeetingID = nil
            refresh()
        }
    }

    fileprivate var readyMeeting: MeetingRecord? {
        readyMeetingID.flatMap { MeetingSession.shared.meeting(withID: $0) }
    }

    private func createPanel() {
        let rootView = MeetingPanelView(
            controller: self,
            onContentHeight: { [weak self] height in self?.position(height: height) }
        )
        .frame(width: Self.panelWidth)

        let hostingView = NSHostingView(rootView: rootView)
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = .clear

        let newPanel = ReplyPanel(
            contentRect: NSRect(x: 0, y: 0, width: Self.panelWidth, height: 90),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        newPanel.isFloatingPanel = true
        newPanel.level = .floating
        newPanel.isOpaque = false
        newPanel.backgroundColor = .clear
        newPanel.hasShadow = true
        newPanel.hidesOnDeactivate = false
        newPanel.isExcludedFromWindowsMenu = true
        newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        newPanel.contentView = hostingView
        panel = newPanel
        position(height: 90)
    }

    /// Bottom right of the menu bar screen, clear of the Dock.
    private func position(height: CGFloat) {
        guard let panel, let screen = NSScreen.screens.first else { return }
        let visibleFrame = screen.visibleFrame
        let frame = NSRect(
            x: visibleFrame.maxX - Self.panelWidth - Self.edgeMargin,
            y: visibleFrame.minY + Self.edgeMargin,
            width: Self.panelWidth,
            height: max(60, height)
        )
        if panel.frame != frame { panel.setFrame(frame, display: true) }
    }
}

private struct MeetingPanelHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

private struct MeetingPanelView: View {
    let controller: MeetingPanelController
    let onContentHeight: (CGFloat) -> Void

    @ObservedObject private var session = MeetingSession.shared
    @ObservedObject private var monitor = MeetingDetectionMonitor.shared

    var body: some View {
        content
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(WispColor.Island.surface)
            )
            .environment(\.colorScheme, .dark)
            .background(GeometryReader { proxy in
                Color.clear.preference(key: MeetingPanelHeightKey.self, value: proxy.size.height)
            })
            .onPreferenceChange(MeetingPanelHeightKey.self) { onContentHeight($0) }
    }

    @ViewBuilder
    private var content: some View {
        if let recording = session.recordingMeeting {
            recordingContent(recording)
        } else if let offer = monitor.offer {
            offerContent(offer)
        } else if let finishing = session.meetings.first(where: { $0.status == .summarizing }) {
            line(symbol: "text.append", title: "Writing notes…", subtitle: finishing.title) {
                ProgressView().controlSize(.small)
            }
        } else if let ready = controller.readyMeeting {
            line(symbol: ready.status == .done ? "checkmark.circle" : "exclamationmark.circle",
                 title: ready.status == .done ? "Notes ready" : "Notes need another try",
                 subtitle: ready.title) {
                Button("Open") { controller.openNotes(meetingID: ready.id) }
                    .buttonStyle(WispIslandButtonStyle(prominence: .prominent))
                    .pointerCursor()
            }
        }
    }

    private func offerContent(_ offer: MeetingOffer) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "waveform.badge.mic")
                    .font(.title3)
                    .foregroundStyle(WispColor.Island.textPrimary)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Meeting detected")
                        .font(.caption)
                        .foregroundStyle(WispColor.Island.textSecondary)
                    Text(offer.headline)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(WispColor.Island.textPrimary)
                        .lineLimit(1)
                }
            }
            HStack {
                Button("Not now") { monitor.declineOffer() }
                    .buttonStyle(WispIslandButtonStyle(prominence: .subtle))
                    .pointerCursor()
                Spacer()
                Button("Take notes") { monitor.acceptOffer() }
                    .buttonStyle(WispIslandButtonStyle(prominence: .prominent))
                    .pointerCursor()
            }
        }
    }

    private func recordingContent(_ recording: MeetingRecord) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Circle()
                    .fill(Color.red)
                    .frame(width: 9, height: 9)
                VStack(alignment: .leading, spacing: 1) {
                    Text(recording.title)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(WispColor.Island.textPrimary)
                        .lineLimit(1)
                    Text("Taking notes · " + MeetingTranscriptText.clockText(offsetSeconds: session.clockTick.timeIntervalSince(recording.startedAt)))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(WispColor.Island.textSecondary)
                }
                Spacer(minLength: 6)
                Button("Notes") { controller.openNotes(meetingID: recording.id) }
                    .buttonStyle(WispIslandButtonStyle(prominence: .subtle))
                    .pointerCursor()
                Button("Stop") { session.stopMeeting() }
                    .buttonStyle(WispIslandButtonStyle(prominence: .prominent))
                    .pointerCursor()
                    .accessibilityLabel("Stop taking notes")
            }
            if let notice = session.recordingNotice {
                Text(notice)
                    .font(.caption)
                    .foregroundStyle(WispColor.Island.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func line<Trailing: View>(symbol: String, title: String, subtitle: String, @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .foregroundStyle(WispColor.Island.textPrimary)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.callout.weight(.semibold)).foregroundStyle(WispColor.Island.textPrimary)
                Text(subtitle).font(.caption).foregroundStyle(WispColor.Island.textSecondary).lineLimit(1)
            }
            Spacer(minLength: 6)
            trailing()
        }
    }
}
