//
//  PastBuddyChatsPage.swift
//  leanring-buddy
//
//  Every chat the user had with a buddy or a group, to read and copy from. Shown once Buddies are
//  hidden. It only reads the stores, so a chat can't be continued, changed or removed from here.
//

import SwiftUI

struct PastBuddyChat: Identifiable, Equatable {
    struct Message: Identifiable, Equatable {
        let id: String
        /// Nil for the user's own words.
        let speaker: String?
        let text: String
        let date: Date

        /// Answers are markdown, drawn as the buddy chat drew them. The user's words stay as typed.
        var styledText: AttributedString {
            speaker == nil ? AttributedString(text) : BuddyAnswerFormatting.attributedAnswer(text)
        }
    }

    let id: String
    let title: String
    let messages: [Message]

    var lastMessageAt: Date { messages.last?.date ?? .distantPast }
}

enum PastBuddyChats {
    /// Newest first. A chat whose buddy was deleted is kept, as "Deleted buddy".
    static func all(
        exchangesByBuddyID: [UUID: [BuddyThreadExchange]],
        buddyNames: [UUID: String],
        groups: [BuddyGroup],
        messagesByGroupID: [UUID: [BuddyGroupMessage]]
    ) -> [PastBuddyChat] {
        let groupIDs = Set(groups.map(\.id))
        let buddyChats = exchangesByBuddyID.flatMap { buddyID, exchanges -> [PastBuddyChat] in
            let buddyName = buddyNames[buddyID] ?? "Deleted buddy"
            return BuddyThreadPolicy.threadSummaries(from: exchanges).compactMap { thread in
                // A group's exchanges are also in its shared chat, listed below.
                if let threadID = thread.id, groupIDs.contains(threadID) { return nil }
                let messages = BuddyThreadPolicy.exchanges(exchanges, inThread: thread.id).flatMap { exchange in
                    Self.messages(in: exchange, buddyName: buddyName)
                }
                guard !messages.isEmpty else { return nil }
                return PastBuddyChat(
                    id: "\(buddyID)-\(thread.id?.uuidString ?? "main")",
                    title: thread.isMain ? buddyName : "\(buddyName) · \(thread.title)",
                    messages: messages
                )
            }
        }
        let groupChats = groups.compactMap { group -> PastBuddyChat? in
            let messages = (messagesByGroupID[group.id] ?? []).map { message -> PastBuddyChat.Message in
                let speaker: String?
                switch message.author {
                case .user: speaker = nil
                case .buddy(let buddyID): speaker = buddyNames[buddyID] ?? "Deleted buddy"
                case .notice: speaker = "Wisp"
                }
                return PastBuddyChat.Message(
                    id: message.id.uuidString, speaker: speaker,
                    text: speaker == nil ? message.text : AnswerDisplayText.cleaned(message.text), date: message.createdAt
                )
            }
            return messages.isEmpty ? nil : PastBuddyChat(id: "group-\(group.id)", title: group.name, messages: messages)
        }
        return (buddyChats + groupChats).sorted {
            $0.lastMessageAt == $1.lastMessageAt ? $0.id < $1.id : $0.lastMessageAt > $1.lastMessageAt
        }
    }

    private static func messages(in exchange: BuddyThreadExchange, buddyName: String) -> [PastBuddyChat.Message] {
        var askedText = exchange.userText
        if let addedTexts = exchange.addedTexts, !addedTexts.isEmpty { askedText += "\n\n" + addedTexts.joined(separator: "\n") }
        if let fileNames = exchange.attachmentNames, !fileNames.isEmpty { askedText += "\n\nFiles: " + fileNames.joined(separator: ", ") }
        let answer = AnswerDisplayText.cleaned(exchange.answerText ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return [
            PastBuddyChat.Message(
                id: "\(exchange.taskID)-asked",
                speaker: exchange.origin == .delegated ? exchange.requesterName ?? "Another buddy" : nil,
                text: askedText, date: exchange.startedAt
            ),
            PastBuddyChat.Message(
                id: "\(exchange.taskID)-answered", speaker: buddyName,
                text: answer.isEmpty ? "No answer." : answer, date: exchange.startedAt
            ),
        ]
    }

    @MainActor static var saved: [PastBuddyChat] {
        all(
            exchangesByBuddyID: BuddyThreadStore.shared.exchangesByBuddyID,
            buddyNames: Dictionary(BuddyStore.shared.buddies.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first }),
            groups: BuddyGroupStore.shared.orderedGroups(includingArchived: true),
            messagesByGroupID: BuddyGroupStore.shared.messagesByGroupID
        )
    }
}

struct PastBuddyChatsPage: View {
    @State private var chats: [PastBuddyChat] = []
    @State private var openChatID: String?

    private var openChat: PastBuddyChat? { chats.first { $0.id == openChatID } ?? chats.first }

    var body: some View {
        Group {
            if let openChat {
                HStack(spacing: 0) {
                    chatList(openChatID: openChat.id)
                    Divider().opacity(0.6)
                    transcript(of: openChat).id(openChat.id)
                }
            } else {
                Text("No past chats")
                    .font(WispFont.body)
                    .foregroundStyle(WispColor.textSecondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(WispColor.windowBackground)
        .onAppear { chats = PastBuddyChats.saved }
    }

    private func chatList(openChatID: String) -> some View {
        ScrollView {
            LazyVStack(spacing: 2) {
                ForEach(chats) { chat in
                    let isOpen = chat.id == openChatID
                    Button { self.openChatID = chat.id } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(chat.title)
                                .font(WispFont.bodyMedium)
                                .foregroundStyle(WispColor.textPrimary)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                            Text(chat.lastMessageAt.formatted(date: .abbreviated, time: .omitted))
                                .font(WispFont.caption)
                                .foregroundStyle(WispColor.textTertiary)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(isOpen ? WispColor.textPrimary.opacity(0.08) : .clear))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .pointerCursor()
                    .accessibilityAddTraits(isOpen ? .isSelected : [])
                }
            }
            .padding(10)
        }
        .frame(width: 210)
    }

    private func transcript(of chat: PastBuddyChat) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                ForEach(chat.messages) { message in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(message.speaker ?? "You").font(WispFont.caption.weight(.semibold))
                            Text(message.date.formatted(date: .abbreviated, time: .shortened)).font(WispFont.caption)
                        }
                        .foregroundStyle(WispColor.textTertiary)
                        Text(message.styledText)
                            .font(WispFont.body)
                            .foregroundStyle(message.speaker == nil ? WispColor.textSecondary : WispColor.textPrimary)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(24)
            .frame(maxWidth: 700, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.bottom)
        // A short chat starts at the top.
        .defaultScrollAnchor(.top, for: .alignment)
    }
}
