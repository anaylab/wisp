//
//  ConversationBoundaryStore.swift
//  leanring-buddy
//
//  Remembers when the user pressed "New chat" and when they carried on an open one after a pause
//  (`ConversationBoundaries`), so the window and the notch split the same history the same way and
//  a relaunch doesn't join chats back together. Dates only, no text.
//

import Combine
import Foundation

@MainActor
final class ConversationBoundaryStore: ObservableObject {
    static let shared = ConversationBoundaryStore()

    private static let userDefaultsKey = "wisp.conversationBoundaries"
    private let userDefaults: UserDefaults

    @Published private(set) var boundaries: ConversationBoundaries

    init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
        boundaries = userDefaults.data(forKey: Self.userDefaultsKey)
            .flatMap { try? JSONDecoder().decode(ConversationBoundaries.self, from: $0) } ?? ConversationBoundaries()
    }

    func markStart(at date: Date = Date()) {
        boundaries.markStart(at: date)
        save()
    }

    func markContinuation(at date: Date = Date()) {
        boundaries.markContinuation(at: date)
        save()
    }

    private func save() {
        userDefaults.set(try? JSONEncoder().encode(boundaries), forKey: Self.userDefaultsKey)
    }
}
