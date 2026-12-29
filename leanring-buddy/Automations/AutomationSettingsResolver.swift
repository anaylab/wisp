//
//  AutomationSettingsResolver.swift
//  leanring-buddy
//
//  Turns a job's saved settings into the types a run uses: which model, which tools, and whether
//  the run may continue its buddy's chat. Order: the job's own settings, else its buddy's (a job
//  saved before it had any), else Wisp's.
//
//  Settings are read as a whole. Once a job has its own, "same as Wisp" means Wisp, never the
//  buddy, so changing or deleting a buddy can't move a job to another model or widen its tools.
//

import Foundation

struct ResolvedAutomationSettings: Equatable {
    /// Nil = Wisp's own model.
    var modelChoice: BuddyModelChoice?
    /// Nil = no extra limit.
    var toolAccess: BuddyToolAccess?
    /// Set when the saved model is one this version doesn't know. The run fails with this rather
    /// than falling back to a model that may be in the cloud.
    var modelProblem: String?

    /// The cloud provider the run's text goes to; nil when it stays on this Mac.
    func cloudProvider(wispProvider: BuddyChatProviderKind) -> BuddyChatProviderKind? {
        let providerKind = modelChoice?.providerKind ?? wispProvider
        return providerKind.sendsScreenshotsOffThisMachine ? providerKind : nil
    }
}

enum AutomationSettingsResolver {
    static func resolve(_ settings: AutomationJobSettings?, buddy: WispBuddy?) -> ResolvedAutomationSettings {
        guard let settings else {
            return ResolvedAutomationSettings(modelChoice: buddy?.modelChoice, toolAccess: buddy?.toolAccess)
        }
        var resolved = ResolvedAutomationSettings()
        if let savedModel = settings.model {
            if let providerKind = BuddyChatProviderKind(rawValue: savedModel.providerKind) {
                resolved.modelChoice = BuddyModelChoice(
                    providerKind: providerKind,
                    claudeModel: savedModel.claudeModel.flatMap(AnthropicModelChoice.init(rawValue:))
                )
            } else {
                resolved.modelProblem = "This version of Wisp doesn't have this job's model. Edit the job and pick another."
            }
        }
        if let toolLimits = settings.toolLimits {
            resolved.toolAccess = BuddyToolAccess(
                allowedGroupIDs: Set(toolLimits.allowedGroupIDs),
                allowedAppSlugs: toolLimits.allowedAppSlugs.map(Set.init)
            )
        }
        return resolved
    }

    /// A job saved before it had a level: one the user starts keeps asking on the usual card, and
    /// anything that runs by itself only reads.
    static func approvalLevel(of automation: Automation) -> AutomationApprovalLevel {
        approvalLevel(settings: automation.settings, trigger: automation.trigger)
    }

    static func approvalLevel(settings: AutomationJobSettings?, trigger: AutomationTrigger) -> AutomationApprovalLevel {
        settings?.approvalLevel ?? (trigger == .manual ? .askMe : .readOnly)
    }

    static func settings(ofBuddy buddy: WispBuddy) -> AutomationJobSettings {
        var settings = AutomationJobSettings()
        settings.setModelChoice(buddy.modelChoice)
        settings.setToolAccess(buddy.toolAccess)
        return settings
    }

    /// Whether a run may read and add to its buddy's chat. Only when both use the same provider
    /// (or both stay on this Mac): otherwise a private chat would reach the job's provider, or a
    /// private answer the buddy's.
    static func continuesBuddyThread(
        outputs: [AutomationOutput],
        settings: ResolvedAutomationSettings,
        buddy: WispBuddy?,
        wispProvider: BuddyChatProviderKind
    ) -> Bool {
        outputs.contains(.buddyThreadMessage) && sharesProvider(settings: settings, buddy: buddy, wispProvider: wispProvider)
    }

    static func sharesProvider(
        settings: ResolvedAutomationSettings,
        buddy: WispBuddy?,
        wispProvider: BuddyChatProviderKind
    ) -> Bool {
        guard let buddy else { return false }
        return settings.cloudProvider(wispProvider: wispProvider)
            == ResolvedAutomationSettings(modelChoice: buddy.modelChoice).cloudProvider(wispProvider: wispProvider)
    }
}

extension AutomationJobSettings {
    mutating func setModelChoice(_ modelChoice: BuddyModelChoice?) {
        model = modelChoice.map { Model(providerKind: $0.providerKind.rawValue, claudeModel: $0.claudeModel?.rawValue) }
    }

    mutating func setToolAccess(_ toolAccess: BuddyToolAccess?) {
        toolLimits = toolAccess.map {
            ToolLimits(allowedGroupIDs: $0.allowedGroupIDs.sorted(), allowedAppSlugs: $0.allowedAppSlugs?.sorted())
        }
    }
}

/// A job's notes: `job-notes/<job id>.md`, the same format, limits and code as a buddy's memory.
/// Only the user (and the one-time copy) writes them; a run only reads them.
@MainActor
enum AutomationNotes {
    static let store = BuddyMemoryStore(
        memoryDirectoryURL: WispDemoMode.dataHome.appendingPathComponent("Library/Application Support/Wisp/job-notes")
    )
}
