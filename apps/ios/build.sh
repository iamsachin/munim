#!/bin/sh
# Builds or tests the app from the command line, printing only what matters.
# Usage: ./build.sh [build|test] [extra xcodebuild arguments]
set -e
cd "$(dirname "$0")"
[ -f Signing.xcconfig ] || { echo "Copy Signing.xcconfig.example to Signing.xcconfig first."; exit 1; }
xcodegen generate --quiet
action="${1:-build}"; [ $# -gt 0 ] && shift
xcodebuild -project Munim.xcodeproj -scheme Munim -derivedDataPath build \
  -destination "${MUNIM_SIMULATOR:-generic/platform=iOS Simulator}" \
  -skipPackagePluginValidation -skipMacroValidation "$action" "$@" 2>&1 |
  grep -E "error:|warning: [^(]|\*\* |Test Case .* (passed|failed)|Executed|✔|✘" | grep -v "appintentsmetadataprocessor\|Schema \"null\"" || true
