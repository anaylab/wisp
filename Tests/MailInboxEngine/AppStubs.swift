//
//  The parts of the app the Inbox engine talks to, faked: Mail, the model, Contacts, the composer.
//  State goes to a temporary folder. Names and signatures follow the real ones.
//

import AppKit
import Foundation

nonisolated enum WispDemoMode {
    static let isOn = false
    static let applicationSupportDirectory = FileManager.default.temporaryDirectory
        .appendingPathComponent("mail-inbox-engine-\(UUID().uuidString)", isDirectory: true)
}

nonisolated enum MailInboxReaderError: LocalizedError, Equatable {
    case mailNotRunning
}

/// Holds a caller until the test lets it go.
@MainActor final class Gate {
    private var waiting: [CheckedContinuation<Void, Never>] = []
    var isClosed = false
    var waitingCount: Int { waiting.count }
    func pass() async { if isClosed { await withCheckedContinuation { waiting.append($0) } } }
    func open() { isClosed = false; let released = waiting; waiting = []; released.forEach { $0.resume() } }
}

@MainActor enum MailInboxReader {
    static let maximumBodiesPerSync = 80
    static var isMailRunning = true
    static var messages: [MailInboxMessage] = []
    static var bodies: [String: MailInboxScriptOutputParser.BodyRecord] = [:]
    static var bodyReadIDs: [[String]] = []
    static let inboxGate = Gate()
    static let bodyGate = Gate()

    static func readInboxMessages(launchesMail: Bool) async throws -> [MailInboxMessage] { await inboxGate.pass(); return messages }
    static func readRecentMessageIDs(launchesMail: Bool) async throws -> Set<String> { Set(messages.map(\.messageID)) }
    static func readBodies(of wanted: [MailInboxMessage]) async throws -> [String: MailInboxScriptOutputParser.BodyRecord] {
        bodyReadIDs.append(wanted.map(\.messageID))
        await bodyGate.pass()
        return bodies.filter { id, _ in wanted.contains { $0.messageID == id } }
    }
    static func readUserAddressSignals() async throws -> (ownAddresses: Set<String>, addressesUserWroteTo: Set<String>) {
        (["me@example.com"], [])
    }
    static func openInMail(messageID: String) {}
}

enum BuddyChatProviderKind { case localOllama }
enum BuddyChatProviderSelection { static let current = BuddyChatProviderKind.localOllama }
struct BuddyChatMessage: Sendable {
    enum Role { case user }
    let role: Role
    let text: String
}
struct ModelRequest: Sendable {
    let systemPrompt: String
    let messages: [BuddyChatMessage]
    let maxOutputTokens: Int
    let temperature: Double
}
struct ModelTurn { let text: String }
@MainActor final class ModelProviderStub {
    static let gate = Gate()
    func completeTurn(_ request: ModelRequest) async throws -> ModelTurn {
        await Self.gate.pass()
        return ModelTurn(text: "Subject: Re: Hello\n\nHi,\n\nYes.\n\nMe")
    }
}
enum ModelProviderFactory { static func make(_ kind: BuddyChatProviderKind) -> ModelProviderStub { ModelProviderStub() } }
@MainActor final class ModelAccessGate {
    static let shared = ModelAccessGate()
    enum Priority { case interactive, background }
    func withAccess<T>(priority: Priority, operation: () async throws -> T) async rethrows -> T { try await operation() }
}

struct ContactCard { let givenName = "", nickname = ""; let emailHandles: [(label: String, value: String)] = [] }
@MainActor final class ContactsDirectory {
    static let shared = ContactsDirectory()
    func meCard(asksForAccess: Bool) async -> ContactCard? { nil }
    func allEmailAddressesIfAuthorized() async -> Set<String> { ["sam@example.com"] }
}
@MainActor final class BrainPreferences { static let shared = BrainPreferences(); let isBrainEnabled = false }
@MainActor final class BrainStore { static let shared = BrainStore(); func promptContext(forRequest: String) -> String? { nil } }
struct CalendarEventStub { let isAllDay = false; let startDate = Date(); let title = "" }
@MainActor final class CalendarDataProvider {
    static let shared = CalendarDataProvider()
    func events(from: Date, to: Date, maximumEventCount: Int) async throws -> [CalendarEventStub] { [] }
}

extension Notification.Name { static let wispEmailSent = Notification.Name("wispEmailSent") }
@MainActor final class EmailComposerModel {
    enum Phase { case writing, ready }
    var draftFields: EmailDraftFields
    var phase: Phase
    var noticeText: String?
    init(draftFields: EmailDraftFields, isWriting: Bool) { self.draftFields = draftFields; phase = isWriting ? .writing : .ready }
    func fillWrittenDraft(subject: String, body: String, toAddressFromScreen: String?) {
        if draftFields.toField.isEmpty, let toAddressFromScreen { draftFields.toField = toAddressFromScreen }
        draftFields.body = body
        noticeText = nil
        phase = .ready
    }
    func showWritingFailure(_ text: String, retry: (() -> Void)?) { noticeText = text; phase = .ready }
}
@MainActor final class EmailComposerWindowController {
    static let shared = EmailComposerWindowController()
    var draftWritingTask: Task<Void, Never>?
    var model: EmailComposerModel?
    @discardableResult func open(with fields: EmailDraftFields, isWriting: Bool) -> EmailComposerModel {
        let opened = EmailComposerModel(draftFields: fields, isWriting: isWriting)
        model = opened
        return opened
    }
}
