#!/bin/bash
#
# Runs the Meetings suite: when a call is offered for notes, how live audio is
# cut into windows, the transcript as text, reading the summary the model
# writes, the notes document and the Brain page a meeting becomes.
#
# Standalone (plain swiftc, no xcodebuild — see CLAUDE.md). The meeting rules
# are pure; the Brain page types come along for the proposals.
#
set -euo pipefail
cd "$(dirname "$0")/../.."

BUILD_DIR="$(mktemp -d)"
trap 'rm -rf "$BUILD_DIR"' EXIT

swiftc -target arm64-apple-macos14.0 \
  -sdk "$(xcrun --show-sdk-path --sdk macosx)" \
  -swift-version 5 \
  -default-isolation MainActor \
  -enable-upcoming-feature MemberImportVisibility \
  -o "$BUILD_DIR/meetings" \
  Tests/Meetings/main.swift \
  leanring-buddy/Meetings/MeetingModel.swift \
  leanring-buddy/Brain/BrainEdit.swift \
  leanring-buddy/Brain/BrainPage.swift

"$BUILD_DIR/meetings"
