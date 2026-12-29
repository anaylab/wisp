//
//  MeetingSession.swift
//  leanring-buddy
//
//  Runs the meeting note taker: starts and stops a recording (never on its own: the user clicks
//  Take notes), feeds ~30 s windows of each side to Parakeet for a live transcript, and on stop
//  writes the summary — decisions, action items, follow-ups — from the user's own notes plus the
//  transcript, then files the meeting in the Brain. Meetings are kept in `meetings.json` (0600);
//  audio is never written anywhere.
//
//  The summary uses the local model by default (`MeetingPreferences.usesChatModel` opts into Wisp's
//  chat model, labelled with where the transcript goes). A long meeting is read part by part first,
//  since the local model has an 8k-token window.
//

import AppKit
import Combine
import Foundation
import os

nonisolated let meetingsLog = Logger(subsystem: "com.gluepixel.wisp", category: "meetings")

@MainActor
final class MeetingPreferences: ObservableObject {
    static let shared = MeetingPreferences()

    private enum Key {
        static let offersWhenMeetingStarts = "wisp.meetings.offersWhenMeetingStarts"
        static let usesChatModel = "wisp.meetings.usesChatModel"
        static let addsToBrain = "wisp.meetings.addsToBrain"
        static let hasSeenRecordingNotice = "wisp.meetings.hasSeenRecordingNotice"
    }

    /// Offer "Take notes" when a call starts. On by default: an offer never records anything.
    @Published var offersWhenMeetingStarts: Bool { didSet { UserDefaults.standard.set(offersWhenMeetingStarts, forKey: Key.offersWhenMeetingStarts) } }
    @Published var usesChatModel: Bool { didSet { UserDefaults.standard.set(usesChatModel, forKey: Key.usesChatModel) } }
    @Published var addsToBrain: Bool { didSet { UserDefaults.standard.set(addsToBrain, forKey: Key.addsToBrain) } }
    var hasSeenRecordingNotice: Bool {
        get { UserDefaults.standard.bool(forKey: Key.hasSeenRecordingNotice) }
        set { UserDefaults.standard.set(newValue, forKey: Key.hasSeenRecordingNotice) }
    }

    private init() {
        UserDefaults.standard.register(defaults: [
            Key.offersWhenMeetingStarts: true,
            Key.usesChatModel: false,
            Key.addsToBrain: true,
        ])
        offersWhenMeetingStarts = UserDefaults.standard.bool(forKey: Key.offersWhenMeetingStarts)
        usesChatModel = UserDefaults.standard.bool(forKey: Key.usesChatModel)
        addsToBrain = UserDefaults.standard.bool(forKey: Key.addsToBrain)
    }

    var modelProviderKind: BuddyChatProviderKind {
        usesChatModel ? BuddyChatProviderSelection.current : .localOllama
    }
}

@MainActor
final class MeetingSession: ObservableObject {
    static let shared = MeetingSession()

    @Published private(set) var meetings: [MeetingRecord] = []
    /// The meeting being recorded now, if any.
    @Published private(set) var recordingMeetingID: UUID?
    /// A problem worth showing beside the recording ("only your side is being heard").
    @Published private(set) var recordingNotice: String?
    /// Ticks once a second while recording, for the timer text.
    @Published private(set) var clockTick = Date()
    /// Set when the page should open a meeting (from the floating panel).
    @Published var meetingIDToOpen: UUID?

    private var microphoneCapture: MeetingMicrophoneCapture?
    private var appAudioCapture: MeetingAppAudioCapture?
    private var channelBuffers: [MeetingChannelBuffer] = []
    private var transcriptionLoopTask: Task<Void, Never>?
    private var clockTimer: Timer?
    /// Windows waiting for Parakeet (it may still be loading when a meeting starts).
    private var pendingWindows: [MeetingChannelBuffer.Window] = []
    private var isDecoding = false
    private var summaryTasks: [UUID: Task<Void, Never>] = [:]

    private static let stateWriteQueue = DispatchQueue(label: "com.wisp.meetings.save", qos: .utility)

    private init() {
        loadState()
    }

    var recordingMeeting: MeetingRecord? {
        recordingMeetingID.flatMap { id in meetings.first { $0.id == id } }
    }

    func meeting(withID id: UUID) -> MeetingRecord? {
        meetings.first { $0.id == id }
    }

    // MARK: Start and stop

    /// Starts recording. Asks once, the first time, whether the user is all right recording (laws
    /// differ; others may need to be told). Returns false when nothing started.
    @discardableResult
    func startMeeting(app: MeetingAppMatch?, event: MeetingCalendarEvent?) -> Bool {
        guard recordingMeetingID == nil else { return false }
        guard confirmRecordingNoticeIfNeeded() else { return false }

        let startedAt = Date()
        let record = MeetingRecord(
            title: MeetingDetector.title(app: app, event: event, startedAt: startedAt),
            startedAt: startedAt,
            calendarEventTitle: event?.title,
            attendeeNames: event?.attendeeNames ?? [],
            appName: app.map { $0.isBrowser ? "Browser" : $0.appName }
        )

        let microphoneBuffer = MeetingChannelBuffer(speaker: .you)
        let appBuffer = MeetingChannelBuffer(speaker: .them)
        let microphone = MeetingMicrophoneCapture(buffer: microphoneBuffer)
        do {
            try microphone.start()
        } catch {
            meetingsLog.error("meeting mic failed: \(error.localizedDescription, privacy: .public)")
            showAlert(title: "Wisp couldn't start the microphone", message: error.localizedDescription)
            return false
        }

        recordingNotice = nil
        let appCapture = MeetingAppAudioCapture(buffer: appBuffer, audioBundleIdentifierPrefix: app?.audioBundleIdentifierPrefix)
        do {
            try appCapture.start()
            appAudioCapture = appCapture
        } catch {
            meetingsLog.error("meeting app audio failed: \(error.localizedDescription, privacy: .public)")
            recordingNotice = "Only your microphone is being heard: \(error.localizedDescription)"
        }

        microphoneCapture = microphone
        channelBuffers = [microphoneBuffer, appBuffer]
        pendingWindows = []
        meetings.insert(record, at: 0)
        recordingMeetingID = record.id
        saveState()

        FluidAudioSpeechModels.shared.preloadSpeechRecognitionModelsInBackground()
        startClock()
        transcriptionLoopTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                self?.collectReadyWindows()
                await self?.decodePendingWindows()
            }
        }
        meetingsLog.notice("meeting started: \(app?.appName ?? "by hand", privacy: .public), whole system tap: \(self.appAudioCapture?.isTappingWholeSystem ?? false)")
        return true
    }

    /// Stops recording, transcribes what's left, then writes the notes.
    func stopMeeting() {
        guard let meetingID = recordingMeetingID else { return }
        microphoneCapture?.stop()
        appAudioCapture?.stop()
        transcriptionLoopTask?.cancel()
        transcriptionLoopTask = nil
        clockTimer?.invalidate()
        clockTimer = nil

        let themSideWasSilent = appAudioCapture != nil && channelBuffers.first { $0.speaker == .them }?.hasHeardAnything == false
        for buffer in channelBuffers {
            while let window = buffer.takeWindowIfReady() { pendingWindows.append(window) }
            if let remainder = buffer.takeRemainder() { pendingWindows.append(remainder) }
        }
        microphoneCapture = nil
        appAudioCapture = nil
        channelBuffers = []
        recordingMeetingID = nil
        recordingNotice = nil

        update(meetingID) { record in
            record.endedAt = Date()
            record.status = .summarizing
            if themSideWasSilent {
                record.failureReason = "Wisp heard nothing from the other side. If macOS asked about recording system audio, allow it in System Settings → Privacy & Security."
            }
        }
        summaryTasks[meetingID] = Task { [weak self] in
            guard let self else { return }
            // Finish the transcript before summarizing it; Parakeet may still be loading.
            // Bounded by a deadline, and it sleeps whenever it could not make progress (a decode
            // already running elsewhere, or Parakeet not loaded): before, a decode in flight made
            // this spin without ever yielding, and the notes never got written.
            let transcriptDeadline = Date().addingTimeInterval(180)
            while (!self.pendingWindows.isEmpty || self.isDecoding) && Date() < transcriptDeadline {
                await self.decodePendingWindows()
                if !self.pendingWindows.isEmpty || self.isDecoding {
                    try? await Task.sleep(for: .milliseconds(500))
                }
            }
            // Whatever could not be decoded in time is dropped; the notes use what was heard.
            self.pendingWindows.removeAll()
            await self.summarize(meetingID: meetingID)
        }
    }

    /// Writes (or rewrites) the notes for a finished meeting.
    func retrySummary(meetingID: UUID) {
        guard summaryTasks[meetingID] == nil else { return }
        update(meetingID) { $0.status = .summarizing; $0.failureReason = nil }
        summaryTasks[meetingID] = Task { [weak self] in await self?.summarize(meetingID: meetingID) }
    }

    func updateNotes(_ notes: String, meetingID: UUID) {
        update(meetingID) { $0.userNotes = notes }
    }

    func rename(_ title: String, meetingID: UUID) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        update(meetingID) { $0.title = trimmed }
    }

    func delete(meetingID: UUID) {
        guard meetingID != recordingMeetingID else { return }
        summaryTasks[meetingID]?.cancel()
        summaryTasks[meetingID] = nil
        meetings.removeAll { $0.id == meetingID }
        saveState()
    }

    /// Adds the chosen action items to the user's default Reminders list. The user's click on a
    /// list of exactly these items is the consent.
    func addToReminders(_ items: [MeetingActionItem], meetingID: UUID) async -> String {
        var added: [String] = []
        var listName = ""
        for item in items {
            do {
                listName = try await RemindersDataProvider.shared.createReminder(
                    title: item.text, dueDate: nil, dueDateIncludesTimeOfDay: false, listName: nil
                )
                added.append(item.text)
            } catch {
                return added.isEmpty ? "Couldn't add to Reminders: \(error.localizedDescription)" : "Added \(added.count), then stopped: \(error.localizedDescription)"
            }
        }
        update(meetingID) { $0.actionItemsSentToReminders += added }
        return "Added \(added.count) to \(listName)."
    }

    // MARK: Transcription

    private func collectReadyWindows() {
        for buffer in channelBuffers {
            while let window = buffer.takeWindowIfReady() { pendingWindows.append(window) }
        }
        // Say so when the other side has been silent for a while; usually a denied permission.
        if let themBuffer = channelBuffers.first(where: { $0.speaker == .them }), appAudioCapture != nil,
           themBuffer.bufferedSeconds > 90, !themBuffer.hasHeardAnything, recordingNotice == nil {
            recordingNotice = "Nothing heard from the other side yet. If macOS asked about recording system audio, allow it in System Settings → Privacy & Security."
        }
    }

    private func decodePendingWindows() async {
        guard !isDecoding, !pendingWindows.isEmpty,
              let engine = FluidAudioSpeechModels.shared.parakeetTranscriptionEngine else { return }
        isDecoding = true
        defer { isDecoding = false }
        while !pendingWindows.isEmpty {
            let window = pendingWindows.removeFirst()
            guard !MeetingAudioWindowPolicy.isSilent(window.samples) else { continue }
            do {
                let text = try await engine.transcribe(
                    monoSamples: window.samples, sampleRate: window.sampleRate,
                    languageCode: nil, vocabularyBoostingTerms: []
                )
                guard MeetingTranscriptText.isMeaningful(text) else { continue }
                let segment = MeetingTranscriptSegment(
                    speaker: window.speaker,
                    startOffsetSeconds: window.startOffsetSeconds,
                    endOffsetSeconds: window.endOffsetSeconds,
                    text: text
                )
                if let meetingID = meetingIDForWindows {
                    update(meetingID) { $0.segments.append(segment) }
                }
            } catch {
                meetingsLog.error("meeting window decode failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// The meeting the queued windows belong to: the one recording, or the newest one finishing.
    private var meetingIDForWindows: UUID? {
        recordingMeetingID ?? meetings.first { $0.status == .summarizing }?.id
    }

    // MARK: Summary

    private func summarize(meetingID: UUID) async {
        defer { summaryTasks[meetingID] = nil }
        guard let meeting = meeting(withID: meetingID) else { return }
        let hasNotes = !meeting.userNotes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        guard !meeting.segments.isEmpty || hasNotes else {
            update(meetingID) { record in
                record.status = .done
                if record.failureReason == nil { record.failureReason = "Nothing was said or written, so there are no notes." }
            }
            return
        }

        let preferences = MeetingPreferences.shared
        let modelProvider = ModelProviderFactory.make(preferences.modelProviderKind)
        do {
            let chunks = MeetingSummaryPrompt.transcriptChunks(meeting.segments)
            var material = chunks.first ?? "(no transcript)"
            var isPartNotes = false
            if chunks.count > 1 {
                var partNotes: [String] = []
                for (index, chunk) in chunks.enumerated() {
                    let request = ModelRequest(
                        systemPrompt: MeetingSummaryPrompt.chunkSystemPrompt,
                        messages: [BuddyChatMessage(role: .user, text: MeetingSummaryPrompt.chunkUserMessage(
                            chunk: chunk, partNumber: index + 1, partCount: chunks.count, meetingTitle: meeting.title))],
                        maxOutputTokens: 500,
                        temperature: 0
                    )
                    let turn = try await completeTurnWithTimeLimit(modelProvider, request)
                    partNotes.append("Part \(index + 1):\n" + turn.text.trimmingCharacters(in: .whitespacesAndNewlines))
                }
                material = partNotes.joined(separator: "\n\n")
                isPartNotes = true
            }
            let request = ModelRequest(
                systemPrompt: MeetingSummaryPrompt.finalSystemPrompt,
                messages: [BuddyChatMessage(role: .user, text: MeetingSummaryPrompt.finalUserMessage(
                    meetingTitle: meeting.title, attendeeNames: meeting.attendeeNames, userNotes: meeting.userNotes,
                    transcriptOrPartNotes: material, isPartNotes: isPartNotes))],
                maxOutputTokens: 900,
                temperature: 0
            )
            let turn = try await completeTurnWithTimeLimit(modelProvider, request)
            guard let summary = MeetingSummaryPrompt.parse(modelReply: turn.text) else {
                meetingsLog.error("meeting summary unreadable: \(turn.text.prefix(300), privacy: .private)")
                update(meetingID) { $0.status = .failed; $0.failureReason = "The model's notes couldn't be read. Try again." }
                return
            }
            update(meetingID) { record in
                record.summary = summary
                record.status = .done
            }
            fileInBrain(meetingID: meetingID)
        } catch {
            update(meetingID) { $0.status = .failed; $0.failureReason = "Couldn't write the notes: \(error.localizedDescription)" }
        }
    }

    private struct SummaryTimedOut: LocalizedError {
        var errorDescription: String? { "The model took too long to answer. Is it running?" }
    }

    /// One background model call that gives up after `timeLimitSeconds`, so a stalled or
    /// unreachable model ends in a failed meeting with Try again instead of "Writing notes…" forever.
    private func completeTurnWithTimeLimit(
        _ modelProvider: any ModelProvider,
        _ request: ModelRequest,
        timeLimitSeconds: Double = 240
    ) async throws -> BuddyChatTurn {
        try await ModelAccessGate.shared.withAccess(priority: .background) {
            try await withThrowingTaskGroup(of: BuddyChatTurn.self) { group in
                group.addTask { try await modelProvider.completeTurn(request) }
                group.addTask {
                    try await Task.sleep(for: .seconds(timeLimitSeconds))
                    throw SummaryTimedOut()
                }
                guard let firstResult = try await group.next() else { throw SummaryTimedOut() }
                group.cancelAll()
                return firstResult
            }
        }
    }

    private func fileInBrain(meetingID: UUID) {
        guard MeetingPreferences.shared.addsToBrain, BrainPreferences.shared.isBrainEnabled,
              let meeting = meeting(withID: meetingID) else { return }
        let proposals = MeetingBrainPage.proposals(for: meeting)
        guard !proposals.isEmpty else { return }
        // From the user's own meeting: may create and append, never replace.
        let result = BrainStore.shared.apply(
            proposals: proposals,
            provenance: BrainEditProvenance(origin: .conversation, label: "meeting: \(meeting.title)", trust: .derivedFromUser)
        )
        if result.changeID != nil {
            update(meetingID) { $0.brainPageTitle = MeetingBrainPage.pageTitle(for: meeting) }
        }
    }

    // MARK: Consent

    private func confirmRecordingNoticeIfNeeded() -> Bool {
        let preferences = MeetingPreferences.shared
        guard !preferences.hasSeenRecordingNotice else { return true }
        let alert = NSAlert()
        alert.messageText = "Before Wisp takes notes"
        alert.informativeText = """
        Wisp records your microphone and the call's sound, and writes a transcript on this Mac. The \
        audio is never saved and nothing is uploaded. No bot joins the call.

        Recording laws differ by place: in many, everyone on the call has to know. Let people know you're taking notes.
        """
        alert.addButton(withTitle: "Take Notes")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return false }
        preferences.hasSeenRecordingNotice = true
        return true
    }

    private func showAlert(title: String, message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        NSApp.activate()
        alert.runModal()
    }

    // MARK: State

    private func startClock() {
        clockTimer?.invalidate()
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.clockTick = Date() }
        }
        RunLoop.main.add(timer, forMode: .common)
        clockTimer = timer
    }

    private func update(_ meetingID: UUID, _ change: (inout MeetingRecord) -> Void) {
        guard let index = meetings.firstIndex(where: { $0.id == meetingID }) else { return }
        change(&meetings[index])
        saveState()
    }

    private struct PersistedState: Codable {
        var meetings: [MeetingRecord]
    }

    static var stateFileURL: URL {
        WispDemoMode.applicationSupportDirectory
            .appendingPathComponent("Wisp", isDirectory: true)
            .appendingPathComponent("meetings.json", isDirectory: false)
    }

    private func loadState() {
        guard let data = try? Data(contentsOf: Self.stateFileURL),
              let state = try? JSONDecoder().decode(PersistedState.self, from: data) else { return }
        meetings = state.meetings.map { record in
            var record = record
            // Wisp quit mid-meeting or mid-summary: keep what was heard and let the user retry.
            if record.status == .recording || record.status == .summarizing {
                record.status = .failed
                record.endedAt = record.endedAt ?? record.segments.last.map { record.startedAt.addingTimeInterval($0.endOffsetSeconds) } ?? record.startedAt
                record.failureReason = "Wisp quit before the notes were written. Try again."
            }
            return record
        }
    }

    private var pendingSaveWorkItem: DispatchWorkItem?

    /// Saves half a second after the last change, so typing notes doesn't rewrite the file on
    /// every keystroke.
    private func saveState() {
        pendingSaveWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.saveStateNow() }
        }
        pendingSaveWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: workItem)
    }

    /// Writes any pending change at once (on quit).
    func flushPendingSave() {
        guard pendingSaveWorkItem != nil || recordingMeetingID != nil else { return }
        pendingSaveWorkItem?.cancel()
        saveStateNow(synchronously: true)
    }

    private func saveStateNow(synchronously: Bool = false) {
        pendingSaveWorkItem = nil
        let state = PersistedState(meetings: Array(meetings.prefix(MeetingLimits.storedMeetingCount)))
        let fileURL = Self.stateFileURL
        guard let data = try? JSONEncoder().encode(state) else { return }
        let write = {
            try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: fileURL, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
        }
        // One serial queue, so saves land in the order they were made; a quit waits for its own.
        if synchronously { Self.stateWriteQueue.sync(execute: write) } else { Self.stateWriteQueue.async(execute: write) }
    }
}
