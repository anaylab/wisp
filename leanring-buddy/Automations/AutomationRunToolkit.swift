//
//  AutomationRunToolkit.swift
//  leanring-buddy
//
//  The tools one automation run gets. What it may use comes from the job's own `toolAccess`; a
//  buddy only brings its notes and files. A job set to only read gets read-only tools however it
//  was started. An unattended run is narrowed further by `AutomationToolPolicy`; at "Ask me" it
//  also gets the few tools whose action can wait (`HeldActionPolicy`), which it can only save.
//  `filesBuddyID` names the buddy whose files the user gave this job; it adds one tool that reads them.
//

import Foundation

@MainActor
enum AutomationRunToolkit {
    static func toolkit(
        buddy: WispBuddy?, toolAccess: BuddyToolAccess?, modelSendsDataOffThisMachine: Bool, isUnattended: Bool,
        approvalLevel: AutomationApprovalLevel, holdingBroker: HoldingToolPermissionBroker? = nil, filesBuddyID: UUID? = nil
    ) -> AgentRunToolkit {
        let fileTools = filesBuddyID.map(BuddyRunToolkitBuilder.fileTools(forBuddyWithID:)) ?? []
        var excludedToolNames = BuddyRunToolPolicy.excludedToolNames(modelSendsDataOffThisMachine: modelSendsDataOffThisMachine)
        excludedToolNames.insert("do_in_background")

        let onlyReads = isUnattended || approvalLevel == .readOnly
        let canSaveForApproval = isUnattended && approvalLevel != .readOnly && holdingBroker != nil
        let toolNamesItCanSave = canSaveForApproval ? HeldActionPolicy.toolNamesThatCanWait : []

        if !onlyReads, let buddy {
            return BuddyRunToolkitBuilder.toolkit(
                forBuddyWithID: buddy.id,
                modelSendsDataOffThisMachine: modelSendsDataOffThisMachine,
                toolAccess: toolAccess,
                // An automation never asks another buddy: no chains, no hidden cloud hop.
                delegation: nil
            )
        }
        if !onlyReads, toolAccess == nil {
            return AgentRunToolkit(excludedToolNames: excludedToolNames, additionalTools: fileTools)
        }

        let jobAllowsTool: @Sendable (String) -> Bool = { toolName in
            BuddyToolAccessPolicy.isPermitted(
                toolNamed: toolName, access: toolAccess, modelSendsDataOffThisMachine: modelSendsDataOffThisMachine
            )
        }
        let refusalForCall: @Sendable (String, JSONValue) -> String? = { toolName, toolInput in
            BuddyToolAccessPolicy.appRefusalReason(toolName: toolName, toolInput: toolInput, access: toolAccess)
        }

        guard onlyReads else {
            return AgentRunToolkit(
                excludedToolNames: excludedToolNames,
                permitsRegistryTool: jobAllowsTool,
                refusalForCall: refusalForCall,
                alwaysOffersComposioTools: toolAccess?.allowsServer(named: ComposioAccountStore.serverId) ?? false,
                additionalTools: fileTools
            )
        }

        return AgentRunToolkit(
            excludedToolNames: excludedToolNames,
            // The registry is main-actor; the run loop asks from the main actor.
            permitsRegistryTool: { toolName in
                if toolNamesItCanSave.contains(toolName) { return jobAllowsTool(toolName) }
                let toolFacts = MainActor.assumeIsolated {
                    (
                        requiresConfirmation: AgentToolRegistry.shared.requiresConfirmation(forToolNamed: toolName),
                        // An unknown tool declares nothing, so it is treated as writing.
                        isReadOnly: AgentToolRegistry.shared.metadata(forToolNamed: toolName)?.readOnly ?? false,
                        readsLocalOrAccountData: AgentToolRegistry.shared.metadata(forToolNamed: toolName).map { $0.dataSource != .none } ?? true
                    )
                }
                return AutomationToolPolicy.permitsToolInUnattendedRun(
                    toolName: toolName,
                    requiresConfirmation: toolFacts.requiresConfirmation,
                    isReadOnly: toolFacts.isReadOnly,
                    readsLocalOrAccountData: toolFacts.readsLocalOrAccountData,
                    // With the user there, a cloud model reads what it could before.
                    runsOffThisMachine: isUnattended && modelSendsDataOffThisMachine
                ) && jobAllowsTool(toolName)
            },
            refusalForCall: refusalForCall,
            // No per-buddy memory tools: an unattended run reads data nobody vetted, and what it
            // writes would shape every later prompt.
            additionalTools: fileTools,
            permissionBroker: canSaveForApproval ? holdingBroker : nil
        )
    }
}
