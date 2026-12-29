//
//  WispBuddiesPreference.swift
//  leanring-buddy
//
//  Whether Buddies are hidden. Hiding removes them from the window, the notch and the menu bar,
//  and a job then runs as Wisp instead of as its buddy. Nothing is deleted: every buddy, chat,
//  note and file stays on disk, and Settings brings the page back.
//
//  Only two things hide them: confirming the one-time review (`BuddyToJobRunner`), or a new
//  install, which has no buddies to review.
//

import Combine
import Foundation

@MainActor
final class WispBuddiesPreference: ObservableObject {
    static let shared = WispBuddiesPreference()

    private nonisolated static let hiddenKey = "wisp.buddies.hidden"
    private static let reviewDismissedKey = "wisp.buddies.reviewDismissed"

    @Published private(set) var isHidden: Bool
    /// "Not now" on the review's banner. Settings still offers the review.
    @Published private(set) var isReviewDismissed: Bool

    private init() {
        isHidden = Self.isHiddenNow
        isReviewDismissed = UserDefaults.standard.bool(forKey: Self.reviewDismissedKey)
    }

    func setHidden(_ isNowHidden: Bool) {
        guard isNowHidden != isHidden else { return }
        // Saved first: a view redrawn by the change may read `isHiddenNow`.
        UserDefaults.standard.set(isNowHidden, forKey: Self.hiddenKey)
        isHidden = isNowHidden
    }

    func dismissReview() {
        UserDefaults.standard.set(true, forKey: Self.reviewDismissedKey)
        isReviewDismissed = true
    }

    /// Synchronous read for code that isn't a view.
    nonisolated static var isHiddenNow: Bool {
        UserDefaults.standard.bool(forKey: hiddenKey)
    }
}

extension BuddyStore {
    /// The buddy to show beside something it owns; nil while Buddies are hidden, so the caller
    /// falls back to Wisp's own symbol.
    func shownBuddy(withID buddyID: UUID?) -> WispBuddy? {
        WispBuddiesPreference.isHiddenNow ? nil : buddyID.flatMap { buddy(withID: $0) }
    }

    /// The buddies a list or picker may show: none while they are hidden.
    var shownBuddies: [WispBuddy] { WispBuddiesPreference.isHiddenNow ? [] : buddies }
}
