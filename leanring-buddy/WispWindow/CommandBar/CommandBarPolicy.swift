//
//  CommandBarPolicy.swift
//  leanring-buddy
//
//  What the ⌘K bar lists for what was typed, and in what order. One bar both finds and asks, so the
//  rule that matters is which of the two Return does: words that name something open it, a question
//  is asked. The other choice is always in the list too. Pure; tested by `Tests/ChatFirst`.
//

import Foundation

struct CommandBarItem: Identifiable, Equatable {
    enum Kind: Int, Comparable {
        case ask, action, page, job, routine, chat

        static func < (lhs: Kind, rhs: Kind) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    let id: String
    let kind: Kind
    let title: String
    var detail = ""
    var symbolName = ""
    /// Other words that should find it ("dark mode" for General).
    var keywords: [String] = []
    /// Longer text searched last (a chat's questions and answers).
    var searchText = ""
    /// Listed before anything is typed.
    var isSuggested = false
}

enum CommandBarPolicy {
    static let askItemID = "ask"
    static let maximumResults = 9
    /// Chats match on their whole text, so without a cap they would crowd out everything else.
    static let maximumChats = 4

    static func results(for query: String, in items: [CommandBarItem]) -> [CommandBarItem] {
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedQuery.isEmpty else { return items.filter(\.isSuggested) }

        var chatCount = 0
        let matches = items.enumerated()
            .compactMap { offset, item in score(of: item, for: trimmedQuery).map { (item: item, score: $0, offset: offset) } }
            .sorted { ($1.score, $0.item.kind, $0.offset) < ($0.score, $1.item.kind, $1.offset) }
            .filter { match in
                guard match.item.kind == .chat else { return true }
                chatCount += 1
                return chatCount <= maximumChats
            }
        let found = matches.prefix(maximumResults - 1).map(\.item)
        let ask = CommandBarItem(id: askItemID, kind: .ask, title: trimmedQuery, detail: "Ask Wisp", symbolName: "bubble.left")

        // A name typed in full, or its start, always opens the thing itself.
        let namesSomething = (matches.first?.score ?? 0) >= Score.titlePrefix
        return !namesSomething && (found.isEmpty || readsAsQuestion(trimmedQuery)) ? [ask] + found : found + [ask]
    }

    private enum Score {
        static let exactTitle = 100, titlePrefix = 80, wordPrefix = 60, allWords = 40, body = 10
    }

    private static func score(of item: CommandBarItem, for query: String) -> Int? {
        let foldedQuery = folded(query), title = folded(item.title)
        if title == foldedQuery { return Score.exactTitle }
        if title.hasPrefix(foldedQuery) { return Score.titlePrefix }
        if words(title).contains(where: { $0.hasPrefix(foldedQuery) }) { return Score.wordPrefix }
        let itemWords = words(title) + item.keywords.flatMap { words(folded($0)) }
        if words(foldedQuery).allSatisfy({ queryWord in itemWords.contains { $0.hasPrefix(queryWord) } }) { return Score.allWords }
        // One letter is in every chat.
        if foldedQuery.count >= 3, folded(item.searchText).contains(foldedQuery) { return Score.body }
        return nil
    }

    static func readsAsQuestion(_ query: String) -> Bool {
        if query.hasSuffix("?") { return true }
        let queryWords = words(folded(query))
        if queryWords.count >= 5 { return true }
        guard queryWords.count >= 2, let firstWord = queryWords.first else { return false }
        return questionOpeners.contains(firstWord)
    }

    private static let questionOpeners: Set<String> = [
        "what", "whats", "why", "how", "who", "when", "where", "which", "can", "could", "should", "would", "is", "are", "do", "does",
        "explain", "summarize", "summarise", "tell", "write", "draft", "remind", "translate", "text", "email", "find",
    ]

    private static func folded(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    private static func words(_ text: String) -> [String] {
        text.replacingOccurrences(of: "'", with: "").split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }
}
