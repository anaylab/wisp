//
//  ChatDisplay.swift
//  leanring-buddy
//
//  Which chat the window shows, and how past chats are listed beside it. Pure, so the sidebar, the
//  top bar and the chat itself always agree. Tested by `Tests/ChatFirst`.
//

import Foundation

enum ChatDisplay: Equatable {
    /// An empty page with the ask box: a new chat, or nothing recent to go on with.
    case start
    /// The conversation a question typed now would continue.
    case live(NotchConversationSession)
    /// An earlier one, for reading back.
    case past(NotchConversationSession)

    var session: NotchConversationSession? {
        switch self {
        case .start: return nil
        case .live(let session), .past(let session): return session
        }
    }

    /// How long after its last question a chat still counts as open. The same six hours
    /// `ConversationHistoryCodec` brings back into the model's context after a relaunch.
    static let liveChatMaximumAge: TimeInterval = 6 * 60 * 60

    static func liveSession(
        in sessionsNewestFirst: [NotchConversationSession], boundaries: ConversationBoundaries, now: Date
    ) -> NotchConversationSession? {
        guard let newestSession = sessionsNewestFirst.first,
              !boundaries.hasStart(after: newestSession.lastActivityAt),
              now.timeIntervalSince(newestSession.lastActivityAt) <= liveChatMaximumAge else { return nil }
        return newestSession
    }

    static func resolve(
        isNewChat: Bool,
        openSessionID: UUID?,
        sessionsNewestFirst: [NotchConversationSession],
        boundaries: ConversationBoundaries,
        now: Date
    ) -> ChatDisplay {
        guard !isNewChat else { return .start }
        let live = liveSession(in: sessionsNewestFirst, boundaries: boundaries, now: now)
        if let openSessionID, openSessionID != live?.id,
           let openSession = sessionsNewestFirst.first(where: { $0.id == openSessionID }) {
            return .past(openSession)
        }
        return live.map { .live($0) } ?? .start
    }
}

enum ChatListPeriod: String, CaseIterable {
    case today = "Today"
    case yesterday = "Yesterday"
    case previousWeek = "Previous 7 days"
    case earlier = "Earlier"

    static func period(of date: Date, now: Date, calendar: Calendar = .current) -> ChatListPeriod {
        let startOfToday = calendar.startOfDay(for: now)
        if date >= startOfToday { return .today }
        if let startOfYesterday = calendar.date(byAdding: .day, value: -1, to: startOfToday), date >= startOfYesterday { return .yesterday }
        if let startOfWeek = calendar.date(byAdding: .day, value: -7, to: startOfToday), date >= startOfWeek { return .previousWeek }
        return .earlier
    }

    /// Chats under their headings, newest first, with empty headings left out.
    static func grouped(
        _ sessionsNewestFirst: [NotchConversationSession], now: Date, calendar: Calendar = .current
    ) -> [(period: ChatListPeriod, sessions: [NotchConversationSession])] {
        allCases.compactMap { period in
            let sessions = sessionsNewestFirst.filter { self.period(of: $0.lastActivityAt, now: now, calendar: calendar) == period }
            return sessions.isEmpty ? nil : (period, sessions)
        }
    }
}

extension NotchConversationSession {
    /// Its title on one line, without the "Routine · " kind of label.
    var listTitle: String {
        var shownTitle = title
        for prefix in [AgentTaskRecord.routineRunTitlePrefix, AgentTaskRecord.skillRunTitlePrefix] where shownTitle.hasPrefix(prefix) {
            shownTitle.removeFirst(prefix.count)
        }
        return shownTitle.split(whereSeparator: \.isNewline).joined(separator: " ")
    }
}
