//
//  NotchConversationSessions.swift
//  leanring-buddy
//
//  Groups the exchanges in `AgentTaskRegistry` into conversations for the notch
//  chat's sidebar. Wisp has one ongoing conversation rather than separate
//  threads, but a pause of half an hour or more reads as a new conversation
//  to a person, so that is where the sidebar splits them. The newest session is
//  the live one — follow-ups continue it; older ones are for reading back.
//

import Foundation

struct NotchConversationSession: Identifiable, Equatable {
    /// The first exchange's id, stable while the session grows.
    let id: UUID
    /// Oldest first, the order the thread reads in.
    let exchanges: [AgentTaskRecord]

    var startedAt: Date { exchanges.first?.startedAt ?? .distantPast }
    var lastActivityAt: Date { exchanges.last?.startedAt ?? .distantPast }

    /// What the sidebar calls it: the first thing asked.
    var title: String { exchanges.first?.title ?? "Conversation" }

    /// The sidebar's second line: the latest answer, or its status while running.
    var latestAnswerPreview: String {
        guard let latestExchange = exchanges.last else { return "" }
        switch latestExchange.status {
        case .running, .waitingForApproval:
            return "Working on it…"
        case .failed:
            return "Didn't go through"
        case .cancelled:
            return "Stopped"
        case .interrupted:
            return "Interrupted"
        case .succeeded:
            let answerText = AnswerDisplayText.cleaned(latestExchange.finalText ?? "")
            return answerText.isEmpty ? "Done" : answerText
        }
    }

    static func == (lhs: NotchConversationSession, rhs: NotchConversationSession) -> Bool {
        lhs.id == rhs.id
            && lhs.exchanges.map(\.id) == rhs.exchanges.map(\.id)
            && lhs.exchanges.map(\.status) == rhs.exchanges.map(\.status)
    }
}

/// Where the user themself said one chat ends and another begins, on top of the half-hour rule:
/// "New chat" starts one at once, and a follow-up typed into the open chat keeps it going after a
/// longer pause. Pure; `ConversationBoundaryStore` keeps the live copy.
struct ConversationBoundaries: Codable, Equatable {
    private(set) var starts: [Date] = []
    private(set) var continuations: [Date] = []
    /// More than the chats a sidebar lists, so an old mark is never needed.
    static let maximumMarks = 120

    mutating func markStart(at date: Date) {
        starts = Array((starts + [date]).suffix(Self.maximumMarks))
    }

    mutating func markContinuation(at date: Date) {
        continuations = Array((continuations + [date]).suffix(Self.maximumMarks))
    }

    /// Whether "New chat" was used after `date`.
    func hasStart(after date: Date) -> Bool {
        starts.contains { Self.wholeSecond($0) > Self.wholeSecond(date) }
    }

    func separates(_ earlier: Date, from later: Date) -> Bool {
        if Self.hasMark(in: starts, after: earlier, upTo: later) { return true }
        guard later.timeIntervalSince(earlier) >= NotchConversationSessionGrouper.newConversationGapSeconds else { return false }
        return !Self.hasMark(in: continuations, after: earlier, upTo: later)
    }

    private static func hasMark(in marks: [Date], after earlier: Date, upTo later: Date) -> Bool {
        marks.contains { wholeSecond($0) > wholeSecond(earlier) && wholeSecond($0) <= wholeSecond(later) }
    }

    /// History saves whole seconds, so a mark made just before a question must not end up after it
    /// once the question is read back from disk.
    private static func wholeSecond(_ date: Date) -> TimeInterval {
        date.timeIntervalSince1970.rounded(.down)
    }
}

enum NotchConversationSessionGrouper {
    /// A gap at least this long between exchanges starts a new conversation.
    static let newConversationGapSeconds: TimeInterval = 30 * 60
    /// The most sessions the sidebar lists.
    static let maximumSessions = 40

    /// Sessions newest first. Only the user's conversation counts: dictation
    /// isn't a question and background tasks have their own place in the notch.
    static func sessions(
        from records: [AgentTaskRecord], boundaries: ConversationBoundaries = ConversationBoundaries()
    ) -> [NotchConversationSession] {
        let exchangesOldestFirst = records
            .filter { record in
                record.kind == .interactive
                    && !record.title.hasPrefix(AgentTaskRecord.dictationTitlePrefix)
            }
            .sorted { $0.startedAt < $1.startedAt }

        var sessionsOldestFirst: [[AgentTaskRecord]] = []
        for exchange in exchangesOldestFirst {
            if let previousExchange = sessionsOldestFirst.last?.last,
               !boundaries.separates(previousExchange.startedAt, from: exchange.startedAt) {
                sessionsOldestFirst[sessionsOldestFirst.count - 1].append(exchange)
            } else {
                sessionsOldestFirst.append([exchange])
            }
        }

        return sessionsOldestFirst
            .reversed()
            .prefix(maximumSessions)
            .compactMap { sessionExchanges in
                guard let firstExchange = sessionExchanges.first else { return nil }
                return NotchConversationSession(id: firstExchange.id, exchanges: sessionExchanges)
            }
    }

    /// Sessions containing `searchText` in any question or answer, case- and
    /// diacritic-insensitive. Blank search keeps them all.
    static func sessions(
        _ sessions: [NotchConversationSession],
        matching searchText: String
    ) -> [NotchConversationSession] {
        let trimmedSearchText = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedSearchText.isEmpty else { return sessions }
        return sessions.filter { session in
            session.exchanges.contains { exchange in
                exchange.title.range(of: trimmedSearchText, options: [.caseInsensitive, .diacriticInsensitive]) != nil
                    || (exchange.finalText ?? "").range(of: trimmedSearchText, options: [.caseInsensitive, .diacriticInsensitive]) != nil
            }
        }
    }
}

extension AgentTaskRecord {
    /// The answer as a person should read it, without Wisp's machine tags. An
    /// answer that was only a spoken line shows that line, and dictated text is
    /// the user's own words, so it stays exactly as it was typed.
    var displayedAnswer: String {
        let storedAnswer = (finalText ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.hasPrefix(Self.dictationTitlePrefix) else { return storedAnswer }
        let cleanedAnswer = AnswerDisplayText.cleaned(storedAnswer)
        return cleanedAnswer.isEmpty ? AnswerDisplayText.spokenLine(in: storedAnswer) : cleanedAnswer
    }
}

/// Cleans a stored answer for display. History keeps the model's raw text,
/// which still carries Wisp's machine tags — `[POINT:…]`, `[BOX:…]`,
/// `[SAY:…]`, a trailing `[CARD:{…}]` — that the live notch strips before
/// showing a reply. Only those tags go; other bracketed text is the answer's.
enum AnswerDisplayText {
    /// A card tag is always the reply's last thing and its JSON may contain
    /// brackets, so it is removed through to the end.
    private static let trailingCardTagPattern = #"\[CARD[\s:][\s\S]*$"#
    /// Separator class written `[\s:]`, never `[:\s]` — ICU reads `[:` as the
    /// start of a POSIX class and the pattern silently fails to compile.
    private static let inlineMachineTagPattern = #"\[(?:POINT|BOX|HIGHLIGHT|ARROW|SAY|TOOL)[\s:][^\]]*\]"#

    /// The words inside the answer's first `[SAY: …]` tag, or "" without one.
    static func spokenLine(in storedAnswer: String) -> String {
        guard let tagRange = storedAnswer.range(of: #"\[SAY[\s:][^\]]*\]"#, options: [.regularExpression, .caseInsensitive]) else { return "" }
        return storedAnswer[tagRange].dropFirst("[SAY".count).dropLast()
            .trimmingCharacters(in: CharacterSet(charactersIn: ":").union(.whitespacesAndNewlines))
    }

    static func cleaned(_ storedAnswer: String) -> String {
        var cleanedAnswer = storedAnswer
            .replacingOccurrences(of: trailingCardTagPattern, with: "", options: .regularExpression)
            .replacingOccurrences(of: inlineMachineTagPattern, with: "", options: [.regularExpression, .caseInsensitive])
        cleanedAnswer = cleanedAnswer.replacingOccurrences(of: #"[ \t]{2,}"#, with: " ", options: .regularExpression)
        return cleanedAnswer.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
