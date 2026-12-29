//
//  Tests/TalkChordLetters
//
//  ⌃⌥D typed a stray character into the reply it was drafting, because the letter also reached the app.
//  These hand made-up key events to the real monitor; nothing is posted and no tap is started.
//

import AppKit
import Combine

var checkCount = 0
var failureCount = 0
func check(_ condition: Bool, _ label: String) {
    checkCount += 1
    if !condition { failureCount += 1; print("✗ \(label)") }
}

let keyD: UInt16 = 2, keyP: UInt16 = 35, keyG: UInt16 = 5, key1: UInt16 = 18
let rightArrow: UInt16 = 124, escape: UInt16 = 53, optionKey: UInt16 = 58
let chord: CGEventFlags = [.maskControl, .maskAlternate]

let monitor = GlobalPushToTalkShortcutMonitor()
var draftsAsked = 0
let subscription = monitor.draftReplyShortcutPublisher.sink { draftsAsked += 1 }

func event(_ keyCode: UInt16, down: Bool = true, flags: CGEventFlags) -> CGEvent {
    let event = CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: down)!
    event.flags = flags
    return event
}
func setModifiers(_ flags: CGEventFlags) {
    _ = monitor.handleGlobalEventTap(eventType: .flagsChanged, event: event(optionKey, flags: flags))
}
func reachesApp(_ keyCode: UInt16, down: Bool = true, flags: CGEventFlags = chord) -> Bool {
    monitor.handleChordLetterTap(eventType: down ? .keyDown : .keyUp, event: event(keyCode, down: down, flags: flags)) != nil
}

check(reachesApp(keyD, flags: []), "typing d → reaches the app")
check(reachesApp(keyD), "chord not seen as held → reaches the app")

setModifiers(chord)
check(monitor.isShortcutCurrentlyPressed, "the chord is held")
_ = monitor.handleGlobalEventTap(eventType: .keyDown, event: event(keyD, flags: chord))
check(draftsAsked == 1, "⌃⌥D still asks for a draft")
check(!reachesApp(keyD), "⌃⌥D → types nothing")
check(!reachesApp(keyP), "⌃⌥P → doesn't type over the selection it proofreads")
check(reachesApp(keyG), "a letter Wisp doesn't use → reaches the app")
check(reachesApp(key1), "a digit → reaches the app")
check(reachesApp(rightArrow), "⌃⌥→ → reaches the app, window managers use it")
check(reachesApp(escape), "Esc is never taken")
check(reachesApp(keyD, down: false), "a key release → reaches the app")
check(reachesApp(keyD, flags: [.maskControl, .maskAlternate, .maskCommand]), "⌃⌥⌘D is another app's shortcut")
check(reachesApp(keyD, flags: []), "a plain d is never taken, even if the chord's release was missed")

GlobalPushToTalkShortcutMonitor.askAboutPartKeyCode = keyG
check(!reachesApp(keyG), "a rebound letter is taken too")

setModifiers([])
check(reachesApp(keyD), "chord released → reaches the app")

setModifiers([.maskControl, .maskAlternate, .maskShift])
check(reachesApp(keyD, flags: [.maskControl, .maskAlternate, .maskShift]), "dictating (chord + shift) → reaches the app")

print("\(checkCount - failureCount)/\(checkCount) checks passed")
exit(failureCount == 0 ? 0 : 1)
