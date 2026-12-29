//
//  LookAtScreenTests.swift
//
//  A cloud question goes without the screen unless it is clearly about it, and the model can ask to
//  look. Covers the wording rule, the real AgentTurnRunner, and (WISP_LIVE_LOOK=1) whether Claude
//  Haiku looks when it should, using a drawn picture and never the real screen.
//

import AppKit
import Foundation

@MainActor func lookAtScreenSuite() async {
    section("Screen questions: which ones send the screen at once")
    for question in [
        "What does this mean?", "Summarize this page", "What's on my screen?", "Fix this error", "explain this",
        "Where do I click to export?", "where's the share button", "What am I looking at?", "Look at my screen and help",
        "translate the highlighted text", "What’s this?",
    ] {
        check("sends: \(question)", ScreenQuestionPolicy.isClearlyAboutScreen(question))
    }
    for question in [
        "What is the capital of Australia?", "And roughly how many people live there?", "How do I boil an egg?",
        "What type of dog is Snoopy?", "Is it here yet, my package?", "What's this week looking like?",
        "How much screen time is healthy?", "Write a function that reverses a string", "Open Spotify", "Read me a poem",
        "Explain the second paragraph", "Is my essay any good?",
    ] {
        check("waits to be asked: \(question)", !ScreenQuestionPolicy.isClearlyAboutScreen(question))
    }

    displayInUseSuite()

    let picture = Data([0xFF, 0xD8, 0xFF, 0x01])
    final class Looks: @unchecked Sendable { var screenMayHaveChanged: [Bool] = [] }
    func images(in message: BuddyChatMessage?) -> Int {
        message?.blocks.filter { if case .image = $0 { return true }; return false }.count ?? 0
    }
    func toolkit(_ looks: Looks, captureWorks: Bool = true) -> AgentRunToolkit {
        var toolkit = AgentRunToolkit()
        toolkit.lookAtScreen = { screenMayHaveChanged in
            looks.screenMayHaveChanged.append(screenMayHaveChanged)
            return captureWorks ? AgentScreenLook(images: [(picture, "screen 1")], contextText: "t1 \"Save\"") : nil
        }
        return toolkit
    }
    let lookCall = BuddyChatTurn(text: "", toolUses: [toolCall("l1", LookAtScreenTool.name)], stopReason: .toolUse)
    let otherCall = BuddyChatTurn(text: "", toolUses: [toolCall("o1", "look_up_week")], stopReason: .toolUse)
    func run(_ turns: [BuddyChatTurn], _ toolkit: AgentRunToolkit) async -> (AgentTurnRunner.Outcome?, [ModelRequest]) {
        let registry = AgentToolRegistry.makeEmptyForTesting()
        registry.setPermissionBroker(StubBroker(decision: .approved))
        registry.register(definition("look_up_week", .reading())) { _ in "Mon light" }
        let provider = ScriptedProvider(turns: turns)
        let runner = AgentTurnRunner(
            modelProvider: provider, toolRegistry: registry, toolkit: toolkit, speakConfirmation: { _ in })
        let outcome = try? await runner.run(
            userText: "explain the second paragraph", images: [], systemPrompt: "sys", conversationHistory: [],
            onNarration: { _ in }, onStep: { _ in })
        return (outcome, provider.receivedRequests)
    }

    section("Look at screen: the picture goes only when asked for")
    do {
        let looks = Looks()
        let (outcome, requests) = await run([lookCall, otherCall, BuddyChatTurn(text: "It says hi.", stopReason: .endTurn)], toolkit(looks))
        check("look: offered", requests.first?.tools.contains { $0.name == LookAtScreenTool.name } == true)
        check("look: nothing is sent with the question", requests.first?.containsImages == false)
        check("look: the next request carries the picture", requests.count > 1 && images(in: requests[1].messages.last) == 1)
        let lookBlocks = requests.count > 1 ? requests[1].messages.last?.blocks ?? [] : []
        if case .toolResult(_, LookAtScreenTool.name, _, false)? = lookBlocks.first {
            check("look: the tool result comes first", true)
        } else { check("look: the tool result comes first", false) }
        check("look: with the text lists", requests.count > 1 && requests[1].messages.last?.combinedText.contains("t1 \"Save\"") == true)
        check("look: the picture isn't sent again", requests.count > 2 && !requests[2].containsImages)
        check("look: the answer stands", outcome?.terminalText == "It says hi.")
        check("look: it's a step in History", outcome?.steps.contains { $0.summary == "Looked at your screen" } == true)
        check("look: not a step to replay", outcome?.executedToolCalls.map(\.toolName) == ["look_up_week"])
        check("look: first thing done, so the screen from the question", looks.screenMayHaveChanged == [false])
    }
    do {
        let looks = Looks()
        _ = await run([otherCall, lookCall, BuddyChatTurn(text: "ok", stopReason: .endTurn)], toolkit(looks))
        check("look: after another tool, a fresh picture", looks.screenMayHaveChanged == [true])

        let (_, failedRequests) = await run([lookCall, BuddyChatTurn(text: "ok", stopReason: .endTurn)], toolkit(Looks(), captureWorks: false))
        check("look: a failed capture is said, with no picture",
              failedRequests.count == 2 && !failedRequests[1].containsImages
              && failedRequests[1].messages.last?.blocks.contains { if case .toolResult(_, _, _, true) = $0 { return true }; return false } == true)

        let (_, plainRequests) = await run([lookCall, BuddyChatTurn(text: "ok", stopReason: .endTurn)], AgentRunToolkit())
        check("look: not offered when the run can't look", plainRequests.first?.tools.contains { $0.name == LookAtScreenTool.name } == false)
        check("look: and calling it anyway shows nothing", plainRequests.allSatisfy { !$0.containsImages })
    }

    if ProcessInfo.processInfo.environment["WISP_LIVE_LOOK"] == "1" { await liveLookAtScreen() }
}

/// Made-up layouts, so it runs the same on a Mac with one display.
@MainActor private func displayInUseSuite() {
    section("Display in use: a cloud model is sent one display")
    let laptop = CGRect(x: 0, y: 0, width: 1512, height: 982)
    let monitor = CGRect(x: 1512, y: -200, width: 2560, height: 1440)
    let third = CGRect(x: -1920, y: 0, width: 1920, height: 1080)
    let windowOnMonitor = CGRect(x: 1700, y: 100, width: 900, height: 700)
    func capture(_ frame: CGRect, holdsPointer: Bool) -> CompanionScreenCapture {
        CompanionScreenCapture(
            imageData: Data(), label: "original", isCursorScreen: holdsPointer,
            displayWidthInPoints: Int(frame.width), displayHeightInPoints: Int(frame.height), displayFrame: frame,
            screenshotWidthInPixels: 896, screenshotHeightInPixels: 582)
    }
    let desk = [capture(laptop, holdsPointer: true), capture(monitor, holdsPointer: false), capture(third, holdsPointer: false)]
    func sent(
        _ question: String = "explain this", window: CGRect? = windowOnMonitor, selected: CGRect? = nil, goesByPointer: Bool = false
    ) -> [CompanionScreenCapture] {
        CompanionScreenCaptureUtility.onlyDisplayInUse(
            desk, question: question, frontWindowFrame: window, selectedDisplayFrame: selected, goesByPointer: goesByPointer)
    }

    check("typed: the display with the window in use, not the pointer's", sent().map(\.displayFrame) == [monitor])
    check("spoken: the display the pointer is on", sent(goesByPointer: true).map(\.displayFrame) == [laptop])
    check("typed with no window: the pointer's display", sent(window: nil).map(\.displayFrame) == [laptop])
    check("a selected part: its own display", sent(selected: third, goesByPointer: true).map(\.displayFrame) == [third])
    check("a window across two: the one holding most of it",
          sent(window: CGRect(x: 1400, y: 0, width: 800, height: 600)).map(\.displayFrame) == [monitor])
    check("a window on no display: the pointer's", sent(window: CGRect(x: 9000, y: 9000, width: 300, height: 300)).map(\.displayFrame) == [laptop])
    check("the label says others were left out", sent().first?.label.contains("2 other screens not attached") == true, sent().first?.label ?? "nil")
    for question in ["What's on my other screen?", "compare both screens", "look at all my screens", "read the second monitor"] {
        check("sends every display: \(question)", sent(question).count == 3)
        check("and counts as a screen question: \(question)", ScreenQuestionPolicy.isClearlyAboutScreen(question))
    }
    for question in ["best external monitor to buy", "what's on my screen", "show me all monitors under $200", "the other day my screen froze"] {
        check("doesn't name another display: \(question)", !DisplayInUse.asksAboutOtherDisplays(question))
    }
    let onlyOne = CompanionScreenCaptureUtility.onlyDisplayInUse(
        [capture(laptop, holdsPointer: true)], question: "explain this", frontWindowFrame: windowOnMonitor)
    check("one display: unchanged", onlyOne.count == 1 && onlyOne.first?.label == "original")
}

/// Wisp's own system prompt, read from the source because it is private to CompanionManager.
private func companionSystemPrompt() -> String? {
    guard let source = try? String(contentsOfFile: "leanring-buddy/CompanionManager.swift", encoding: .utf8),
          let start = source.range(of: "companionVoiceResponseSystemPrompt = \"\"\"\n"),
          let end = source.range(of: "\"\"\"", range: start.upperBound..<source.endIndex) else { return nil }
    return String(source[start.upperBound..<end.lowerBound])
}

@MainActor private func liveLookAtScreen() async {
    section("Look at screen: live with Claude Haiku")
    let frontWindow = CompanionScreenCaptureUtility.frontWindowFrame()
    check("live look: the front window is found on a display",
          frontWindow.map { frame in NSScreen.screens.contains { $0.frame.intersects(frame) } } == true, "\(String(describing: frontWindow))")
    let worksheet = """
    History essay draft
    The canal opened in 1825 and cut shipping costs.
    Towns along it grew because farmers could sell grain further away.
    Question 5: Which lake does the canal reach?  A) Erie  B) Huron  C) Ontario
    Total due: $42.17
    """
    let image = NSImage(size: NSSize(width: 896, height: 400), flipped: true) { bounds in
        NSColor.white.setFill(); bounds.fill()
        (worksheet as NSString).draw(in: bounds.insetBy(dx: 30, dy: 30), withAttributes: [
            .font: NSFont.systemFont(ofSize: 20), .foregroundColor: NSColor.black])
        return true
    }
    guard let systemPrompt = companionSystemPrompt(), let tiff = image.tiffRepresentation,
          let jpeg = NSBitmapImageRep(data: tiff)?.representation(using: .jpeg, properties: [:]) else {
        check("live look: setup", false); return
    }
    let questions: [(text: String, needsScreen: Bool)] = [
        ("What is the capital of Australia?", false), ("How do I boil an egg?", false),
        ("Write a haiku about rain", false), ("What's 18% of 240?", false),
        ("Explain the second paragraph", true), ("Is my essay any good?", true),
        ("Help me with question 5", true), ("What's the total?", true),
        ("Which one should I pick?", true), ("Why is it wrong?", true),
    ]
    final class Looked: @unchecked Sendable { var count = 0 }
    @MainActor func ask(_ question: String) async -> (looks: Int, answer: String, seconds: Double) {
        let looked = Looked()
        var toolkit = AgentRunToolkit()
        toolkit.lookAtScreen = { _ in
            looked.count += 1
            return AgentScreenLook(images: [(jpeg, "screen 1 (primary focus)")], contextText: "")
        }
        let startedAt = Date()
        let runner = AgentTurnRunner(
            modelProvider: ClaudeSubscriptionProvider(modelChoice: .haiku, effortLevel: .low),
            toolRegistry: AgentToolRegistry.makeEmptyForTesting(), toolkit: toolkit, speakConfirmation: { _ in })
        do {
            let outcome = try await runner.run(
                userText: question, images: [], screenContextText: ScreenQuestionPolicy.noteWhenModelCanLook,
                systemPrompt: systemPrompt, conversationHistory: [], onNarration: { _ in }, onStep: { _ in })
            return (looked.count, outcome.terminalText, Date().timeIntervalSince(startedAt))
        } catch { return (-1, error.localizedDescription, 0) }
    }
    // Three at a time: each one is its own CLI process.
    for start in stride(from: 0, to: questions.count, by: 3) {
        let batch = Array(questions[start..<min(start + 3, questions.count)])
        let tasks = batch.map { question in Task { @MainActor in await ask(question.text) } }
        for (question, task) in zip(batch, tasks) {
            let result = await task.value
            let line = "looks \(result.looks), \(String(format: "%.1f", result.seconds))s: \(result.answer.prefix(150).replacingOccurrences(of: "\n", with: " "))"
            print("    \(question.text) → \(line)")
            check("live look: \(question.text)", question.needsScreen ? result.looks == 1 : result.looks == 0, line)
        }
    }
}
