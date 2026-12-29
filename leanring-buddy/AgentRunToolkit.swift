//
//  AgentRunToolkit.swift
//  leanring-buddy
//
//  Per-run changes to which tools an `AgentTurnRunner` offers, without touching
//  the shared `AgentToolRegistry`: tools to hide from this run, and tools that
//  exist only for this run. A buddy uses it to keep a cloud-model run away from
//  the user's brain and memory, and to give each buddy tools bound to its own
//  memory (a global registry entry can't know which buddy is calling).
//

import Foundation

struct AgentRunTool: Sendable {
    let definition: BuddyToolDefinition
    /// Runs the tool. Not confirmation-gated: use it only for effects that are
    /// the run's own and recoverable.
    let run: @MainActor @Sendable (JSONValue) async -> String
}

struct AgentRunToolkit: Sendable {
    /// Registry tools this run may neither see nor call.
    var excludedToolNames: Set<String> = []
    /// When set, a registry tool must also pass this to be seen or called — an
    /// allow-list, checked by name at the moment it matters, so a tool that
    /// registers after the run starts (an MCP server finishing its connect) is
    /// held to it too. Nil allows everything not excluded.
    var permitsRegistryTool: (@Sendable (String) -> Bool)?
    /// Judges one call by its arguments, after the name check: returns the reason
    /// to refuse it, or nil. Used for limits a tool's name can't express (which
    /// connected app a Composio call touches).
    var refusalForCall: (@Sendable (String, JSONValue) -> String?)?
    /// Always offer Composio's meta-tools, whatever the request's words say. A
    /// buddy with connected apps is asked things like "what do i have tmr?"
    /// that name no app, and a word list can never cover them all.
    var alwaysOffersComposioTools = false
    /// Tools offered on every pass of this run, whatever the request says.
    var additionalTools: [AgentRunTool] = []
    /// Who is asked before a registry tool that needs approval runs. Nil = the usual card.
    var permissionBroker: (any ToolPermissionBroker)?
    /// Messages the user sent while this run worked, handed over at each step
    /// (a buddy in steer mode). Called after a pass's tool results are in;
    /// whatever it returns is added beside them, so the next model call sees
    /// it. Nil, or nothing returned, changes nothing.
    var takeSteeringMessages: (@MainActor @Sendable () -> [String])?

    static let none = AgentRunToolkit()

    /// Whether this run may see and call a registry tool.
    func permits(_ toolName: String) -> Bool {
        !excludedToolNames.contains(toolName) && (permitsRegistryTool?(toolName) ?? true)
    }

    func additionalTool(named toolName: String) -> AgentRunTool? {
        additionalTools.first { $0.definition.name == toolName }
    }
}

/// What the model is told when messages join a run in progress.
enum AgentRunSteering {
    /// Kept apart from the tool results so it reads as the user, not as a
    /// tool's output.
    static func promptText(for messageTexts: [String]) -> String {
        let quotedMessages = messageTexts.map { "\"\($0)\"" }.joined(separator: "\n")
        return """
        While you were working, the user sent \(messageTexts.count == 1 ? "this message" : "these messages"):
        \(quotedMessages)
        Take \(messageTexts.count == 1 ? "it" : "them") into account from here on.
        """
    }
}
