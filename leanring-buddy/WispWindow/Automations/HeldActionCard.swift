//
//  HeldActionCard.swift
//  leanring-buddy
//
//  An action a job saved for the user's OK: the same confirmation card and editable fields as a
//  live question, in the window's own colours, with Allow and No. Shown in Today's "Needs you" and
//  on the job. Clicks only: a spoken "yes" answers a live card, never one of these.
//

import SwiftUI

struct HeldActionCard: View {
    let heldAction: HeldAction
    /// On Today, where the card stands apart from its job.
    let showsJobName: Bool

    @ObservedObject private var automationStore = AutomationStore.shared
    @State private var editedTexts: [String: String] = [:]
    @State private var isSayingNo = false
    @State private var noteText = ""
    @State private var problemText: String?

    private var isWaiting: Bool { heldAction.state == .waiting }
    private var isMessage: Bool { heldAction.toolName == MessagingToolNames.sendIMessage }

    private var editableFields: [EditableConfirmationField] {
        isWaiting ? EditableConfirmationFields.editableFields(forToolNamed: heldAction.toolName, toolInput: heldAction.toolInput) : []
    }

    private var card: GlanceCard? {
        if heldAction.toolName == EditableConfirmationFields.createReminderToolName { return reminderCard }
        return ToolConfirmationCardBuilder.confirmationCard(
            forToolNamed: heldAction.toolName, toolInput: heldAction.toolInput, agentWorkingDirectoryPath: nil
        ).map { EditableConfirmationFields.card($0, hidingRowsShownBy: editableFields) }
    }

    /// The builder has no reminder card (a live one shows the raw call), and the due time and list
    /// must be visible before saying yes. The title is in the field below.
    private var reminderCard: GlanceCard {
        var rows: [GlanceKeyValuePair] = []
        if !isWaiting, let title = ToolCallInspection.stringValue(forAnyOf: ["title"], in: heldAction.toolInput) {
            rows.append(GlanceKeyValuePair(key: "Title", value: title, tone: .neutral))
        }
        let dueText = ToolCallInspection.stringValue(forAnyOf: ["due"], in: heldAction.toolInput)
        let dueDate = dueText.flatMap { ReminderDueDateParser.parse($0) }
        let whenText = dueDate.map {
            $0.date.formatted(date: .abbreviated, time: $0.includesTimeOfDay ? .shortened : .omitted)
        } ?? dueText ?? "No time"
        rows.append(GlanceKeyValuePair(key: "When", value: whenText, tone: .neutral))
        rows.append(GlanceKeyValuePair(
            key: "List", value: ToolCallInspection.stringValue(forAnyOf: ["list"], in: heldAction.toolInput) ?? "Your default list", tone: .neutral
        ))
        return GlanceCard(blocks: [
            .header(title: "New Reminder", iconName: "checklist", trailingText: "Reminders"), .keyValue(pairs: rows),
        ])
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Redrawn each minute: a card can wait for a day with the page left open.
            TimelineView(.everyMinute) { _ in
                Text(sourceLine)
                    .font(WispFont.caption)
                    .foregroundStyle(WispColor.textTertiary)
            }
            if let card { GlanceCardView(card: card) }
            ForEach(editableFields) { field in
                textField(field)
            }
            switch heldAction.state {
            case .waiting:
                if isSayingNo { noteRow } else { answerRow }
            case .running:
                ProgressView().controlSize(.small)
            case .mayHaveHappened:
                mayHaveHappenedRow
            }
            if let problemText {
                Text(problemText)
                    .font(WispFont.callout)
                    .foregroundStyle(WispColor.warningText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: WispBentoMetrics.cornerRadius, style: .continuous)
                .fill(WispColor.warning.opacity(0.09))
        )
        .overlay(
            RoundedRectangle(cornerRadius: WispBentoMetrics.cornerRadius, style: .continuous)
                .strokeBorder(WispColor.warning.opacity(0.3), lineWidth: 1)
        )
        .animation(WispMotion.quick, value: isSayingNo)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(AutomationDisplayText.heldActionTitle(toolName: heldAction.toolName)). \(heldAction.state.statusText)")
    }

    private var sourceLine: String {
        let jobName = showsJobName ? automationStore.automation(withID: heldAction.automationID)?.name : nil
        let expiryText = isWaiting ? "Expires \(AutomationDisplayText.midSentence(AutomationDisplayText.whenText(heldAction.expiresAt)))" : nil
        return [jobName, "Prepared \(AutomationDisplayText.midSentence(AutomationDisplayText.agoText(heldAction.createdAt)))", expiryText]
            .compactMap { $0 }.joined(separator: " · ")
    }

    private func textField(_ field: EditableConfirmationField) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(field.label)
                .font(WispFont.caption)
                .foregroundStyle(WispColor.textTertiary)
            TextField(field.label, text: Binding(
                get: { editedTexts[field.argumentKey] ?? field.originalText },
                set: { editedTexts[field.argumentKey] = $0 }
            ), axis: field.isMultiline ? .vertical : .horizontal)
                .textFieldStyle(.plain)
                .font(WispFont.body)
                .foregroundStyle(WispColor.textPrimary)
                .lineLimit(field.isMultiline ? 1...8 : 1...1)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(WispColor.surface3))
                .accessibilityLabel("\(field.label), editable")
        }
    }

    /// A field cleared by the user would otherwise run with the original words.
    private var hasEmptyField: Bool {
        editedTexts.values.contains { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    private var answerRow: some View {
        HStack(spacing: 8) {
            Spacer(minLength: 0)
            Button("No") { isSayingNo = true }
                .buttonStyle(WispPillButtonStyle(isProminent: false))
                .controlSize(.small)
                .pointerCursor()
            Button(isMessage ? "Send" : "Add") {
                Task { problemText = await HeldActionApprover.allow(actionID: heldAction.id, editedTexts: editedTexts) }
            }
            .buttonStyle(WispPillButtonStyle())
            .controlSize(.small)
            .disabled(hasEmptyField)
            .pointerCursor(isEnabled: !hasEmptyField)
        }
    }

    private var noteRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Anything to do differently next time? (optional)", text: $noteText)
                .textFieldStyle(.plain)
                .font(WispFont.callout)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(WispColor.surface3))
                .onSubmit(decline)
                .accessibilityLabel("Note for next time, optional")
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                Button("Back") { isSayingNo = false }
                    .buttonStyle(WispPillButtonStyle(isProminent: false))
                    .controlSize(.small)
                    .pointerCursor()
                Button(isMessage ? "Don't send" : "Don't add", action: decline)
                    .buttonStyle(WispPillButtonStyle())
                    .controlSize(.small)
                    .pointerCursor()
            }
        }
    }

    private func decline() {
        HeldActionApprover.decline(actionID: heldAction.id, note: noteText)
    }

    private var mayHaveHappenedRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("This may have happened. Check before trying again.")
                .font(WispFont.callout)
                .foregroundStyle(WispColor.warningText)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button("Dismiss") { HeldActionStore.shared.resolve(actionID: heldAction.id, as: .unknown) }
                .buttonStyle(WispPillButtonStyle(isProminent: false))
                .controlSize(.small)
                .pointerCursor()
        }
    }
}

/// One job's waiting actions, and any the user allowed that didn't happen.
struct HeldActionList: View {
    let automationID: UUID
    @ObservedObject private var heldActionStore = HeldActionStore.shared

    var body: some View {
        let actions = heldActionStore.actions(ofAutomationWithID: automationID)
        let problems = heldActionStore.results(ofAutomationWithID: automationID).filter(\.needsLook)
        if !actions.isEmpty || !problems.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(actions) { HeldActionCard(heldAction: $0, showsJobName: false) }
                ForEach(problems) { problem in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("\(AutomationDisplayText.heldActionTitle(toolName: problem.toolName)): \(AutomationDisplayText.heldActionResultText(problem))")
                            .font(WispFont.callout)
                            .foregroundStyle(WispColor.warningText)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        Button("Dismiss") { heldActionStore.markSeen(resultID: problem.id) }
                            .buttonStyle(WispPillButtonStyle(isProminent: false))
                            .controlSize(.small)
                            .pointerCursor()
                    }
                }
            }
            .padding(.bottom, 12)
        }
    }
}
