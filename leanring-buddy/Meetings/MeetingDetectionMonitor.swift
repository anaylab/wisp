//
//  MeetingDetectionMonitor.swift
//  leanring-buddy
//
//  Notices a meeting starting and offers to take notes; never records on its own. Every 5 s it
//  reads which processes are capturing the microphone (the same Core Audio read as quiet mode) and,
//  with Calendar access already given, the events around now with their attendees. Two readings in
//  a row are needed before an offer, so a moment of mic use doesn't pop one up. A recording started
//  from a detected app stops itself once that app has left the microphone for 90 s.
//

import Combine
import EventKit
import Foundation
import os

/// What the floating panel offers.
struct MeetingOffer: Equatable {
    var app: MeetingAppMatch?
    var event: MeetingCalendarEvent?
    var key: String

    var headline: String {
        if let event { return event.title }
        return app.map { $0.isBrowser ? "A call in your browser" : "\($0.appName) call" } ?? "Meeting"
    }
}

@MainActor
final class MeetingDetectionMonitor: ObservableObject {
    static let shared = MeetingDetectionMonitor()

    @Published private(set) var offer: MeetingOffer?

    private static let pollIntervalSeconds: TimeInterval = 5
    private static let callEndedStopSeconds: TimeInterval = 90

    private var pollTimer: Timer?
    private let eventStore = EKEventStore()
    private var cachedEvents: [MeetingCalendarEvent] = []
    private var eventsReadAt: Date = .distantPast
    /// Offers the user answered (taken or declined); cleared once the call is over.
    private var answeredOfferKeys: Set<String> = []
    private var previousReadingMatch: MeetingAppMatch?
    /// The app a running recording was started for, and when it was last seen on the microphone.
    private var recordingApp: MeetingAppMatch?
    private var recordingAppLastSeenAt: Date?

    private init() {}

    func start() {
        guard pollTimer == nil, !WispDemoMode.isOn else { return }
        let timer = Timer(timeInterval: Self.pollIntervalSeconds, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }

    /// The user clicked Take notes.
    func acceptOffer() {
        guard let offer else { return }
        answeredOfferKeys.insert(offer.key)
        self.offer = nil
        if MeetingSession.shared.startMeeting(app: offer.app, event: offer.event) {
            recordingApp = offer.app
            recordingAppLastSeenAt = Date()
        }
    }

    func declineOffer() {
        guard let offer else { return }
        answeredOfferKeys.insert(offer.key)
        self.offer = nil
    }

    /// Notes started by hand, with whatever is happening now attached.
    func startNotesByHand() {
        offer.map { answeredOfferKeys.insert($0.key) }
        let now = Date()
        let app = currentMeetingApp(now: now)
        let event = MeetingDetector.matchingEvent(in: eventsNearNow(now: now), now: now)
        offer = nil
        if MeetingSession.shared.startMeeting(app: app, event: event) {
            recordingApp = app
            recordingAppLastSeenAt = Date()
        }
    }

    private func poll() {
        let now = Date()
        let session = MeetingSession.shared
        let currentApp = currentMeetingApp(now: now)

        if session.recordingMeetingID != nil {
            offer = nil
            if let recordingApp {
                if currentApp?.appName == recordingApp.appName {
                    recordingAppLastSeenAt = now
                } else if let lastSeen = recordingAppLastSeenAt, now.timeIntervalSince(lastSeen) > Self.callEndedStopSeconds {
                    meetingsLog.notice("meeting app left the microphone; stopping")
                    self.recordingApp = nil
                    session.stopMeeting()
                }
            }
            return
        }
        recordingApp = nil

        guard MeetingPreferences.shared.offersWhenMeetingStarts else {
            offer = nil
            return
        }
        let events = eventsNearNow(now: now)
        // Two readings in a row before an app counts.
        let confirmedApp = (currentApp != nil && currentApp == previousReadingMatch) ? currentApp : nil
        previousReadingMatch = currentApp
        if currentApp == nil {
            // The call is over: an app's next call may be offered again.
            answeredOfferKeys = answeredOfferKeys.filter { !$0.hasPrefix("app|") }
        }

        var candidate: MeetingOffer?
        if let confirmedApp {
            let event = MeetingDetector.matchingEvent(in: events, now: now)
            candidate = MeetingOffer(app: confirmedApp, event: event, key: MeetingDetector.offerKey(app: confirmedApp, event: event))
        } else if let event = MeetingDetector.eventStartingNow(in: events, now: now) {
            candidate = MeetingOffer(app: nil, event: event, key: MeetingDetector.offerKey(app: nil, event: event))
        }
        if let offerKey = candidate?.key, answeredOfferKeys.contains(offerKey) { candidate = nil }
        if candidate != offer { offer = candidate }
    }

    private func currentMeetingApp(now: Date) -> MeetingAppMatch? {
        let ownProcessIdentifier = ProcessInfo.processInfo.processIdentifier
        let capturingBundleIdentifiers = QuietModeDetection.processesCapturingAudioInput()
            .filter { $0.processIdentifier != ownProcessIdentifier }
            .map(\.bundleIdentifier)
        return MeetingDetector.meetingApp(
            amongMicrophoneCapturingBundleIdentifiers: capturingBundleIdentifiers,
            eventsNearNow: eventsNearNow(now: now),
            now: now
        )
    }

    /// Timed events from 30 minutes ago to 30 minutes ahead, with attendees, re-read once a minute.
    /// Only with Calendar access already given; never asks.
    private func eventsNearNow(now: Date) -> [MeetingCalendarEvent] {
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else { return [] }
        guard now.timeIntervalSince(eventsReadAt) > 60 else { return cachedEvents }
        eventsReadAt = now
        let predicate = eventStore.predicateForEvents(
            withStart: now.addingTimeInterval(-30 * 60), end: now.addingTimeInterval(30 * 60), calendars: nil
        )
        cachedEvents = eventStore.events(matching: predicate)
            .filter { !$0.isAllDay }
            .map { event in
                MeetingCalendarEvent(
                    title: event.title ?? "",
                    startDate: event.startDate,
                    endDate: event.endDate,
                    attendeeNames: Self.attendeeNames(of: event)
                )
            }
        return cachedEvents
    }

    /// Other people invited (not the user, not rooms), by name or else email address.
    private static func attendeeNames(of event: EKEvent) -> [String] {
        (event.attendees ?? []).compactMap { participant in
            guard !participant.isCurrentUser,
                  participant.participantType == .person || participant.participantType == .unknown else { return nil }
            if let name = participant.name?.trimmingCharacters(in: .whitespaces), !name.isEmpty, !name.contains("@") {
                return name
            }
            let address = participant.url.absoluteString.replacingOccurrences(of: "mailto:", with: "")
            return address.isEmpty ? nil : address
        }
    }
}
