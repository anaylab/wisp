//
//  Draft Reply suite: a finished draft is pasted only where it was asked for. Nothing is pasted or
//  clicked here; the elements are plain Accessibility references, compared but never read.
//

import AppKit
import ApplicationServices

var failureCount = 0
var checkCount = 0
func check(_ condition: Bool, _ description: String) {
    checkCount += 1
    if !condition { failureCount += 1; print("FAIL: \(description)") }
}

let messageBox = AXUIElementCreateApplication(101)
let sameMessageBox = AXUIElementCreateApplication(101)
let otherMessageBox = AXUIElementCreateApplication(102)

func target(app: pid_t = 7, field: AXUIElement? = messageBox, keys: UInt32 = 40, clicks: UInt32 = 12) -> DraftReplyTarget {
    DraftReplyTarget(processID: app, focusedField: field, keyPresses: keys, clicks: clicks)
}
let asked = target()

check(asked.isStillTheSame(as: target()), "nothing touched → paste")
check(asked.isStillTheSame(as: target(field: sameMessageBox)), "the same field, looked up again → paste")
check(!asked.isStillTheSame(as: target(clicks: 13)), "a click (another chat in the same app) → no paste")
check(!asked.isStillTheSame(as: target(keys: 41)), "a key press (⌘K to another chat, or typing) → no paste")
check(!asked.isStillTheSame(as: target(field: otherMessageBox)), "another field, moved without the user → no paste")
check(!asked.isStillTheSame(as: target(field: nil)), "the field is gone → no paste")
check(!asked.isStillTheSame(as: target(app: 8)), "another app → no paste")
check(!target(keys: .max).isStillTheSame(as: target(keys: 0)), "a counter that wrapped round still counts as a change")

let unnamedField = target(field: nil)
check(unnamedField.isStillTheSame(as: unnamedField), "an app that doesn't name its field, untouched → paste")
check(!unnamedField.isStillTheSame(as: target(field: nil, clicks: 13)), "…and clicked → no paste")

print("\(checkCount - failureCount)/\(checkCount) checks passed")
exit(failureCount == 0 ? 0 : 1)
