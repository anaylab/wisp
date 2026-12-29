//
//  HeldAction.swift
//  leanring-buddy
//
//  An action a job prepared while nobody was there to approve it: the exact input that will run if
//  the user says yes. This file holds the type and its rules (what may wait, how many, how long).
//  `HeldActionStore` keeps them on disk; `HeldActionApprover` runs one after a click.
//

import CryptoKit
import Foundation

enum HeldActionState: String, Codable {
    case waiting
    /// Written to disk before the tool starts. Read back at launch it means Wisp quit midway.
    case running
    /// Wisp can't tell whether it ran. Never run again; the user checks and dismisses it.
    case mayHaveHappened

    /// Said wherever the action is listed. Only `.waiting` can still be answered.
    var statusText: String {
        switch self {
        case .waiting: return "Waiting for your OK"
        case .running: return "Running…"
        case .mayHaveHappened: return "This may have happened"
        }
    }

    /// A state this version doesn't know must never be one that can run.
    init(from decoder: Decoder) throws {
        let rawValue = try? decoder.singleValueContainer().decode(String.self)
        self = rawValue.flatMap(HeldActionState.init(rawValue:)) ?? .mayHaveHappened
    }
}

struct HeldAction: Codable, Identifiable, Equatable {
    let id: UUID
    let automationID: UUID
    let runID: UUID
    let toolName: String
    /// After input preparation, so a message already names the resolved person and number.
    let toolInput: JSONValue
    /// `HeldActionPolicy.fingerprint` of the tool when this was saved.
    let toolFingerprint: String
    let createdAt: Date
    let expiresAt: Date
    var state: HeldActionState
}

/// What is kept once an action is over: how it ended, never the words or the person.
struct HeldActionResult: Codable, Identifiable, Equatable {
    enum Outcome: String, Codable {
        case done, declined, expired
        /// A check before running failed, so nothing ran.
        case refused
        case failed
        case unknown

        init(from decoder: Decoder) throws {
            let rawValue = try? decoder.singleValueContainer().decode(String.self)
            self = rawValue.flatMap(Outcome.init(rawValue:)) ?? .unknown
        }
    }

    let id: UUID
    let automationID: UUID
    let toolName: String
    let outcome: Outcome
    let detail: String?
    let resolvedAt: Date
    /// The user allowed it and it didn't happen, so it stays in Needs you until dismissed.
    var needsLook: Bool
}

enum HeldActionPolicy {
    static let maximumPerRun = 3
    static let maximumInTotal = 10
    static let lifetime: TimeInterval = 24 * 60 * 60
    static let resultRetention: TimeInterval = 30 * 24 * 60 * 60
    static let maximumResults = 100

    /// The only tools that may wait. An exact list of registered names, not a rule about kinds:
    /// a server's own `x__send_imessage`, deletes, payments, commands and clicks never match.
    static let toolNamesThatCanWait: Set<String> = [
        MessagingToolNames.sendIMessage, EditableConfirmationFields.createReminderToolName,
    ]

    static func canWait(toolNamed toolName: String) -> Bool {
        toolNamesThatCanWait.contains(toolName)
    }

    enum Expiry: Equatable {
        case at(Date)
        /// Nothing to approve: the reason goes back to the model.
        case unusable(String)
    }

    /// A day, or sooner when a reminder's own time comes first.
    static func expiry(
        toolName: String, toolInput: JSONValue, now: Date, calendar: Calendar = .current
    ) -> Expiry {
        let latestExpiry = now.addingTimeInterval(lifetime)
        guard toolName == EditableConfirmationFields.createReminderToolName,
              case .object(let arguments) = toolInput else { return .at(latestExpiry) }
        guard case .string(let title)? = arguments["title"],
              !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .unusable("The reminder needs a title.")
        }
        guard case .string(let dueText)? = arguments["due"],
              !dueText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return .at(latestExpiry) }
        guard let dueDate = ReminderDueDateParser.parse(dueText, timeZone: calendar.timeZone) else {
            return .unusable("The due date couldn't be read. Use ISO 8601, like 2026-09-25T15:00.")
        }
        // An all-day reminder is still useful until its day is over.
        let lastUsefulDate = dueDate.includesTimeOfDay
            ? dueDate.date
            : calendar.date(byAdding: .day, value: 1, to: dueDate.date) ?? dueDate.date
        guard lastUsefulDate > now else { return .unusable("That time has already passed.") }
        return .at(min(latestExpiry, lastUsefulDate))
    }

    /// Changes when a tool's name, description, inputs or declared effects change. SHA-256 rather
    /// than `Hasher`, whose values differ on every launch.
    static func fingerprint(of definition: BuddyToolDefinition) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let schemaText = (try? encoder.encode(definition.inputSchema)).map { String(decoding: $0, as: UTF8.self) } ?? ""
        let describedTool = [
            definition.name, definition.description, schemaText, String(describing: definition.metadata),
        ].joined(separator: "\u{1F}")
        return SHA256.hash(data: Data(describedTool.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
