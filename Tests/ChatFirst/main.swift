import Foundation

var passed = 0, failed = 0
func check(_ name: String, _ condition: Bool) {
    if condition { passed += 1; print("  ✓ \(name)") } else { failed += 1; print("  ✗ \(name)") }
}

let base = Date(timeIntervalSince1970: 1_800_000_000)
func at(_ minutes: Double) -> Date { base.addingTimeInterval(minutes * 60) }
func record(_ minutes: Double, _ title: String, kind: AgentTaskRecord.Kind = .interactive) -> AgentTaskRecord {
    AgentTaskRecord(title: title, kind: kind, status: .succeeded, startedAt: at(minutes), finalText: "Answer to \(title)")
}
func titles(_ records: [AgentTaskRecord], _ boundaries: ConversationBoundaries = ConversationBoundaries()) -> [[String]] {
    NotchConversationSessionGrouper.sessions(from: records, boundaries: boundaries).map { $0.exchanges.map(\.title) }
}

print("Where a chat ends")
let close = [record(0, "a"), record(5, "b")], apart = [record(0, "a"), record(45, "b")]
check("without marks the half-hour rule is unchanged", titles(close) == [["a", "b"]] && titles(apart) == [["b"], ["a"]])
var started = ConversationBoundaries()
started.markStart(at: at(4.9))
check("New chat splits questions minutes apart", titles(close, started) == [["b"], ["a"]])
var continued = ConversationBoundaries()
continued.markContinuation(at: at(44.9))
check("a follow-up after a pause stays in its chat", titles(apart, continued) == [["a", "b"]])
continued.markStart(at: at(44.95))
check("New chat wins over an earlier follow-up mark", titles(apart, continued) == [["b"], ["a"]])
var early = ConversationBoundaries()
early.markStart(at: at(-10)); early.markContinuation(at: at(-9))
check("marks outside the gap change nothing", titles(close, early) == [["a", "b"]] && titles(apart, early) == [["b"], ["a"]])

// The mark is made a moment before the question; History then drops the fraction of a second.
var sameSecond = ConversationBoundaries()
sameSecond.markStart(at: at(5).addingTimeInterval(0.4))
let asked = [record(0, "a"), AgentTaskRecord(title: "b", status: .succeeded, startedAt: at(5).addingTimeInterval(0.6)), record(6, "c")]
let file = AgentTaskRecordFile.reloaded(asked)
check("the split is the same after a relaunch", titles(asked, sameSecond) == [["b", "c"], ["a"]] && titles(file, sameSecond) == titles(asked, sameSecond))
var many = ConversationBoundaries()
for minute in 0..<500 { many.markStart(at: at(Double(minute))) }
check("old marks are dropped, newest kept", many.starts.count == ConversationBoundaries.maximumMarks && many.starts.last == at(499))
let suiteName = "wisp-chat-first-\(UUID().uuidString)", defaults = UserDefaults(suiteName: suiteName)!
MainActor.assumeIsolated {
    let store = ConversationBoundaryStore(userDefaults: defaults)
    store.markStart(at: at(1)); store.markContinuation(at: at(2))
    let saved = store.boundaries, reloaded = ConversationBoundaryStore(userDefaults: defaults).boundaries
    check("marks survive a relaunch", reloaded == saved && saved.starts.count == 1 && saved.continuations.count == 1)
}
defaults.removePersistentDomain(forName: suiteName)

print("Which chat shows")
let sessions = NotchConversationSessionGrouper.sessions(from: apart)
func show(isNew: Bool = false, open: UUID? = nil, _ boundaries: ConversationBoundaries = ConversationBoundaries(), now: Double = 50) -> ChatDisplay {
    ChatDisplay.resolve(isNewChat: isNew, openSessionID: open, sessionsNewestFirst: sessions, boundaries: boundaries, now: at(now))
}
check("New chat is empty", show(isNew: true, open: sessions[1].id) == .start)
check("the newest chat is the open one", show() == .live(sessions[0]))
check("picking the newest in the list is still the open one", show(open: sessions[0].id) == .live(sessions[0]))
check("an older chat is for reading back", show(open: sessions[1].id) == .past(sessions[1]))
check("a chat that no longer exists falls back to the open one", show(open: UUID()) == .live(sessions[0]))
check("after six hours nothing is open, but it can still be read", show(now: 45 + 361) == .start && show(open: sessions[0].id, now: 45 + 361) == .past(sessions[0]))
var pressed = ConversationBoundaries()
pressed.markStart(at: at(48))
check("just after New chat nothing is open yet", show(pressed) == .start && show(open: sessions[0].id, pressed) == .past(sessions[0]))
check("no history is a new chat", ChatDisplay.resolve(isNewChat: false, openSessionID: nil, sessionsNewestFirst: [], boundaries: pressed, now: base) == .start)

print("The list")
var calendar = Calendar(identifier: .gregorian)
calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
let noon = calendar.date(from: DateComponents(year: 2026, month: 12, day: 28, hour: 12))!
func period(daysAgo: Int, hour: Int) -> ChatListPeriod {
    let day = calendar.date(byAdding: .day, value: -daysAgo, to: noon)!
    return .period(of: calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day)!, now: noon, calendar: calendar)
}
check("days are calendar days, not 24 hours", period(daysAgo: 0, hour: 0) == .today && period(daysAgo: 1, hour: 23) == .yesterday && period(daysAgo: 1, hour: 0) == .yesterday)
check("then the last week, then earlier", period(daysAgo: 2, hour: 23) == .previousWeek && period(daysAgo: 7, hour: 0) == .previousWeek && period(daysAgo: 8, hour: 23) == .earlier)
let grouped = ChatListPeriod.grouped(sessions, now: at(50), calendar: calendar)
check("every chat is listed once, no empty headings", grouped.flatMap(\.sessions).map(\.id) == sessions.map(\.id) && grouped.allSatisfy { !$0.sessions.isEmpty })
let labelled = NotchConversationSessionGrouper.sessions(from: [record(0, AgentTaskRecord.routineRunTitlePrefix + "Summarize\nthis")])
check("a routine's chat is named plainly, on one line", labelled.first?.listTitle == "Summarize this")
check("background work and dictation are not chats",
      titles([record(0, "job", kind: .background), record(1, AgentTaskRecord.dictationTitlePrefix + "Notes")]).isEmpty)

print("The ⌘K bar")
let items = [
    CommandBarItem(id: "action:new-chat", kind: .action, title: "New chat", isSuggested: true),
    CommandBarItem(id: "page:general", kind: .page, title: "General", detail: "Settings", keywords: ["Settings", "dark mode"]),
    CommandBarItem(id: "page:model", kind: .page, title: "Model", detail: "Settings", keywords: ["Settings", "claude"]),
    CommandBarItem(id: "job:1", kind: .job, title: "Morning brief"),
    CommandBarItem(id: "job:2", kind: .job, title: "What is due"),
] + (0..<8).map { CommandBarItem(id: "chat:\($0)", kind: .chat, title: "Chat \($0)", searchText: "A long talk about photosynthesis and café menus") }
func ids(_ query: String) -> [String] { CommandBarPolicy.results(for: query, in: items).map(\.id) }
check("before typing, only suggestions", ids("") == ["action:new-chat"] && ids("   ") == ["action:new-chat"])
check("a name opens the thing, and asking is still there", ids("morning").first == "job:1" && ids("morning").last == "ask")
check("the start of a later word finds it", ids("brief").first == "job:1")
check("other words find a setting", ids("dark mode").first == "page:general" && ids("claude").first == "page:model")
check("words in any order match", ids("settings model").first == "page:model")
check("nothing found asks", ids("zebra") == ["ask"])
check("a question is asked first", ids("why is photosynthesis important").first == "ask" && ids("photosynthesis?").first == "ask")
check("but a job named like a question still opens", ids("what is due").first == "job:2")
check("chats match on what was said, without filling the bar",
      ids("photosynthesis").filter { $0.hasPrefix("chat") }.count == CommandBarPolicy.maximumChats && ids("photosynthesis").first == "chat:0")
check("accents and case don't matter", ids("CAFE menus").first == "chat:0")
check("one letter doesn't match every chat's text", !ids("z").contains { $0.hasPrefix("chat") })
check("never more than fits", (["c", "m", "e", "s", "new"].allSatisfy { ids($0).count <= CommandBarPolicy.maximumResults }))
check("asking keeps the words as typed", CommandBarPolicy.results(for: "  Zebra Facts ", in: items).first?.title == "Zebra Facts")
check("each row appears once", (["chat", "mo", "photosynthesis"].allSatisfy { Set(ids($0)).count == ids($0).count }))

print("\n\(passed) passed, \(failed) failed")
exit(failed == 0 ? 0 : 1)

/// History's own date format, which keeps whole seconds.
enum AgentTaskRecordFile {
    static func reloaded(_ records: [AgentTaskRecord]) -> [AgentTaskRecord] {
        let encoder = JSONEncoder(), decoder = JSONDecoder()
        encoder.dateEncodingStrategy = .iso8601
        decoder.dateDecodingStrategy = .iso8601
        return try! decoder.decode([AgentTaskRecord].self, from: encoder.encode(records))
    }
}
