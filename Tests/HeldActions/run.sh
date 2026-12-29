#!/bin/bash
#
# Runs the held-actions suite: what a job may save for the user's OK, the limits and expiry, that one
# approval is one run even if Wisp quits midway, and what is left on disk. No tool ever runs.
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
  -o "$BUILD_DIR/held-actions" \
  Tests/HeldActions/main.swift \
  Tests/HeldActions/AppStubs.swift \
  leanring-buddy/DemoMode/WispDemoMode.swift \
  leanring-buddy/Automations/HeldAction.swift \
  leanring-buddy/Automations/HeldActionStore.swift \
  leanring-buddy/RemindersSnapshot.swift \
  leanring-buddy/EditableConfirmationFields.swift \
  leanring-buddy/ToolConfirmationCardBuilder.swift \
  leanring-buddy/ToolCallInspection.swift \
  leanring-buddy/ToolCallSafety.swift \
  leanring-buddy/CuaDriverSupport.swift \
  leanring-buddy/WindowManagement/WindowLayoutCommand.swift \
  leanring-buddy/MCPToolResultRendering.swift \
  leanring-buddy/GlanceCard.swift \
  leanring-buddy/BuddyChatTypes.swift \
  leanring-buddy/ToolMetadata.swift

"$BUILD_DIR/held-actions"
