//
//  AutomationDisplayText.swift
//  leanring-buddy
//
//  Plain-words descriptions of an automation's parts, shared by every automations view so the
//  list, the chips, the run history and the Today tile all say the same thing the same way.
//  Strings only, no SwiftUI, so nothing here can drift into view logic.
//

import Foundation

nonisolated enum AutomationDisplayText {

    // MARK: - Trigger

    static func triggerSummary(_ trigger: AutomationTrigger) -> String {
        switch trigger {
        case .schedule(let schedule):
            return schedule.summary(calendar: .current)
        case .event(let event):
            return eventSummary(event)
        case .manual:
            return "When I run it"
        }
    }

    static func eventSummary(_ event: AutomationEvent) -> String {
        switch event {
        case .newCanvasItem:
            return "When a new Canvas item shows up"
        case .meetingStarting(let minutesBefore):
            return minutesBefore == 1 ? "1 minute before a meeting" : "\(minutesBefore) minutes before a meeting"
        case .screenTextAppears(let text):
            let trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmedText.isEmpty ? "When some text shows on screen" : "When “\(trimmedText)” shows on screen"
        case .fileDropped(let folderPath):
            let folderName = (folderPath as NSString).lastPathComponent
            return folderName.isEmpty ? "When a file lands in a folder" : "When a file lands in \(folderName)"
        }
    }

    // MARK: - Source

    static func sourceSummary(_ source: AutomationSource) -> String {
        switch source {
        case .nothing:
            return "Nothing extra"
        case .todaysCalendar:
            return "Today's calendar"
        case .canvasDeadlines(let withinDays):
            return withinDays == 1 ? "Canvas, next day" : "Canvas, next \(withinDays) days"
        case .reminders(let listName):
            let trimmedName = listName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return trimmedName.isEmpty ? "Reminders" : "Reminders: \(trimmedName)"
        case .clipboard:
            return "Clipboard"
        case .screenText:
            return "Text on screen"
        case .folderFiles(let path):
            let folderName = (path as NSString).lastPathComponent
            return folderName.isEmpty ? "Files in a folder" : "Files in \(folderName)"
        }
    }

    static func sourceSymbolName(_ source: AutomationSource) -> String {
        switch source {
        case .nothing: return "circle.dashed"
        case .todaysCalendar: return "calendar"
        case .canvasDeadlines: return "graduationcap"
        case .reminders: return "checklist"
        case .clipboard: return "doc.on.clipboard"
        case .screenText: return "text.viewfinder"
        case .folderFiles: return "folder"
        }
    }

    // MARK: - Action

    /// "Claude Haiku 4.5", or "Same as Wisp · Local (Ollama)".
    @MainActor
    static func modelSummary(_ settings: ResolvedAutomationSettings) -> String {
        if settings.modelProblem != nil { return "Not available" }
        return settings.modelChoice?.displayName ?? "Same as Wisp · \(BuddyChatProviderSelection.current.displayName)"
    }

    static func approvalLevelTitle(_ level: AutomationApprovalLevel) -> String {
        level == .readOnly ? "Only read" : "Ask me"
    }

    @MainActor static func heldActionTitle(toolName: String) -> String {
        toolName == MessagingToolNames.sendIMessage ? "Text message" : "Reminder"
    }

    @MainActor static func heldActionResultText(_ result: HeldActionResult) -> String {
        switch result.outcome {
        case .done: return result.toolName == MessagingToolNames.sendIMessage ? "Sent" : "Added"
        case .declined: return "You said no"
        case .expired: return "Expired before you answered"
        case .refused: return ["Not done", result.detail].compactMap { $0 }.joined(separator: ". ")
        case .failed:
            let failureText = ["Didn't work", result.detail].compactMap { $0 }.joined(separator: ": ")
            // Messages can time out after it has already sent.
            return result.toolName == MessagingToolNames.sendIMessage ? failureText + " Check Messages before trying again." : failureText
        case .unknown: return "May have happened"
        }
    }

    /// "5 min ago · Text message: Sent".
    @MainActor static func answeredApprovalLine(_ result: HeldActionResult) -> String {
        "\(agoText(result.resolvedAt)) · \(heldActionTitle(toolName: result.toolName)): \(heldActionResultText(result))"
    }

    /// What the job does: the user's own instruction, or a plain description of a built-in one.
    static func actionDetail(_ action: AutomationAction) -> String {
        switch action {
        case .syncCanvas: return "Checks your Canvas feed and keeps the Wisp calendar in step. No model involved."
        case .buildDailyChecklist: return "Builds today's tick-off list in Reminders. No model involved."
        case .proposeStudyBlocks: return "Finds free time for study blocks and asks before booking any."
        case .replayLearnedShortcut: return "Replays a shortcut you saved, with the values it was saved with. No model involved."
        case .askBuddy(let instruction): return instruction
        }
    }

    // MARK: - Outputs

    static func outputTitle(_ output: AutomationOutput) -> String {
        switch output {
        case .notchCard: return "Notch card"
        case .remindersChecklist(let listTitle):
            let trimmedTitle = listTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmedTitle.isEmpty ? "Reminders" : "Reminders: \(trimmedTitle)"
        case .calendarBlock: return "Calendar block"
        case .notification: return "Notification"
        case .buddyThreadMessage: return "Buddy's thread"
        case .spokenLine: return "Spoken line"
        }
    }

    /// A buddy's chat isn't a place while Buddies are hidden.
    private static func shown(_ outputs: [AutomationOutput]) -> [AutomationOutput] {
        WispBuddiesPreference.isHiddenNow ? outputs.filter { $0 != .buddyThreadMessage } : outputs
    }

    static func outputsSummary(_ outputs: [AutomationOutput]) -> String {
        let outputs = shown(outputs)
        guard let firstOutput = outputs.first else { return "Nowhere yet" }
        if outputs.count == 1 { return outputTitle(firstOutput) }
        return "\(outputTitle(firstOutput)) + \(outputs.count - 1) more"
    }

    /// Every place the result goes.
    static func outputsList(_ outputs: [AutomationOutput]) -> String {
        shown(outputs).isEmpty ? "Nowhere yet" : shown(outputs).map(outputTitle).joined(separator: ", ")
    }

    /// The files the job may read; nil when it was given none, or they are gone.
    @MainActor static func filesSummary(_ settings: AutomationJobSettings?) -> String? {
        let fileNames = settings?.filesBuddyID.map { BuddyFileLibrary.shared.attachments(ofBuddyWithID: $0).map(\.fileName) } ?? []
        return fileNames.isEmpty ? nil : fileNames.joined(separator: ", ")
    }

    // MARK: - Notify

    static func notifyTitle(_ policy: AutomationNotifyPolicy) -> String {
        switch policy {
        case .always: return "Every time"
        case .onlyWhenSomethingNew: return "Only when new"
        case .onlyOnFailure: return "Only if it fails"
        case .never: return "Never"
        }
    }

    static func notifyDetail(_ policy: AutomationNotifyPolicy) -> String {
        switch policy {
        case .always: return "Tell me after every run."
        case .onlyWhenSomethingNew: return "Stay quiet when nothing changed."
        case .onlyOnFailure: return "Only speak up when something goes wrong."
        case .never: return "Run silently. Results wait in the history."
        }
    }

    // MARK: - Run history

    static func reasonTitle(_ reason: AutomationRunReason) -> String {
        switch reason {
        case .schedule: return "Scheduled"
        case .missedSchedule: return "Caught up"
        case .event: return "Event"
        case .manual: return "Run now"
        case .shortcutDigit: return "Shortcut"
        case .testRun: return "Test"
        }
    }

    /// One line for a finished (or running) record.
    static func outcomeText(_ outcome: AutomationRunOutcome?) -> String {
        guard let outcome else { return "Running…" }
        switch outcome {
        case .succeeded(let summary):
            return summary.isEmpty ? "Done" : summary
        case .succeededNothingNew:
            return "Nothing new"
        case .failed(let reason):
            return reason
        case .needsApproval:
            return "Needed your OK and didn't get it"
        case .skippedBusy:
            return "Skipped, it was already running"
        case .skippedPaused:
            return "Skipped, it was paused"
        }
    }

    // MARK: - Time

    /// "Today 7:45 AM", "Tomorrow 8:00 AM", "Fri 6:00 PM", "Oct 30, 9:00 AM".
    static func whenText(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let timeText = date.formatted(date: .omitted, time: .shortened)
        if calendar.isDate(date, inSameDayAs: now) { return "Today \(timeText)" }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(date, inSameDayAs: tomorrow) {
            return "Tomorrow \(timeText)"
        }
        let secondsAway = date.timeIntervalSince(now)
        if secondsAway > 0 && secondsAway < 6 * 24 * 60 * 60 {
            return "\(date.formatted(.dateTime.weekday(.abbreviated))) \(timeText)"
        }
        return "\(date.formatted(.dateTime.month(.abbreviated).day())), \(timeText)"
    }

    /// "Just now" and "Tomorrow 9:00 AM" inside a sentence; "Fri" keeps its capital.
    static func midSentence(_ text: String) -> String {
        ["Just now", "Today", "Tomorrow", "Yesterday"].contains { text.hasPrefix($0) } ? text.prefix(1).lowercased() + text.dropFirst() : text
    }

    /// "2 min ago", "3 hr ago", "Yesterday".
    static func agoText(_ date: Date, now: Date = Date()) -> String {
        let secondsAgo = max(0, now.timeIntervalSince(date))
        if secondsAgo < 60 { return "Just now" }
        if secondsAgo < 3600 { return "\(Int(secondsAgo / 60)) min ago" }
        if secondsAgo < 24 * 3600 { return "\(Int(secondsAgo / 3600)) hr ago" }
        return whenText(date, now: now)
    }
}
