//
//  DraftReplyTarget.swift
//  leanring-buddy
//
//  Where a drafted reply belongs: the app, the field that had the cursor, and how much the user had
//  typed and clicked when Wisp looked at the screen. A draft is pasted only while all of that still
//  holds, because the same app can be showing another chat by the time the model has finished.
//

import AppKit
@preconcurrency import ApplicationServices

nonisolated struct DraftReplyTarget: @unchecked Sendable {
    let processID: pid_t
    /// Nil when the app doesn't say which field has the cursor.
    let focusedField: AXUIElement?
    let keyPresses: UInt32
    let clicks: UInt32

    /// Scrolling is not counted: reading back up the same chat is fine. A key press is, since chats
    /// are switched from the keyboard too, sometimes without the text field changing.
    func isStillTheSame(as current: DraftReplyTarget) -> Bool {
        guard processID == current.processID, keyPresses == current.keyPresses, clicks == current.clicks else { return false }
        guard let focusedField else { return true }
        guard let currentField = current.focusedField else { return false }
        return CFEqual(focusedField, currentField)
    }

    /// Asks the app over Accessibility, so call it off the main actor.
    static func read(processID: pid_t) -> DraftReplyTarget {
        // Counted before the field is read, so anything done meanwhile shows up as a change.
        let keyPresses = CGEventSource.counterForEventType(.combinedSessionState, eventType: .keyDown)
        let clicks = [CGEventType.leftMouseDown, .rightMouseDown, .otherMouseDown].reduce(UInt32(0)) {
            $0 &+ CGEventSource.counterForEventType(.combinedSessionState, eventType: $1)
        }
        let app = AXUIElementCreateApplication(processID)
        AXUIElementSetMessagingTimeout(app, 0.2)
        var focusedValue: CFTypeRef?
        var focusedField: AXUIElement?
        if AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &focusedValue) == .success,
           let focusedValue, CFGetTypeID(focusedValue) == AXUIElementGetTypeID() {
            focusedField = (focusedValue as! AXUIElement)
        }
        return DraftReplyTarget(processID: processID, focusedField: focusedField, keyPresses: keyPresses, clicks: clicks)
    }
}
