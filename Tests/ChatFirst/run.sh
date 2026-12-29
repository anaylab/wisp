#!/bin/bash
#
# Runs the chat-first window suite: where one chat ends and the next begins, which chat the window
# shows, how past chats are listed, and what the ⌘K bar finds or asks. No model, no app.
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
  -o "$BUILD_DIR/chat-first" \
  Tests/ChatFirst/main.swift \
  leanring-buddy/BuddyChatTypes.swift \
  leanring-buddy/ToolMetadata.swift \
  leanring-buddy/DynamicIsland/NotchConversationSessions.swift \
  leanring-buddy/ConversationBoundaryStore.swift \
  leanring-buddy/WispWindow/ChatDisplay.swift \
  leanring-buddy/WispWindow/CommandBar/CommandBarPolicy.swift

"$BUILD_DIR/chat-first"
