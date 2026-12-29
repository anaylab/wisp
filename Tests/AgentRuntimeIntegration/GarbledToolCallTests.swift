//
//  GarbledToolCallTests.swift
//
//  A tool call the model wrote badly never ran, so the run must not end on the model's "done".
//  Replies go through the real tag parser and the real AgentTurnRunner.
//

import Foundation

@MainActor func garbledToolCallSuite() async {
    let garbledReply = "Okay, I've set that reminder. [TOOL:create_reminder:{\"title\": \"Call mom}]"
    let goodReply = "Setting it. [TOOL:create_reminder:{\"title\": \"Call mom\"}]"

    /// What the text-tag providers make of a reply.
    func turn(_ reply: String) -> BuddyChatTurn {
        let parsed = StructuredTextToolProtocol.parse(reply, knownToolNames: ["create_reminder"])
        return BuddyChatTurn(
            content: parsed.contentBlocks,
            stopReason: parsed.toolCalls.isEmpty ? .endTurn : .toolUse,
            malformedToolCallDescriptions: parsed.malformedTags)
    }

    final class Ran: @unchecked Sendable { var titles: [String] = [] }
    func run(_ replies: [String], history: [BuddyChatMessage] = []) async
    -> (outcome: AgentTurnRunner.Outcome?, provider: ScriptedProvider, ran: [String]) {
        let ran = Ran()
        let registry = AgentToolRegistry.makeEmptyForTesting()
        registry.setPermissionBroker(StubBroker(decision: .approved))
        registry.register(definition("create_reminder", .writing())) { input in
            if case .object(let fields) = input, case .string(let title)? = fields["title"] { ran.titles.append(title) }
            return "added"
        }
        let provider = ScriptedProvider(turns: replies.map(turn))
        let runner = AgentTurnRunner(modelProvider: provider, toolRegistry: registry, speakConfirmation: { _ in })
        let outcome = try? await runner.run(
            userText: "remind me to call mom", images: [], systemPrompt: "sys", conversationHistory: history,
            onNarration: { _ in }, onStep: { _ in })
        return (outcome, provider, ran.titles)
    }

    section("Garbled tool call: told once, then retried")
    do {
        let (outcome, provider, ran) = await run([garbledReply, goodReply, "Done, reminder set."])
        check("garbled: the retry ran the tool", ran == ["Call mom"], "\(ran)")
        check("garbled: the real answer is kept", outcome?.terminalText == "Done, reminder set.")
        check("garbled: a recovered run isn't a failure", outcome?.endedOnGarbledToolCall == false)
        let retryRequest = provider.receivedRequests.count > 1 ? provider.receivedRequests[1].messages : []
        check("garbled: roles still alternate", retryRequest.map(\.role) == [.user, .assistant, .user])
        let correction = retryRequest.last?.combinedText ?? ""
        check("garbled: the model is told it did not run", correction.contains("did not run"), correction)
        check("garbled: and is shown what it wrote", correction.contains("Call mom}"), correction)
        let nextTurnHistory = ConversationTranscript.Turn(messages: outcome?.messages ?? [])
        check("garbled: the correction never reads as the user's question",
              nextTurnHistory.userText == "remind me to call mom" && nextTurnHistory.assistantText == "Done, reminder set.")
    }

    section("Garbled tool call: twice is a plain failure")
    do {
        let (outcome, provider, ran) = await run([garbledReply, garbledReply, "never asked for"])
        check("garbled twice: nothing ran", ran.isEmpty)
        check("garbled twice: only one retry", provider.receivedRequests.count == 2, "\(provider.receivedRequests.count)")
        check("garbled twice: says nothing was done", outcome?.terminalText.contains("nothing was done") == true, outcome?.terminalText ?? "nil")
        check("garbled twice: counts as failed", outcome?.endedOnGarbledToolCall == true)
        check("garbled twice: the transcript keeps the honest answer",
              outcome?.messages.last?.combinedText == outcome?.terminalText)
    }

    section("Garbled tool call: edge cases")
    do {
        let tagOnly = "[TOOL:create_reminder:{\"title\": \"Call mom}]"
        let (_, provider, _) = await run([tagOnly, "Not needed after all."])
        check("a reply that was only the tag sends no empty message",
              provider.receivedRequests.count == 2 && provider.receivedRequests[1].messages.allSatisfy { !$0.blocks.isEmpty })

        let (mixedOutcome, mixedProvider, mixedRan) = await run([goodReply + " " + tagOnly, "One was added."])
        check("beside a good call: the good one still runs", mixedRan == ["Call mom"], "\(mixedRan)")
        check("beside a good call: the garbled one is reported",
              mixedProvider.receivedRequests.last?.messages.last?.combinedText.contains("did not run") == true)
        check("beside a good call: the answer stands", mixedOutcome?.terminalText == "One was added.")

        let (partOutcome, _, partRan) = await run([goodReply, tagOnly, tagOnly])
        check("after a step that worked: doesn't claim nothing was done",
              partRan == ["Call mom"] && partOutcome?.terminalText.contains("that step wasn't done") == true,
              partOutcome?.terminalText ?? "nil")

        // The local model gets four calls. A garbled one on the last has no retry left.
        let (lastOutcome, lastProvider, _) = await run([goodReply, goodReply, goodReply, garbledReply])
        check("on the last allowed call: still not reported as done",
              lastProvider.receivedRequests.count == 4 && lastOutcome?.endedOnGarbledToolCall == true)

        let (plainOutcome, plainProvider, _) = await run(["It's Tuesday."])
        check("an ordinary answer is untouched",
              plainOutcome?.terminalText == "It's Tuesday." && plainProvider.receivedRequests.count == 1)
    }

    // A background run writes the usage log, so this needs a throwaway home:
    // CFFIXED_USER_HOME=$(mktemp -d) Tests/AgentRuntimeIntegration/run.sh
    if ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"] != nil {
        section("Garbled tool call: a background job counts as failed")
        final class Flag: @unchecked Sendable { var succeeded = false }
        let flag = Flag()
        let taskID = BackgroundTaskLauncher.start(
            request: "remind me to call mom", modelProvider: ScriptedProvider(turns: [turn(garbledReply), turn(garbledReply)]),
            systemPrompt: "sys", onSucceeded: { _, _ in flag.succeeded = true }, completionNotification: nil,
            speakConfirmation: { _ in })
        for _ in 0..<50 {
            try? await Task.sleep(nanoseconds: 50_000_000)
            if AgentTaskRegistry.shared.records.first(where: { $0.id == taskID })?.finishedAt != nil { break }
        }
        let status = AgentTaskRegistry.shared.records.first { $0.id == taskID }?.status
        var failureReason: String?
        if case .failed(let reason)? = status { failureReason = reason }
        check("background: failed, with the reason", failureReason?.contains("nothing was done") == true, "\(String(describing: status))")
        check("background: no success is announced", !flag.succeeded)
    }
}
