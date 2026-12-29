//
//  ScreenQuestionPolicy.swift
//  leanring-buddy
//
//  Which questions send the screen to a cloud model straight away. Everything else goes without
//  it, and the model asks through `look_at_screen` when it can't answer blind.
//
//  Strict on purpose, unlike `LocalOllamaAPI.promptLikelyRefersToScreen`: a miss here costs one
//  more model call, while a wrong match sends the user's screen off this Mac for nothing.
//

import Foundation

enum ScreenQuestionPolicy {
    /// Whether the wording can only be about what is on screen.
    static func isClearlyAboutScreen(_ question: String) -> Bool {
        let text = question.lowercased().replacingOccurrences(of: "’", with: "'")
        return DisplayInUse.asksAboutOtherDisplays(text)
            || patterns.contains { text.range(of: $0, options: .regularExpression) != nil }
    }

    private static let thingsOnScreen = "page|tab|window|app|website|site|screen|error|message|email|document|doc|pdf|file|code|function|line|paragraph|sentence|text|article|chart|graph|diagram|table|image|picture|photo|video|question|problem|equation|button|icon|menu|dialog|popup|form|field|slide|spreadsheet"

    private static let patterns: [String] = [
        #"\b(my|the|this|your) screens?\b(?! time| protector| size)"#,
        #"\bon[- ]?screen\b"#,
        // "this page", "these errors"
        "\\b(this|these) (\(thingsOnScreen))s?\\b",
        // "what does this mean", "explain this", but not "what's this week like"
        #"\b(what's|what is|what are|what does|explain|summari[sz]e|translate|read|fix|solve|proofread|check|answer|describe|debug|help( me)? with|reply to|respond to|look at) (this|these)\b(?! (week|weekend|month|year|morning|afternoon|evening|time|season)\b)"#,
        #"\b(am i|i'm) looking at\b"#,
        #"\b(can|do) you see\b"#,
        // Pointing at a control.
        #"\bwhere (do|should|can) i (click|tap|press)\b"#,
        #"\b(point|pointing) (to|at|out)\b"#,
        #"\bwhere('s| is| are) the\b.*\b(button|icon|setting|settings|menu|tab|toolbar|sidebar)\b"#,
        #"\b(highlighted|selected) (text|part|line|word|words|cell|cells)\b"#,
    ]

    /// Beside a question that went without the screen, so the model neither guesses nor refuses.
    static let noteWhenModelCanLook = """
    [Automatic note from Wisp, not the user] The user's screen is not attached to this question. \
    If the question could be about something they are looking at (it mentions "it", "the second paragraph", "question 5", "my essay" \
    or anything else you can't place), call \(LookAtScreenTool.name) first instead of asking what they mean. \
    If you can answer without the screen, just answer, and don't mention the screen. Don't write tags with screen coordinates or ids unless you have looked.
    """

    /// The same when tools are off, so there is no way to look.
    static let noteWhenModelCannotLook = """
    [Automatic note from Wisp, not the user] The user's screen is not attached to this question. \
    If you need it to answer, ask them to say "look at my screen" with their question. Otherwise just answer.
    """
}
