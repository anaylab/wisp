//
//  NotchLines.swift
//  leanring-buddy
//
//  What the notch panel says under its box: one line, the most pressing thing right now, with the
//  rest folded behind "N more". Pure, so the order is tested without the app (`Tests/NotchLines`);
//  `NotchLineList` builds the lines from the stores and draws them.
//

import Foundation

struct NotchLine: Identifiable, Equatable {
    /// In the order they are shown.
    enum Kind: Int, CaseIterable {
        /// The browser task the user is waiting on, so its Stop is always the first thing there.
        case liveTask
        /// Something a job saved for the user's OK.
        case approval
        case listeningPaused
        case meeting
        case runningWork
        case finishedWork
        case screenWatch
        case canvasChange
    }

    let id: String
    let kind: Kind
    let title: String
    var detail: String?
}

enum NotchLinePolicy {
    struct Layout: Equatable {
        var lines: [NotchLine]
        /// How many are folded away behind "N more".
        var hiddenCount: Int
    }

    /// An answer has the panel to itself, apart from a task still under way.
    static func layout(of lines: [NotchLine], hasAnswer: Bool, showsAll: Bool) -> Layout {
        if hasAnswer { return Layout(lines: lines.filter { $0.kind == .liveTask }, hiddenCount: 0) }
        // Sorted by kind only; lines of one kind keep the order they came in.
        let ordered = lines.enumerated()
            .sorted { ($0.element.kind.rawValue, $0.offset) < ($1.element.kind.rawValue, $1.offset) }
            .map(\.element)
        let shown = showsAll ? ordered : Array(ordered.prefix(1))
        return Layout(lines: shown, hiddenCount: ordered.count - shown.count)
    }

    /// "Job · Weekly review" is a label for History; beside a spinner the name is enough.
    static func plainTitle(_ recordTitle: String) -> String {
        for prefix in [AgentTaskRecord.jobRunTitlePrefix, AgentTaskRecord.buddyRunTitlePrefix] where recordTitle.hasPrefix(prefix) {
            return String(recordTitle.dropFirst(prefix.count))
        }
        return recordTitle
    }
}
