#!/bin/sh
# Checks (through SIL diagnostics, no codegen) the app's Swift against the iOS SDK without building. ColorfulX is stubbed.
set -e
root="$(cd "$(dirname "$0")/.." && pwd)"
files=$(find "$root/Pinscreen" -name '*.swift' ! -name 'BackdropView.swift')
xcrun swiftc -emit-sil -wmo -o /dev/null -sdk "$(xcrun --sdk iphoneos --show-sdk-path)" -target arm64-apple-ios27.0 \
	-swift-version 6 -default-isolation MainActor \
	-enable-upcoming-feature NonisolatedNonsendingByDefault -enable-upcoming-feature InferIsolatedConformances -enable-upcoming-feature MemberImportVisibility \
	$files "$root/Checks/Stubs/BackdropStub.swift"
