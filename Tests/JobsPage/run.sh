#!/bin/bash
#
# Runs the Jobs page suite: which group each job is listed in, the order, and which run its row
# reports. No model, no app.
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
  -o "$BUILD_DIR/jobs-page" \
  Tests/JobsPage/main.swift \
  leanring-buddy/Automations/Automation.swift \
  leanring-buddy/Automations/AutomationSchedule.swift \
  leanring-buddy/Automations/AutomationRunRecord.swift \
  leanring-buddy/Automations/JobListPolicy.swift

"$BUILD_DIR/jobs-page"
