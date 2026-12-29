//
//  MorningBriefing.swift
//  leanring-buddy
//
//  The day's suggestions: the first time the user is at the Mac each day, a few things Wisp can do
//  are listed under "Suggested" on the main page. A row runs with one click; Dismiss clears them
//  until tomorrow. Nothing drops out of the notch for them.
//
//  Built with no model call: today's meetings and due reminders (only when that access was already
//  given, this never prompts), then the user's favourite and recently used routines. The one
//  exception is `BrainMorningSuggestions`, which quotes the user's notes.
//
//  It waits while `QuietModeMonitor` says the user is on a call, and can be turned off in
//  Settings → Agent (`AnnouncementPreferences`).
//

import AppKit
import Combine
import CoreGraphics
import EventKit
import Foundation

/// One thing the banner offers to do.
struct MorningSuggestion: Identifiable, Equatable {
    enum Action: Equatable {
        /// Run a saved routine (its instruction goes through the normal turn).
        case runRoutine(routineID: UUID)
        /// Ask Wisp a question, exactly as if the user had typed it.
        case askQuestion(String)
        /// Ask macOS for Calendar access, then rebuild the briefing with today's meetings.
        case connectCalendar
    }

    let id: String
    let title: String
    let symbolName: String
    let action: Action
}

/// Builds the day's suggestions from what Wisp knows it can do. Pure, so the
/// ordering and caps are testable.
enum MorningSuggestionBuilder {
    /// The most suggestions offered in one morning.
    static let maximumSuggestions = 7
    /// A routine not pinned to the notch is suggested only if it was used this
    /// recently — otherwise it's just clutter from a routine the user forgot.
    static let recentRoutineUseWindowSeconds: TimeInterval = 14 * 24 * 60 * 60

    static func buildSuggestions(
        routines: [WispRoutine],
        remainingMeetingCountToday: Int?,
        hasRemindersAccess: Bool,
        canOfferCalendarConnection: Bool = false,
        now: Date
    ) -> [MorningSuggestion] {
        var suggestions: [MorningSuggestion] = []

        // The briefing itself never prompts for access, so when Calendar hasn't
        // been decided yet it offers a row; the user's click is what asks.
        if canOfferCalendarConnection {
            suggestions.append(MorningSuggestion(
                id: "calendar-connect",
                title: "Connect your calendar",
                symbolName: "calendar.badge.plus",
                action: .connectCalendar
            ))
        }

        // nil means no Calendar access, 0 means a clear day — neither is worth offering.
        if let remainingMeetingCountToday, remainingMeetingCountToday > 0 {
            let meetingsPhrase = remainingMeetingCountToday == 1
                ? "today's meeting"
                : "today's \(remainingMeetingCountToday) meetings"
            suggestions.append(MorningSuggestion(
                id: "calendar-today",
                title: "Go over \(meetingsPhrase)",
                symbolName: "calendar",
                action: .askQuestion("What's on my calendar today?")
            ))
        }

        if hasRemindersAccess {
            suggestions.append(MorningSuggestion(
                id: "reminders-today",
                title: "Check what's due today",
                symbolName: "checklist",
                action: .askQuestion("What reminders are due today?")
            ))
        }

        let recentUseCutoffDate = now.addingTimeInterval(-recentRoutineUseWindowSeconds)
        let suggestedRoutines = routines
            .filter { routine in
                if routine.isPinnedInNotch { return true }
                guard let lastRunAt = routine.lastRunAt else { return false }
                return lastRunAt >= recentUseCutoffDate
            }
            .sorted { firstRoutine, secondRoutine in
                // Pinned first, then most recently used.
                if firstRoutine.isPinnedInNotch != secondRoutine.isPinnedInNotch {
                    return firstRoutine.isPinnedInNotch
                }
                return (firstRoutine.lastRunAt ?? .distantPast) > (secondRoutine.lastRunAt ?? .distantPast)
            }
        for routine in suggestedRoutines {
            suggestions.append(MorningSuggestion(
                id: "routine-\(routine.id.uuidString)",
                title: routine.name,
                symbolName: routine.symbolName,
                action: .runRoutine(routineID: routine.id)
            ))
        }

        return Array(suggestions.prefix(maximumSuggestions))
    }
}

/// When the suggestions are made: once per calendar day, during the day, only
/// once the user is actually at the Mac (so it isn't waiting, stale, on an
/// empty room at 6am).
enum MorningBriefingSchedule {
    static let earliestPresentationHour = 5
    /// After this the day's suggestions would arrive too late to be useful.
    static let latestPresentationHour = 17
    /// The user counts as present if they touched the keyboard or mouse this recently.
    static let maximumIdleSecondsToCountAsPresent: TimeInterval = 120

    /// "2026-09-25" — which day a presentation belongs to, in local time.
    static func dayKey(for date: Date, calendar: Calendar) -> String {
        let dateComponents = calendar.dateComponents([.year, .month, .day], from: date)
        return String(
            format: "%04d-%02d-%02d",
            dateComponents.year ?? 0,
            dateComponents.month ?? 0,
            dateComponents.day ?? 0
        )
    }

    static func shouldPresent(
        now: Date,
        calendar: Calendar,
        lastPresentedDayKey: String?,
        secondsSinceLastUserInput: TimeInterval
    ) -> Bool {
        guard lastPresentedDayKey != dayKey(for: now, calendar: calendar) else { return false }
        let hour = calendar.component(.hour, from: now)
        guard hour >= earliestPresentationHour, hour < latestPresentationHour else { return false }
        return secondsSinceLastUserInput <= maximumIdleSecondsToCountAsPresent
    }
}

/// Decides when to present the briefing and holds the day's pending suggestions.
@MainActor
final class MorningBriefingController: ObservableObject {
    static let shared = MorningBriefingController()

    private static let lastPresentedDayUserDefaultsKey = "wisp.morningBriefing.lastPresentedDay"
    private static let checkIntervalSeconds: TimeInterval = 60

    /// The suggestions not yet run or dismissed today. Empty when there is no
    /// briefing to show.
    @Published private(set) var pendingSuggestions: [MorningSuggestion] = []

    private var checkTimer: Timer?
    private var isBuildingBriefing = false

    private init() {}

    /// Starts the once-a-minute check. Safe to call more than once.
    func start() {
        // None in demo mode: it would build suggestions from the real calendar.
        guard checkTimer == nil, !WispDemoMode.isOn else { return }
        let timer = Timer(timeInterval: Self.checkIntervalSeconds, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.buildIfDue()
            }
        }
        timer.tolerance = 10
        RunLoop.main.add(timer, forMode: .common)
        checkTimer = timer

        buildIfDue()
    }

    /// Settings' "Show now": makes today's suggestions again, ignoring the once-a-day schedule (but
    /// not the on/off switch).
    func buildNow() {
        Task { await buildSuggestions() }
    }

    func dismiss() {
        pendingSuggestions = []
    }

    /// Takes a suggestion off the list as it runs.
    func remove(_ suggestion: MorningSuggestion) {
        pendingSuggestions.removeAll { $0.id == suggestion.id }
    }

    /// The user's click is what asks macOS for Calendar access; the list is then made again with
    /// today's meetings.
    func connectCalendar(_ suggestion: MorningSuggestion) {
        remove(suggestion)
        Task {
            _ = try? await CalendarDataProvider.shared.snapshot()
            buildNow()
        }
    }

    private func buildIfDue() {
        guard !QuietModeMonitor.shared.isQuiet else { return }

        guard AnnouncementPreferences.shared.areMorningSuggestionsEnabled,
              !isBuildingBriefing else { return }

        let secondsSinceLastUserInput = CGEventSource.secondsSinceLastEventType(
            .combinedSessionState,
            // kCGAnyInputEventType: any keyboard, mouse or trackpad event.
            eventType: CGEventType(rawValue: ~0)!
        )
        guard MorningBriefingSchedule.shouldPresent(
            now: Date(),
            calendar: .current,
            lastPresentedDayKey: UserDefaults.standard.string(forKey: Self.lastPresentedDayUserDefaultsKey),
            secondsSinceLastUserInput: secondsSinceLastUserInput
        ) else { return }

        Task { await buildSuggestions() }
    }

    /// Evidence-checked follow-ups from the Brain pages updated this week (see
    /// `BrainMorningSuggestions`). Empty when the Brain or the feature is off, there is too
    /// little material, the model is unreachable, or it takes longer than the time limit.
    private func recentNotesSuggestions(now: Date) async -> [MorningSuggestion] {
        guard BrainMorningSuggestions.isEnabled, BrainPreferences.shared.isBrainEnabled else { return [] }
        let material = BrainMorningSuggestions.material(pages: BrainStore.shared.pages, now: now)
        guard material.count >= BrainMorningSuggestions.minimumMaterialCharacters else { return [] }

        let candidates: [BrainSuggestionCandidate] = await withTaskGroup(of: [BrainSuggestionCandidate]?.self) { group in
            group.addTask { try? await BrainMorningSuggestions.judge(material: material) }
            group.addTask {
                try? await Task.sleep(for: .seconds(30))
                return nil
            }
            let firstFinished = await group.next() ?? nil
            group.cancelAll()
            return firstFinished ?? []
        }
        return candidates.map(BrainMorningSuggestions.suggestionRow(for:))
    }

    private func buildSuggestions() async {
        guard AnnouncementPreferences.shared.areMorningSuggestionsEnabled,
              !isBuildingBriefing else { return }
        isBuildingBriefing = true
        defer { isBuildingBriefing = false }

        let now = Date()
        // Marked before building so a slow calendar read can't lead to a second
        // presentation, and so a day with nothing to suggest isn't re-checked
        // every minute.
        UserDefaults.standard.set(
            MorningBriefingSchedule.dayKey(for: now, calendar: .current),
            forKey: Self.lastPresentedDayUserDefaultsKey
        )

        let remainingMeetingCountToday = await CalendarDataProvider.shared
            .remainingTimedEventCountTodayIfAuthorized(now: now)
        let hasRemindersAccess = EKEventStore.authorizationStatus(for: .reminder) == .fullAccess
        let suggestions = MorningSuggestionBuilder.buildSuggestions(
            routines: RoutineStore.shared.routines,
            remainingMeetingCountToday: remainingMeetingCountToday,
            hasRemindersAccess: hasRemindersAccess,
            canOfferCalendarConnection: EKEventStore.authorizationStatus(for: .event) == .notDetermined,
            now: now
        )
        // Follow-ups from the user's recent notes go after the calendar and reminder rows and
        // before the routines. A slow or failed model call simply adds nothing.
        let brainSuggestions = await recentNotesSuggestions(now: now)
        let routineSuggestions = suggestions.filter { $0.id.hasPrefix("routine-") }
        let otherSuggestions = suggestions.filter { !$0.id.hasPrefix("routine-") }
        let combinedSuggestions = Array(
            (otherSuggestions + brainSuggestions + routineSuggestions).prefix(MorningSuggestionBuilder.maximumSuggestions)
        )
        pendingSuggestions = combinedSuggestions
    }
}
