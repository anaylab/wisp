//
//  AutomationDraftCardView.swift
//  leanring-buddy
//
//  The one editable card every setup path ends on: "say it", a template, "save as automation"
//  on a History answer, or editing an existing automation. Five chips (when, from, to, who,
//  tell me) each open a small editor; anything the parser had to guess is drawn in the
//  warning tint with its reason underneath, and clears the moment the user looks at it and
//  changes it. Test run shows what a run would produce and writes nothing. Nothing is saved
//  or switched on until Save.
//

import SwiftUI

struct AutomationDraftCardView: View {
    let onSave: (Automation) -> Void
    let onCancel: () -> Void
    /// Set when editing, so Save updates the same automation instead of adding a copy.
    let existingAutomationID: UUID?

    @State private var draft: AutomationDraft
    @State private var openChipField: AutomationDraftField?
    @State private var testResult: AutomationTestResult?
    @State private var isTesting = false

    @State private var isModelEditorOpen = false
    @State private var isToolsEditorOpen = false
    @State private var isApprovalEditorOpen = false

    @ObservedObject private var buddyStore = BuddyStore.shared
    @ObservedObject private var buddiesPreference = WispBuddiesPreference.shared
    @ObservedObject private var jobNotes = AutomationNotes.store

    init(
        draft: AutomationDraft,
        onSave: @escaping (Automation) -> Void,
        onCancel: @escaping () -> Void,
        existingAutomationID: UUID? = nil,
        initiallyOpenField: AutomationDraftField? = nil
    ) {
        _draft = State(initialValue: draft)
        _openChipField = State(initialValue: initiallyOpenField)
        self.onSave = onSave
        self.onCancel = onCancel
        self.existingAutomationID = existingAutomationID
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            nameAndInstruction
            chipRow
            notesBlock
            threadNote
            filesRow
            cloudDataBlock
            if let testResult {
                testResultBlock(testResult)
            }
            footer
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .wispBentoSurface()
        .animation(WispMotion.smooth, value: testResult)
        .animation(WispMotion.smooth, value: draft.uncertainFields)
    }

    // MARK: - Name and instruction

    private var nameAndInstruction: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: draft.symbolName ?? AutomationSymbolPolicy.symbolName(
                    source: draft.source, action: draft.action, outputs: draft.outputs
                ))
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(WispColor.accentText)
                .frame(width: 28, height: 28)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(WispColor.accentText.opacity(0.14)))

                TextField("Name it", text: nameBinding)
                    .textFieldStyle(.plain)
                    .font(WispFont.headline)
                    .foregroundStyle(WispColor.textPrimary)
            }

            if case .askBuddy(let instruction) = draft.action {
                ZStack(alignment: .topLeading) {
                    TextEditor(text: instructionBinding(currentInstruction: instruction))
                        .font(WispFont.body)
                        .scrollContentBackground(.hidden)
                        .padding(6)
                        .frame(minHeight: 64, maxHeight: 120)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(WispColor.surface3.opacity(0.5)))
                    if instruction.isEmpty {
                        Text("What should it do? Use {blank|default} for a value you fill in when you run it.")
                            .font(WispFont.body)
                            .foregroundStyle(WispColor.textTertiary)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 14)
                            .allowsHitTesting(false)
                    }
                }
            } else {
                Text(AutomationDisplayText.actionDetail(draft.action))
                    .font(WispFont.callout)
                    .foregroundStyle(WispColor.textSecondary)
            }
        }
    }

    // MARK: - Chips

    private var chipRow: some View {
        AutomationChipFlowLayout {
            AutomationChipButton(
                fieldTitle: "When",
                valueText: AutomationDisplayText.triggerSummary(draft.trigger),
                symbolName: AutomationTriggerKind(trigger: draft.trigger).symbolName,
                isUncertain: draft.uncertainFields.contains(.trigger),
                isEditorOpen: openBinding(for: .trigger)
            ) {
                AutomationTriggerEditor(trigger: triggerBinding, isTimingManagedElsewhere: draft.action.isManagedByJobsEngine)
            }

            if case .askBuddy = draft.action {
                AutomationChipButton(
                    fieldTitle: "From",
                    valueText: AutomationDisplayText.sourceSummary(draft.source),
                    symbolName: AutomationDisplayText.sourceSymbolName(draft.source),
                    isUncertain: draft.uncertainFields.contains(.source),
                    isEditorOpen: openBinding(for: .source)
                ) {
                    AutomationSourceEditor(source: sourceBinding)
                }
            }

            AutomationChipButton(
                fieldTitle: "To",
                valueText: AutomationDisplayText.outputsSummary(draft.outputs),
                symbolName: "tray.and.arrow.down",
                isUncertain: draft.uncertainFields.contains(.output),
                isEditorOpen: openBinding(for: .output)
            ) {
                AutomationOutputEditor(outputs: outputsBinding)
            }

            if !buddiesPreference.isHidden {
                AutomationChipButton(
                    fieldTitle: "Who",
                    valueText: ownerName,
                    symbolName: "person.crop.circle",
                    isUncertain: draft.uncertainFields.contains(.buddy),
                    isEditorOpen: openBinding(for: .buddy)
                ) {
                    AutomationBuddyEditor(buddyID: buddyBinding)
                }
            }

            if case .askBuddy = draft.action {
                AutomationChipButton(
                    fieldTitle: "Model",
                    valueText: AutomationDisplayText.modelSummary(settings),
                    symbolName: "cpu",
                    isUncertain: settings.modelProblem != nil,
                    isEditorOpen: $isModelEditorOpen
                ) {
                    AutomationModelEditor(modelChoice: modelBinding)
                }

                AutomationChipButton(
                    fieldTitle: "Tools",
                    valueText: BuddyToolAccessPolicy.summary(of: settings.toolAccess),
                    symbolName: "wrench.and.screwdriver",
                    isEditorOpen: $isToolsEditorOpen
                ) {
                    BuddyToolAccessEditor(
                        toolAccess: toolAccessBinding,
                        modelSendsDataOffThisMachine: cloudProvider != nil,
                        startsExpanded: true
                    )
                }

                AutomationChipButton(
                    fieldTitle: "May do",
                    valueText: AutomationDisplayText.approvalLevelTitle(approvalLevelBinding.wrappedValue),
                    symbolName: "hand.raised",
                    isEditorOpen: $isApprovalEditorOpen
                ) {
                    AutomationApprovalLevelEditor(
                        approvalLevel: approvalLevelBinding,
                        isStartedByUser: draft.trigger == .manual,
                        hasNothingToAskAbout: !HeldActionPolicy.toolNamesThatCanWait.contains {
                            BuddyToolAccessPolicy.isPermitted(
                                toolNamed: $0, access: settings.toolAccess, modelSendsDataOffThisMachine: cloudProvider != nil
                            )
                        }
                    )
                }
            }

            AutomationChipButton(
                fieldTitle: "Tell me",
                valueText: AutomationDisplayText.notifyTitle(draft.notify),
                symbolName: "bell",
                isUncertain: draft.uncertainFields.contains(.notify),
                isEditorOpen: openBinding(for: .notify)
            ) {
                AutomationNotifyEditor(notifyPolicy: notifyBinding)
            }
        }
    }

    private var ownerName: String {
        ownerBuddy?.name ?? "Wisp"
    }

    // MARK: - Notes (why a chip is highlighted)

    @ViewBuilder
    private var notesBlock: some View {
        let highlightedNotes = AutomationDraftField.allCases.compactMap { field -> (AutomationDraftField, String)? in
            guard draft.uncertainFields.contains(field), let note = draft.notes[field] else { return nil }
            return (field, note)
        }
        if !highlightedNotes.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(highlightedNotes, id: \.0) { _, note in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: "exclamationmark.circle")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(WispColor.warningText)
                        Text(note)
                            .font(WispFont.callout)
                            .foregroundStyle(WispColor.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .transition(.opacity)
        }
    }

    // MARK: - "This leaves your Mac"

    private var ownerBuddy: WispBuddy? {
        draft.buddyID.flatMap { buddyStore.buddy(withID: $0) }
    }

    /// What the job would run with if saved now.
    private var settings: ResolvedAutomationSettings {
        AutomationSettingsResolver.resolve(draft.settings, buddy: ownerBuddy)
    }

    private var cloudProvider: BuddyChatProviderKind? {
        settings.cloudProvider(wispProvider: BuddyChatProviderSelection.current)
    }

    private var readsPrivateData: Bool {
        AutomationCloudPrivacy.readsPrivateDataForModel(source: draft.source, trigger: draft.trigger, action: draft.action)
    }

    private var hasNotes: Bool {
        guard case .askBuddy = draft.action, let existingAutomationID else { return false }
        return !jobNotes.facts(ofBuddyWithID: existingAutomationID).isEmpty
    }

    private var hasFiles: Bool { AutomationDisplayText.filesSummary(draft.settings) != nil }

    /// The files picked for this job when Buddies were hidden. It can give them up here.
    @ViewBuilder
    private var filesRow: some View {
        if case .askBuddy = draft.action, let filesSummary = AutomationDisplayText.filesSummary(draft.settings) {
            HStack(spacing: 8) {
                Text("Can read \(filesSummary)")
                    .font(WispFont.callout)
                    .foregroundStyle(WispColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button("Stop") {
                    draft.settings?.filesBuddyID = nil
                    testResult = nil
                }
                .buttonStyle(WispPillButtonStyle(isProminent: false))
                .controlSize(.small)
                .pointerCursor()
                .accessibilityLabel("Stop letting it read these files")
            }
        }
    }

    /// The private things this job would send, named for the card.
    private var privateDataSummary: String {
        var parts: [String] = []
        if readsPrivateData {
            parts.append(draft.source.isSensitiveForCloudModels
                ? AutomationDisplayText.sourceSummary(draft.source)
                : "What starts it, or the clipboard")
        }
        if hasNotes { parts.append(parts.isEmpty ? "This job's notes" : "this job's notes") }
        if hasFiles { parts.append(parts.isEmpty ? "This job's files" : "this job's files") }
        return parts.joined(separator: " and ")
    }

    /// Asked per provider: the engine refuses the source, and leaves out the notes, until the user
    /// has said yes to this one.
    @ViewBuilder
    private var cloudDataBlock: some View {
        if let cloudProvider, readsPrivateData || hasNotes || hasFiles {
            let isAllowed = AutomationCloudPrivacy.isAcknowledged(draft.acknowledgedProvider, forProviderID: cloudProvider.rawValue)
            VStack(alignment: .leading, spacing: 6) {
                Label("This leaves your Mac", systemImage: "icloud.and.arrow.up")
                    .font(WispFont.bodyMedium)
                    .foregroundStyle(WispColor.warningText)
                Text("\(privateDataSummary) would go to \(cloudProvider.displayName) each run.")
                    .font(WispFont.callout)
                    .foregroundStyle(WispColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Toggle("Allow this", isOn: Binding(
                    get: { isAllowed },
                    set: { isNowAllowed in
                        draft.acknowledgedProvider = isNowAllowed ? cloudProvider.rawValue : nil
                        draft.acknowledgedSourceLeavesMac = isNowAllowed
                    }
                ))
                .toggleStyle(.switch)
                .controlSize(.small)
                .pointerCursor()
                if !isAllowed {
                    Text(readsPrivateData ? "Until you allow it, this job won't run." : "Until you allow it, it runs without them.")
                        .font(WispFont.caption)
                        .foregroundStyle(WispColor.textTertiary)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(WispColor.warning.opacity(0.10)))
        }
    }

    /// Why "Buddy's thread" won't do anything as the job is set up now.
    @ViewBuilder
    private var threadNote: some View {
        if !buddiesPreference.isHidden, case .askBuddy = draft.action, draft.outputs.contains(.buddyThreadMessage),
           !AutomationSettingsResolver.sharesProvider(settings: settings, buddy: ownerBuddy, wispProvider: BuddyChatProviderSelection.current) {
            Text(ownerBuddy.map { "\($0.name) uses a different model, so the answer won't go in its chat." }
                 ?? "Pick a buddy under Who to file the answer in its chat.")
                .font(WispFont.callout)
                .foregroundStyle(WispColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Test run

    @ViewBuilder
    private func testResultBlock(_ result: AutomationTestResult) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "flask")
                    .font(.system(size: 10, weight: .semibold))
                Text("Test run · nothing was written")
                    .font(WispFont.caption)
            }
            .foregroundStyle(WispColor.textTertiary)

            if let problem = result.problem {
                Text(problem)
                    .font(WispFont.callout)
                    .foregroundStyle(WispColor.warningText)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(result.previewText)
                    .font(WispFont.body)
                    .foregroundStyle(WispColor.textPrimary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                if !result.wouldWrite.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("A real run would also")
                            .font(WispFont.caption)
                            .foregroundStyle(WispColor.textTertiary)
                        ForEach(result.wouldWrite, id: \.self) { writeDescription in
                            Text("• \(writeDescription)")
                                .font(WispFont.callout)
                                .foregroundStyle(WispColor.textSecondary)
                        }
                    }
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(WispColor.surface3.opacity(0.5)))
        .transition(.opacity)
    }

    private func runTest() {
        var draftToTest = draft
        if buddiesPreference.isHidden { draftToTest.outputs.removeAll { $0 == .buddyThreadMessage } }
        isTesting = true
        Task {
            let result = await AutomationEngine.shared.testRun(draftToTest, existingAutomationID: existingAutomationID)
            testResult = result
            isTesting = false
        }
    }

    // MARK: - Footer

    private var blockingProblems: [String] {
        var problems = draft.problemsBlockingSave()
        let hasUnresolvedGuess = draft.uncertainFields.contains(.trigger) || draft.uncertainFields.contains(.output)
        if problems.isEmpty && hasUnresolvedGuess {
            problems.append("Check the highlighted part first.")
        }
        return problems
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !blockingProblems.isEmpty {
                Text(blockingProblems.joined(separator: " "))
                    .font(WispFont.caption)
                    .foregroundStyle(WispColor.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                Button {
                    runTest()
                } label: {
                    HStack(spacing: 5) {
                        if isTesting {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "flask")
                        }
                        Text("Test run")
                    }
                }
                .buttonStyle(WispPillButtonStyle(isProminent: false))
                .controlSize(.small)
                .disabled(isTesting || !draft.problemsBlockingSave().isEmpty)
                .pointerCursor(isEnabled: !isTesting)

                Spacer(minLength: 0)

                Button("Cancel", action: onCancel)
                    .buttonStyle(WispPillButtonStyle(isProminent: false))
                    .controlSize(.small)
                    .keyboardShortcut(.cancelAction)
                    .pointerCursor()

                Button(existingAutomationID == nil ? "Save" : "Save changes") {
                    onSave(draft.makeAutomation(id: existingAutomationID ?? UUID(), now: Date()))
                }
                .buttonStyle(WispPillButtonStyle())
                .controlSize(.small)
                .disabled(!draft.isReadyToSave)
                .pointerCursor(isEnabled: draft.isReadyToSave)
            }
        }
    }

    // MARK: - Bindings

    /// An edit means the user looked at the part, so it stops being a guess.
    private func markResolved(_ field: AutomationDraftField) {
        draft.uncertainFields.remove(field)
        draft.notes[field] = nil
        testResult = nil
    }

    private func openBinding(for field: AutomationDraftField) -> Binding<Bool> {
        Binding(
            get: { openChipField == field },
            set: { isOpen in openChipField = isOpen ? field : (openChipField == field ? nil : openChipField) }
        )
    }

    private var nameBinding: Binding<String> {
        Binding(get: { draft.name }, set: { draft.name = $0; markResolved(.name) })
    }

    private func instructionBinding(currentInstruction: String) -> Binding<String> {
        Binding(get: { currentInstruction }, set: { draft.action = .askBuddy(instruction: $0); testResult = nil })
    }

    private var triggerBinding: Binding<AutomationTrigger> {
        Binding(get: { draft.trigger }, set: { draft.trigger = $0; markResolved(.trigger) })
    }

    private var sourceBinding: Binding<AutomationSource> {
        Binding(get: { draft.source }, set: { draft.source = $0; markResolved(.source) })
    }

    private var outputsBinding: Binding<[AutomationOutput]> {
        Binding(get: { draft.outputs }, set: { draft.outputs = $0; markResolved(.output) })
    }

    private var buddyBinding: Binding<UUID?> {
        Binding(get: { draft.buddyID }, set: { newBuddyID in
            guard newBuddyID != draft.buddyID else { return }
            // A new buddy brings its own model and limits, shown in the chips beside it. Going back
            // to Wisp keeps what's there, so it never loosens a limit by itself.
            var updatedSettings = ownSettings
            draft.buddyID = newBuddyID
            if let ownerBuddy {
                updatedSettings.setModelChoice(ownerBuddy.modelChoice)
                updatedSettings.setToolAccess(ownerBuddy.toolAccess)
            }
            draft.settings = updatedSettings
            markResolved(.buddy)
        })
    }

    /// The draft's settings, filled in from the buddy the first time one part is changed so the
    /// other part isn't lost.
    private var ownSettings: AutomationJobSettings {
        draft.settings ?? ownerBuddy.map(AutomationSettingsResolver.settings(ofBuddy:)) ?? AutomationJobSettings()
    }

    private var modelBinding: Binding<BuddyModelChoice?> {
        Binding(get: { settings.modelChoice }, set: { newModelChoice in
            var updatedSettings = ownSettings
            updatedSettings.setModelChoice(newModelChoice)
            draft.settings = updatedSettings
            testResult = nil
        })
    }

    private var toolAccessBinding: Binding<BuddyToolAccess?> {
        Binding(get: { settings.toolAccess }, set: { newToolAccess in
            var updatedSettings = ownSettings
            updatedSettings.setToolAccess(newToolAccess)
            draft.settings = updatedSettings
            testResult = nil
        })
    }

    private var approvalLevelBinding: Binding<AutomationApprovalLevel> {
        Binding(get: {
            AutomationSettingsResolver.approvalLevel(settings: draft.settings, trigger: draft.trigger)
        }, set: { newLevel in
            var updatedSettings = ownSettings
            updatedSettings.approvalLevel = newLevel
            draft.settings = updatedSettings
            testResult = nil
        })
    }

    private var notifyBinding: Binding<AutomationNotifyPolicy> {
        Binding(get: { draft.notify }, set: { draft.notify = $0; markResolved(.notify) })
    }
}

extension AutomationAction {
    /// Canvas sync and the daily checklist keep their own timers in JobsEngine.
    var isManagedByJobsEngine: Bool {
        switch self {
        case .syncCanvas, .buildDailyChecklist: return true
        case .askBuddy, .proposeStudyBlocks, .replayLearnedShortcut: return false
        }
    }
}
