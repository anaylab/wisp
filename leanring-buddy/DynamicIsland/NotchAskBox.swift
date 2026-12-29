//
//  NotchAskBox.swift
//  leanring-buddy
//
//  The box in the notch and under an answer. Until it is clicked it only looks like a text field: the
//  click is what lets its panel take the keyboard (`NotchPanel.takeKeyboard`), so hovering the notch
//  or reading an answer never pulls typing away from the user's app. Return asks; what was typed is
//  kept if the panel closes first.
//

import AppKit
import Combine
import SwiftUI

/// One box's text and whether it has the keyboard.
@MainActor
final class AskBoxModel: ObservableObject {
    @Published var isTyping = false
    /// Kept when the panel closes, so a stray click loses nothing.
    @Published var draftText = ""
    /// Set by the window controller, since typing means its panel becomes the key window.
    var beginTyping: (() -> Void)?
    var endTyping: (() -> Void)?
}

struct NotchAskBox: View {
    @ObservedObject var model: AskBoxModel
    let placeholder: String
    let onSubmit: (String) -> Void

    @FocusState private var isFocused: Bool

    private var trimmedText: String { model.draftText.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            Group {
                if model.isTyping {
                    TextField(placeholder, text: $model.draftText, axis: .vertical)
                        .textFieldStyle(.plain)
                        .lineLimit(1...4)
                        .foregroundColor(WispColor.Island.textPrimary)
                        .focused($isFocused)
                        .onSubmit(submit)
                        .task {
                            // The field can only take the cursor once the panel is the key window.
                            try? await Task.sleep(for: .milliseconds(30))
                            isFocused = true
                            // Focusing selects a kept draft, and the next key would replace it.
                            guard !model.draftText.isEmpty else { return }
                            try? await Task.sleep(for: .milliseconds(30))
                            guard let editor = NSApp.keyWindow?.firstResponder as? NSTextView else { return }
                            editor.setSelectedRange(NSRange(location: (editor.string as NSString).length, length: 0))
                        }
                } else {
                    Button { model.beginTyping?() } label: {
                        Text(model.draftText.isEmpty ? placeholder : model.draftText)
                            .lineLimit(4)
                            .multilineTextAlignment(.leading)
                            .foregroundColor(model.draftText.isEmpty ? WispColor.Island.textSecondary : WispColor.Island.textPrimary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .pointerStyle(.horizontalText)
                    .accessibilityLabel(placeholder)
                    .accessibilityHint("Click to type")
                }
            }
            .font(.system(size: 13))
            .padding(.vertical, 5)

            Button(action: submit) {
                Image(systemName: "arrow.up")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(trimmedText.isEmpty ? WispColor.Island.textTertiary : WispColor.Island.prominentText)
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(trimmedText.isEmpty ? WispColor.Island.controlFill : WispColor.Island.prominentFill))
                    .contentShape(Circle())
            }
            .buttonStyle(PressableScaleButtonStyle())
            .disabled(trimmedText.isEmpty)
            .pointerCursor(isEnabled: !trimmedText.isEmpty)
            .accessibilityLabel("Send")
        }
        .padding(.leading, 14)
        .padding(.trailing, 5)
        .padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(WispColor.Island.controlFill))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(WispColor.Island.textTertiary, lineWidth: 1)
                .opacity(model.isTyping ? 1 : 0)
        )
    }

    private func submit() {
        let question = trimmedText
        guard !question.isEmpty else { return }
        model.draftText = ""
        onSubmit(question)
    }
}
