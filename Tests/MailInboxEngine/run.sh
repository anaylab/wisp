#!/bin/bash
#
# Runs the Inbox engine suite: forgetting stored mail while a sync or a reply is still going, and
# replies addressed to Reply-To. Mail, the model and the composer are fakes (AppStubs.swift).
#
# Standalone (plain swiftc, no xcodebuild — see CLAUDE.md). Files are temporary.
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
  -o "$BUILD_DIR/mail-inbox-engine" \
  Tests/MailInboxEngine/main.swift \
  Tests/MailInboxEngine/AppStubs.swift \
  leanring-buddy/Email/EmailDraft.swift \
  leanring-buddy/MailInbox/MailInboxEngine.swift \
  leanring-buddy/MailInbox/MailInboxModel.swift

"$BUILD_DIR/mail-inbox-engine"
