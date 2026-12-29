//
//  MailInboxMessageFinder.swift
//  leanring-buddy
//
//  Finds a message whose position in its mailbox has moved. Positions are all the inbox script can store
//  cheaply, and one new or deleted email moves every message after it, even halfway through a run. Asking
//  Mail for a message by its id takes over a minute on a big inbox, so nearby positions are tried instead.
//

import Foundation

nonisolated enum MailInboxMessageFinder {
    /// How far either side of the expected position to look. Mail that arrives between two syncs moves
    /// messages by a few places; each place tried costs Mail about a second.
    static let reach = 10
    /// A message that has been deleted is never found, and looking costs a full reach both ways. After
    /// this many, the rest of the run only tries the expected position.
    static let maximumFailedSearches = 2

    /// `idSource` answers `idat(position)` with that message's id, or "" when there is none. Returns the
    /// position of `expectedID`, nearest first, or 0.
    static let scriptSource = """
    on wispfind(idSource, startIndex, expectedID, reach)
        if (idSource's idat(startIndex)) is expectedID then return startIndex
        repeat with distance from 1 to reach
            if (idSource's idat(startIndex + distance)) is expectedID then return startIndex + distance
            if startIndex - distance > 0 then
                if (idSource's idat(startIndex - distance)) is expectedID then return startIndex - distance
            end if
        end repeat
        return 0
    end wispfind

    """
}
