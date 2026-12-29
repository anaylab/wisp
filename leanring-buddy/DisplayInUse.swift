//
//  DisplayInUse.swift
//  leanring-buddy
//
//  Which one of several displays a question is about, so a cloud model is sent that one and not
//  every screen on the desk. Pure; `CompanionScreenCaptureUtility` supplies the frames.
//

import CoreGraphics
import Foundation

enum DisplayInUse {
    /// Index into `displayFrames` (AppKit coordinates, as are the other frames).
    ///
    /// Spoken questions go by the pointer. Typed ones go by the front window, because the pointer was
    /// just on Wisp's own box. A selected part of the screen beats both.
    static func index(
        displayFrames: [CGRect],
        pointerDisplayIndex: Int?,
        frontWindowFrame: CGRect?,
        selectedDisplayFrame: CGRect?,
        goesByPointer: Bool
    ) -> Int {
        if let selectedDisplayFrame, let index = displayFrames.firstIndex(of: selectedDisplayFrame) { return index }
        let windowDisplayIndex = frontWindowFrame.flatMap { displayIndex(holdingMostOf: $0, in: displayFrames) }
        return (goesByPointer
            ? pointerDisplayIndex ?? windowDisplayIndex
            : windowDisplayIndex ?? pointerDisplayIndex) ?? 0
    }

    /// Whether the user named a display other than the one they are on, which sends them all.
    static func asksAboutOtherDisplays(_ question: String) -> Bool {
        let text = question.lowercased()
        return [
            #"\b(my|the|your) (other|second|2nd|secondary|external|left|right|third) (screen|display|monitor)s?\b"#,
            #"\b(both|all|all of|both of) (my |the |your )(screens|displays|monitors)\b"#,
            #"\bboth (screens|displays|monitors)\b"#,
        ].contains { text.range(of: $0, options: .regularExpression) != nil }
    }

    /// The picture's label when others were left out, so the model doesn't guess about them.
    static func label(leavingOut otherDisplayCount: Int) -> String {
        "the screen the user is using (\(otherDisplayCount) other screen\(otherDisplayCount == 1 ? "" : "s") not attached; "
            + "if they need another one, ask them to say \"my other screen\")"
    }

    private static func displayIndex(holdingMostOf window: CGRect, in displayFrames: [CGRect]) -> Int? {
        let areas = displayFrames.map { frame -> CGFloat in
            let overlap = frame.intersection(window)
            return overlap.isNull ? 0 : overlap.width * overlap.height
        }
        guard let largest = areas.max(), largest > 0 else { return nil }
        return areas.firstIndex(of: largest)
    }
}
