#!/bin/bash
#
# Runs the BuddyToJob suite: what the review before hiding Buddies says, and the exact edits the
# choices make to the jobs. No model, no app.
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
  -o "$BUILD_DIR/buddy-to-job" \
  Tests/BuddyToJob/main.swift \
  leanring-buddy/Automations/BuddyToJob.swift

"$BUILD_DIR/buddy-to-job"
