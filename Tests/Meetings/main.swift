import Foundation

var checkCount = 0
var failureCount = 0
func check(_ condition: Bool, _ name: String) {
    checkCount += 1
    if !condition {
        failureCount += 1
        print("FAIL: \(name)")
    }
}

let now = Date(timeIntervalSince1970: 1_800_000_000)
func event(_ title: String, startsIn minutes: Double, lasting duration: Double = 30, attendees: [String] = ["Maya Lee"]) -> MeetingCalendarEvent {
    MeetingCalendarEvent(
        title: title,
        startDate: now.addingTimeInterval(minutes * 60),
        endDate: now.addingTimeInterval((minutes + duration) * 60),
        attendeeNames: attendees
    )
}

// MARK: - Detection

check(MeetingDetector.meetingApp(amongMicrophoneCapturingBundleIdentifiers: ["us.zoom.xos"], eventsNearNow: [], now: now)?.appName == "Zoom",
      "Zoom capturing the mic is a meeting")
check(MeetingDetector.meetingApp(amongMicrophoneCapturingBundleIdentifiers: ["com.microsoft.teams2"], eventsNearNow: [], now: now)?.appName == "Microsoft Teams",
      "new Teams by prefix")
check(MeetingDetector.meetingApp(amongMicrophoneCapturingBundleIdentifiers: ["com.apple.VoiceMemos"], eventsNearNow: [], now: now) == nil,
      "a recorder app is not a meeting")
check(MeetingDetector.meetingApp(amongMicrophoneCapturingBundleIdentifiers: ["com.google.Chrome.helper"], eventsNearNow: [], now: now) == nil,
      "a browser alone is not offered")
check(MeetingDetector.meetingApp(amongMicrophoneCapturingBundleIdentifiers: ["com.google.Chrome.helper"], eventsNearNow: [event("Standup", startsIn: -3)], now: now)?.isBrowser == true,
      "a browser during an event with people is offered")
check(MeetingDetector.meetingApp(amongMicrophoneCapturingBundleIdentifiers: ["com.google.Chrome.helper"], eventsNearNow: [event("Focus", startsIn: -3, attendees: [])], now: now) == nil,
      "a browser during a solo event is not")

check(MeetingDetector.matchingEvent(in: [event("Sync", startsIn: 10)], now: now)?.title == "Sync", "an event starting in 10 min names the call")
check(MeetingDetector.matchingEvent(in: [event("Sync", startsIn: 20)], now: now) == nil, "20 min away is too far")
check(MeetingDetector.matchingEvent(in: [event("Sync", startsIn: -40, lasting: 30)], now: now)?.title == "Sync", "ended 10 min ago still matches")
check(MeetingDetector.matchingEvent(in: [event("Old", startsIn: -60, lasting: 30)], now: now) == nil, "ended 30 min ago doesn't match")
check(MeetingDetector.matchingEvent(in: [event("A", startsIn: -12), event("B", startsIn: 2)], now: now)?.title == "B", "nearest start wins")

check(MeetingDetector.eventStartingNow(in: [event("Sync", startsIn: 0.5)], now: now) != nil, "event starting in 30s is offered")
check(MeetingDetector.eventStartingNow(in: [event("Sync", startsIn: 5)], now: now) == nil, "5 min ahead is not yet")
check(MeetingDetector.eventStartingNow(in: [event("Lunch", startsIn: 0.5, attendees: [])], now: now) == nil, "solo events aren't offered")

let zoom = MeetingAppMatch(appName: "Zoom", audioBundleIdentifierPrefix: "us.zoom.xos", isBrowser: false)
check(MeetingDetector.title(app: zoom, event: event("Design review", startsIn: 0), startedAt: now) == "Design review", "event title wins")
check(MeetingDetector.title(app: zoom, event: nil, startedAt: now).hasPrefix("Zoom call, "), "app call title")
check(MeetingDetector.title(app: nil, event: nil, startedAt: now).hasPrefix("Notes, "), "manual notes title")
check(MeetingDetector.offerKey(app: zoom, event: nil) == MeetingDetector.offerKey(app: zoom, event: nil), "offer key is stable")

// MARK: - Audio windows

let sampleRate = 1000.0
var loudThenQuiet = [Float](repeating: 0.3, count: 31_000)
for index in 27_000..<27_100 { loudThenQuiet[index] = 0 }
check(MeetingAudioWindowPolicy.cutIndex(sampleCount: 20_000, sampleRate: sampleRate, samples: Array(loudThenQuiet.prefix(20_000))) == nil,
      "under a window: keep buffering")
let cut = MeetingAudioWindowPolicy.cutIndex(sampleCount: loudThenQuiet.count, sampleRate: sampleRate, samples: loudThenQuiet)
check(cut == 27_050, "cut lands in the quiet frame (got \(String(describing: cut)))")
check(MeetingAudioWindowPolicy.isSilent([Float](repeating: 0.001, count: 100)), "near-zero is silent")
check(!MeetingAudioWindowPolicy.isSilent([Float](repeating: 0.1, count: 100)), "speech level isn't")

// MARK: - Transcript

let segments = [
    MeetingTranscriptSegment(speaker: .them, startOffsetSeconds: 31, endOffsetSeconds: 60, text: "Can you send the deck?"),
    MeetingTranscriptSegment(speaker: .you, startOffsetSeconds: 0, endOffsetSeconds: 30, text: "Hi everyone."),
    MeetingTranscriptSegment(speaker: .you, startOffsetSeconds: 30, endOffsetSeconds: 31, text: "Let's start."),
    MeetingTranscriptSegment(speaker: .them, startOffsetSeconds: 61, endOffsetSeconds: 90, text: "  "),
]
check(MeetingTranscriptText.plainText(segments) == "You: Hi everyone. Let's start.\nThem: Can you send the deck?",
      "turns in time order, same speaker joined, blanks dropped")
check(!MeetingTranscriptText.isMeaningful("Um."), "lone filler isn't speech")
check(!MeetingTranscriptText.isMeaningful("."), "punctuation isn't speech")
check(MeetingTranscriptText.isMeaningful("Yeah, sounds good"), "a short real reply is")
check(MeetingTranscriptText.clockText(offsetSeconds: 125) == "2:05", "clock m:ss")
check(MeetingTranscriptText.clockText(offsetSeconds: 3725) == "1:02:05", "clock h:mm:ss")

var longSegments: [MeetingTranscriptSegment] = []
for index in 0..<40 {
    let speaker: MeetingSpeaker = index % 2 == 0 ? .you : .them
    longSegments.append(MeetingTranscriptSegment(speaker: speaker, startOffsetSeconds: Double(index), endOffsetSeconds: Double(index + 1),
                                                 text: String(repeating: "word ", count: 100)))
}
let chunks = MeetingSummaryPrompt.transcriptChunks(longSegments, maxCharacters: 2000)
check(chunks.count > 1 && chunks.allSatisfy { $0.count <= 2000 }, "chunks stay under the cap")
check(chunks.joined(separator: "\n").components(separatedBy: "\n").count == 40, "no turn lost or split across a normal chunk")
check(MeetingSummaryPrompt.transcriptChunks([MeetingTranscriptSegment(speaker: .you, startOffsetSeconds: 0, endOffsetSeconds: 1, text: String(repeating: "a", count: 5000))], maxCharacters: 2000).count == 3,
      "one very long turn splits")

// MARK: - Summary parsing

let reply = """
Here are the notes:
**SUMMARY:**
The team agreed to ship Friday.
Budget is unchanged.
DECISIONS:
- Ship on Friday
- none
Action Items:
* You: send the deck to Maya
* Maya Lee: book the room
* Unassigned: check the numbers
* Note: the budget is fine
FOLLOW-UPS:
- none
"""
let parsed = MeetingSummaryPrompt.parse(modelReply: reply)
check(parsed?.overview == "The team agreed to ship Friday. Budget is unchanged.", "overview joined, preamble ignored")
check(parsed?.decisions == ["Ship on Friday"], "decisions, none dropped")
check(parsed?.actionItems.first == MeetingActionItem(text: "send the deck to Maya", owner: "You"), "owner You")
check(parsed?.actionItems[1].owner == "Maya Lee", "named owner")
check(parsed?.actionItems[2].owner == nil, "unassigned → no owner")
check(parsed?.actionItems[3] == MeetingActionItem(text: "Note: the budget is fine", owner: nil), "'Note:' is not a person")
check(parsed?.followUps.isEmpty == true, "empty follow-ups")
check(MeetingSummaryPrompt.parse(modelReply: "I can't help with that.") == nil, "no sections → nil")
let sameLine = MeetingSummaryPrompt.parse(modelReply: """
SUMMARY: The launch is on Friday.
DECISIONS:
- The launch date is confirmed for Friday the 20th.
- Maya will send the final screenshots for the store page by Wednesday.
ACTION ITEMS:
- Maya: Send final screenshots for store page by Wednesday.
FOLLOW-UPS:
- Maya: Send final screenshots for store page by Wednesday.
- Has legal signed off on the terms?
""")
check(sameLine?.overview == "The launch is on Friday.", "heading with its text on the same line")
check(sameLine?.decisions == ["The launch date is confirmed for Friday the 20th."], "a task repeated as a decision is dropped")
check(sameLine?.followUps == ["Has legal signed off on the terms?"], "a task repeated as a follow-up is dropped")

check(MeetingSummaryPrompt.isUsersItem(MeetingActionItem(text: "x", owner: "You"), userFirstName: nil), "You is the user")
check(MeetingSummaryPrompt.isUsersItem(MeetingActionItem(text: "x", owner: "Anay Parwal"), userFirstName: "Anay"), "the user's name is the user")
check(!MeetingSummaryPrompt.isUsersItem(MeetingActionItem(text: "x", owner: "Maya"), userFirstName: "Anay"), "someone else isn't")
check(MeetingSummaryPrompt.finalUserMessage(meetingTitle: "Sync", attendeeNames: [], userNotes: "", transcriptOrPartNotes: "You: hi", isPartNotes: false).contains("(none)"),
      "empty notes say none")

// MARK: - Notes and Brain

var meeting = MeetingRecord(title: "Design review", startedAt: now, endedAt: now.addingTimeInterval(1800),
                            attendeeNames: ["Maya Lee"], appName: "Zoom", userNotes: "my own *notes*\n- keep this")
meeting.segments = segments
meeting.summary = parsed
let document = MeetingNotesDocument.markdown(for: meeting)
check(document.contains("## Your notes\n\nmy own *notes*\n- keep this"), "user's notes kept verbatim")
check(document.range(of: "## Your notes")!.lowerBound < document.range(of: "## Summary")!.lowerBound, "user's notes come first")
check(document.contains("- [ ] You: send the deck to Maya"), "action items as tasks")
check(document.contains("30 min"), "duration shown")
check(document.contains("**Them** (0:31): Can you send the deck?"), "transcript with times")

let proposals = MeetingBrainPage.proposals(for: meeting)
let pageTitle = MeetingBrainPage.pageTitle(for: meeting)
check(proposals.contains { $0.pageTitle == pageTitle && $0.pageKind == .event && $0.section == "Summary" }, "event page summary")
check(proposals.contains { $0.pageTitle == "Maya Lee" && $0.pageKind == .person && $0.content.contains("[[\(pageTitle)]]") },
      "attendee page links back")
check(proposals.contains { $0.section == "People" && $0.content == "- [[Maya Lee]]" }, "event page links attendees")
check(!proposals.contains { $0.operation == .replace }, "only appends")
var emailOnly = meeting; emailOnly.attendeeNames = ["sam@example.com"]
check(!MeetingBrainPage.proposals(for: emailOnly).contains { $0.pageKind == .person || $0.section == "People" }, "email-only invitees get no person page")
var noSummary = meeting; noSummary.summary = nil
check(MeetingBrainPage.proposals(for: noSummary).isEmpty, "no summary → no page")


// MARK: - Live (WISP_LIVE_OLLAMA=1): the local model writes notes the parser can read

if ProcessInfo.processInfo.environment["WISP_LIVE_OLLAMA"] == "1" {
    let liveSegments = [
        MeetingTranscriptSegment(speaker: .them, startOffsetSeconds: 0, endOffsetSeconds: 20,
            text: "Thanks for joining. So the launch is still on for Friday the 20th, we agreed on that last week."),
        MeetingTranscriptSegment(speaker: .you, startOffsetSeconds: 20, endOffsetSeconds: 40,
            text: "Great. I still need the final screenshots for the store page though."),
        MeetingTranscriptSegment(speaker: .them, startOffsetSeconds: 40, endOffsetSeconds: 70,
            text: "Right, Maya will send those by Wednesday. And can you update the pricing page before then?"),
        MeetingTranscriptSegment(speaker: .you, startOffsetSeconds: 70, endOffsetSeconds: 90,
            text: "Yes, I'll do the pricing page tomorrow. Do we know if legal signed off on the terms?"),
        MeetingTranscriptSegment(speaker: .them, startOffsetSeconds: 90, endOffsetSeconds: 110,
            text: "Not yet, I'll chase them and let you know."),
    ]
    let body: [String: Any] = [
        "model": "qwen2.5vl:3b",
        "stream": false,
        "options": ["temperature": 0, "num_ctx": 8192],
        "messages": [
            ["role": "system", "content": MeetingSummaryPrompt.finalSystemPrompt],
            ["role": "user", "content": MeetingSummaryPrompt.finalUserMessage(
                meetingTitle: "Launch sync", attendeeNames: ["Maya Lee"], userNotes: "launch fri 20th",
                transcriptOrPartNotes: MeetingTranscriptText.plainText(liveSegments), isPartNotes: false)],
        ],
    ]
    var request = URLRequest(url: URL(string: "http://localhost:11434/api/chat")!)
    request.httpMethod = "POST"
    request.httpBody = try! JSONSerialization.data(withJSONObject: body)
    request.timeoutInterval = 180
    let started = Date()
    let semaphore = DispatchSemaphore(value: 0)
    var replyText = ""
    URLSession.shared.dataTask(with: request) { data, _, _ in
        if let data, let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let message = json["message"] as? [String: Any], let content = message["content"] as? String {
            replyText = content
        }
        semaphore.signal()
    }.resume()
    semaphore.wait()
    print("--- live reply (\(String(format: "%.1f", Date().timeIntervalSince(started)))s) ---\n\(replyText)\n---")
    let liveSummary = MeetingSummaryPrompt.parse(modelReply: replyText)
    check(liveSummary != nil, "live: the reply parses")
    check(!(liveSummary?.overview.isEmpty ?? true), "live: has a summary")
    check(!(liveSummary?.actionItems.isEmpty ?? true), "live: has action items")
    print("live decisions: \(liveSummary?.decisions ?? [])\nlive follow-ups: \(liveSummary?.followUps ?? [])")
}
print("\(checkCount - failureCount)/\(checkCount) checks passed")
exit(failureCount == 0 ? 0 : 1)
