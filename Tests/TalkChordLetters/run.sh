#!/bin/bash
#
# Runs the Talk chord letters suite: which keys Wisp keeps from the app underneath.
#
# Standalone (plain swiftc, no xcodebuild — see CLAUDE.md).
#
set -euo pipefail
cd "$(dirname "$0")/../.."

BUILD_DIR="$(mktemp -d)"
trap 'rm -rf "$BUILD_DIR"' EXIT

swiftc -target arm64-apple-macos26.0 \
  -sdk "$(xcrun --show-sdk-path --sdk macosx)" \
  -swift-version 5 \
  -default-isolation MainActor \
  -enable-upcoming-feature MemberImportVisibility \
  -o "$BUILD_DIR/talk-chord-letters" \
  Tests/TalkChordLetters/main.swift \
  leanring-buddy/BuddyPushToTalkShortcut.swift \
  leanring-buddy/GlobalPushToTalkShortcutMonitor.swift

"$BUILD_DIR/talk-chord-letters"
