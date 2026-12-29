//
//  AutomationNotesEditor.swift
//  leanring-buddy
//
//  A job's own notes ("skip the band calendar"), listed on its row with a field to add one. Saved
//  as they are changed; each run is given them (`AutomationNotes`).
//

import SwiftUI

struct AutomationNotesEditor: View {
    let automationID: UUID

    @ObservedObject private var jobNotes = AutomationNotes.store
    @State private var newNoteText = ""

    private var notes: [String] { jobNotes.facts(ofBuddyWithID: automationID) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Notes")
                .font(WispFont.callout)
                .foregroundStyle(WispColor.textTertiary)
            ForEach(notes, id: \.self) { note in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(note)
                        .font(WispFont.callout)
                        .foregroundStyle(WispColor.textSecondary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button {
                        jobNotes.forgetExactFact(note, forBuddyWithID: automationID)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(WispColor.textTertiary)
                            .frame(width: 20, height: 20)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .pointerCursor()
                    .help("Remove note")
                    .accessibilityLabel("Remove note: \(note)")
                }
            }
            TextField("Add a note, like “skip the band calendar”", text: $newNoteText)
                .textFieldStyle(.plain)
                .font(WispFont.callout)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(WispColor.surface3.opacity(0.5)))
                .onSubmit(addNote)
                .accessibilityLabel("Add a note")
        }
    }

    private func addNote() {
        jobNotes.remember(newNoteText, forBuddyWithID: automationID)
        newNoteText = ""
    }
}
