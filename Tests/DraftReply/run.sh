#!/bin/bash
#
# Runs the Draft Reply suite: when a finished draft may be pasted.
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
  -o "$BUILD_DIR/draft-reply" \
  Tests/DraftReply/main.swift \
  leanring-buddy/DoubleTap/DraftReplyTarget.swift

"$BUILD_DIR/draft-reply"
