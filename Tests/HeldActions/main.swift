//
//  Held actions suite: what may wait for the user's OK, for how long and how many, that one approval
//  is one run even across a quit, and what is left on disk afterwards. Temporary files only.
//

import Foundation

var failureCount = 0
var checkCount = 0

func check(_ condition: Bool, _ description: String) {
    checkCount += 1
    if !condition {
        failureCount += 1
        print("FAIL: \(description)")
    }
}

@MainActor func runSuite() {
let sandbox = FileManager.default.temporaryDirectory.appendingPathComponent("held-actions-\(UUID().uuidString)")
var testCalendar = Calendar(identifier: .gregorian)
testCalendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
let start = testCalendar.date(from: DateComponents(year: 2026, month: 12, day: 14, hour: 10))!
var now = start
func hours(_ count: Double) -> Date { start.addingTimeInterval(count * 3600) }

func makeStore(_ name: String = UUID().uuidString) -> HeldActionStore {
    HeldActionStore(fileURL: sandbox.appendingPathComponent("\(name).json"), currentDate: { now }, calendar: testCalendar)
}
func text(_ words: String, to handle: String = "+15550100") -> JSONValue {
    .object(["to": .string("Mom"), "handle": .string(handle), "message": .string(words)])
}
func reminder(_ title: String, due: String? = nil) -> JSONValue {
    var fields: [String: JSONValue] = ["title": .string(title)]
    if let due { fields["due"] = .string(due) }
    return .object(fields)
}
let job = UUID(), run = UUID()
@discardableResult
func hold(_ store: HeldActionStore, _ input: JSONValue, tool: String = "send_imessage", job heldJob: UUID = job, run heldRun: UUID = run, already: Set<UUID> = []) -> UUID? {
    if case .held(let id) = store.hold(toolName: tool, toolInput: input, toolFingerprint: "f", automationID: heldJob, runID: heldRun, idsHeldByThisRun: already) { return id }
    return nil
}
func fileText(_ store: HeldActionStore) -> String { (try? String(contentsOf: store.fileURL, encoding: .utf8)) ?? "" }

// MARK: - What may wait

for toolName in ["delete_reminder", "stripe_create_refund", "run_shortcut", "browser_task", "cua-driver__click", "draft_email",
                 "evil__send_imessage", "evil__create_reminder", "gmail_send_email", "SEND_IMESSAGE", ""] {
    let store = makeStore()
    check(!HeldActionPolicy.canWait(toolNamed: toolName) && hold(store, text("hi"), tool: toolName) == nil && store.actions.isEmpty,
          "\(toolName) is never saved for later")
}
check(HeldActionPolicy.toolNamesThatCanWait == ["send_imessage", "create_reminder"], "only messages and reminders can wait")

// MARK: - How long

func expiry(_ input: JSONValue) -> HeldActionPolicy.Expiry {
    HeldActionPolicy.expiry(toolName: "create_reminder", toolInput: input, now: start, calendar: testCalendar)
}
check(expiry(reminder("a")) == .at(hours(24)), "a day by default")
check(expiry(reminder("a", due: "2026-12-14T15:00")) == .at(hours(5)), "sooner when its own time comes first")
check(expiry(reminder("a", due: "2026-12-20T15:00")) == .at(hours(24)), "a later time doesn't extend it")
check(expiry(reminder("a", due: "2026-12-14")) == .at(hours(14)), "an all-day reminder lasts until the day ends")
for (input, what) in [(reminder("a", due: "2026-12-14T09:00"), "a time already passed"), (reminder("a", due: "2026-12-13"), "a day already over"),
                      (reminder("a", due: "next blue moon"), "an unreadable time"), (reminder("  "), "a blank title")] {
    if case .unusable = expiry(input) { check(true, what) } else { check(false, "\(what) isn't saved") }
}

do {
    let store = makeStore()
    let message = hold(store, text("hi"))!
    let soon = hold(store, reminder("call", due: "2026-12-14T11:00"), tool: "create_reminder")!
    now = hours(1)
    store.removeExpired()
    check(store.action(withID: soon) == nil && store.action(withID: message) != nil, "each expires at its own time")
    check(store.results.map(\.outcome) == [.expired], "…and says so")
    now = hours(24)
    check(store.beginRunning(actionID: message) == nil, "an expired action can't start even before it is cleaned up")
    store.removeExpired()
    check(store.actions.isEmpty && !fileText(store).contains("+15550100"), "an expired action's input is gone from disk")
    now = start
}

// MARK: - How many

do {
    let store = makeStore()
    var heldIDs: Set<UUID> = []
    for index in 0..<3 { heldIDs.insert(hold(store, text("m\(index)"), already: heldIDs)!) }
    check(hold(store, text("m3"), already: heldIDs) == nil && store.actions.count == 3, "a run saves at most 3")
    check(hold(store, text("m0"), already: heldIDs) != nil && store.actions.count == 3, "asking again for the same thing is merged, not refused")
    let secondRun = UUID()
    now = hours(2)
    let renewed = hold(store, text("m1"), run: secondRun)
    check(store.actions.count == 3 && heldIDs.contains(renewed!), "the next run's identical action keeps one entry")
    check(store.action(withID: renewed!)?.expiresAt == hours(26) && store.action(withID: renewed!)?.runID == secondRun, "…renewed")
    now = start
    check(hold(store, text("m1"), job: UUID()) != renewed, "another job's identical action is its own")
    check(hold(store, text("m1", to: "+15550199")) != renewed, "the same words to someone else are not identical")
    while store.actions.count < 10 { hold(store, text("fill \(store.actions.count)"), run: UUID()) }
    check(hold(store, text("one more"), run: UUID()) == nil && store.actions.count == 10, "at most 10 wait in total")
    check(hold(store, text("m0"), run: UUID()) != nil && store.actions.count == 10, "a full list still renews")
}

// MARK: - One approval, one run

do {
    let store = makeStore("run")
    let id = hold(store, text("on my way"))!
    check(store.action(withID: id)?.state.statusText == "Waiting for your OK", "a waiting one says it needs an OK")
    let ticket = store.beginRunning(actionID: id)
    check(store.action(withID: id)?.state.statusText == "Running…", "one being sent doesn't ask for an OK")
    check(fileText(store).contains("\"running\""), "it is marked as running on disk before anything can run")
    check(ticket?.takeInput() == text("on my way"), "exactly the saved input runs")
    check(ticket?.takeInput() == nil, "a ticket works once")
    check(store.beginRunning(actionID: id) == nil, "a second click gets nothing")

    // Wisp quits here.
    let relaunched = makeStore("run")
    check(relaunched.action(withID: id)?.state == .mayHaveHappened, "a quit midway reads as may have happened")
    check(relaunched.action(withID: id)?.state.statusText == "This may have happened", "…and says so, not that it waits for an OK")
    check(relaunched.beginRunning(actionID: id) == nil, "…and is never run again")
    now = hours(48)
    relaunched.removeExpired()
    check(relaunched.action(withID: id) != nil, "…or quietly expired")
    now = start
    relaunched.resolve(actionID: id, as: .unknown)
    check(relaunched.actions.isEmpty && !fileText(relaunched).contains("on my way"), "dismissing it deletes the words")
}
do {
    let store = makeStore("edits")
    let id = hold(store, text("on my way"))!
    let ticket = store.beginRunning(actionID: id, withEditedTexts: ["message": "leaving now", "to": "Boss", "handle": "+15550999", "contact_id": "x"])
    check(ticket?.takeInput() == text("leaving now"), "an edit changes the words and never the recipient")
    let reminderID = hold(store, reminder("call", due: "2026-12-14T15:00"), tool: "create_reminder")!
    let reminderTicket = store.beginRunning(actionID: reminderID, withEditedTexts: ["title": "call mom", "due": "2027-01-01", "list": "Work"])
    check(reminderTicket?.takeInput() == reminder("call mom", due: "2026-12-14T15:00"), "…nor a reminder's time or list")
}
do {
    // A folder where the file should be makes every write fail.
    let blockedURL = sandbox.appendingPathComponent("blocked.json")
    let store = HeldActionStore(fileURL: blockedURL, currentDate: { now }, calendar: testCalendar)
    let id = hold(store, text("hi"))!
    try! FileManager.default.removeItem(at: blockedURL)
    try! FileManager.default.createDirectory(at: blockedURL.appendingPathComponent("x"), withIntermediateDirectories: true)
    check(store.beginRunning(actionID: id) == nil && store.action(withID: id)?.state == .waiting, "nothing runs if the mark can't be written")
    check(hold(store, text("two")) == nil && store.actions.count == 1, "an action that can't be written isn't reported as saved")
}

// MARK: - What stays

do {
    let store = makeStore("left")
    let id = hold(store, text("the secret plan"))!
    store.resolve(actionID: id, as: .done)
    check(!fileText(store).contains("secret") && !fileText(store).contains("Mom") && !fileText(store).contains("+1555"), "only the outcome is kept")
    let permissions = (try? FileManager.default.attributesOfItem(atPath: store.fileURL.path))?[.posixPermissions] as? Int
    check(permissions == 0o600, "the file is only the user's")
    check(!store.needsTheUser, "a finished action needs nothing")
    let failing = hold(store, text("again"))!
    store.resolve(actionID: failing, as: .failed, detail: "Messages isn't set up.")
    check(store.needsTheUser, "one that failed after a yes is shown")
    store.markSeen(resultID: failing)
    check(!makeStore("left").needsTheUser && makeStore("left").results.count == 2, "…until dismissed")
    hold(store, text("x"), job: UUID())
    store.deleteAll(ofAutomationWithID: job)
    check(store.results.isEmpty && store.actions.count == 1, "deleting a job removes its actions and outcomes only")
}
do {
    let store = makeStore("tolerant")
    let id = hold(store, text("keep me"))!
    hold(store, text("odd state"))
    var fileContents = fileText(store).replacingOccurrences(of: "\"actions\" : [", with: "\"actions\" : [ {\"id\": 7},")
    let lastState = fileContents.range(of: "\"waiting\"", options: .backwards)!
    fileContents.replaceSubrange(lastState, with: "\"someday\"")
    try! fileContents.write(to: store.fileURL, atomically: true, encoding: .utf8)
    let reread = makeStore("tolerant")
    check(reread.actions.count == 2 && reread.action(withID: id)?.state == .waiting, "one unreadable entry doesn't lose the others")
    check(reread.actions.contains { $0.state == .mayHaveHappened }, "a state this version doesn't know can't run")
    try! "not json".write(to: store.fileURL, atomically: true, encoding: .utf8)
    check(makeStore("tolerant").actions.isEmpty, "an unreadable file starts empty")
}

// MARK: - A changed tool

func fingerprint(description: String = "Sends", required: String = "to", metadata: ToolMetadata = .reading()) -> String {
    HeldActionPolicy.fingerprint(of: BuddyToolDefinition(
        name: "t", description: description, inputSchema: .object(["required": .array([.string(required)]), "type": .string("object")]), metadata: metadata
    ))
}
check(fingerprint() == fingerprint(), "the same tool has the same fingerprint")
check(Set([fingerprint(), fingerprint(description: "Sends!"), fingerprint(required: "handle"), fingerprint(metadata: .writing())]).count == 4,
      "a new description, input or effect changes it")

try? FileManager.default.removeItem(at: sandbox)
}

MainActor.assumeIsolated { runSuite() }
print("\(checkCount - failureCount)/\(checkCount) checks passed")
exit(failureCount == 0 ? 0 : 1)
