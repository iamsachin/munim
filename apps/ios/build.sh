#!/bin/sh
# Builds or tests the app from the command line, printing only what matters.
#
#   ./build.sh [build] [extra xcodebuild arguments]
#   ./build.sh test [part ...]
#
# `test` runs the unit tests and every part of the interface tests, in one go. With parts it
# runs only those: `./build.sh test Stream Article`. A part is a `test…` function of
# MunimUITests/ReaderFlow.swift, named without "test" and its number; `Unit` is the unit tests. The interface tests need
# the test stack (`pnpm db && pnpm test-stack:server`, from the repository root): its data is
# put back to apps/ios/seed.py before each run.
set -e
cd "$(dirname "$0")"
[ -f Signing.xcconfig ] || { echo "Copy Signing.xcconfig.example to Signing.xcconfig first."; exit 1; }
xcodegen generate --quiet
action="${1:-build}"; [ $# -gt 0 ] && shift

# Once the packages are here they are not looked up again until project.yml changes: that is ten
# seconds of every run.
[ build/SourcePackages/workspace-state.json -nt project.yml ] && resolved="-skipPackageUpdates -disableAutomaticPackageResolution" || resolved=""

run() {
  # shellcheck disable=SC2086
  xcodebuild -project Munim.xcodeproj -scheme Munim -derivedDataPath build \
    -destination "${MUNIM_SIMULATOR:-generic/platform=iOS Simulator}" \
    -skipPackagePluginValidation -skipMacroValidation $resolved "$@" 2>&1 |
    grep -E "error:|warning: [^(]|\*\* |Test Case .* (passed|failed)|Executed|✔|✘" | grep -v "appintentsmetadataprocessor\|Schema \"null\"" || true
}

if [ "$action" != test ]; then run "$action" "$@"; exit; fi

only=""
for part in "$@"; do
  # The unit tests alone: they need the server only for one of them, and take seconds.
  if [ "$part" = Unit ]; then only="$only -only-testing:MunimTests"; continue; fi
  name=$(sed -n "s/^    func \(test[0-9]*$part\)().*/\1/p" MunimUITests/ReaderFlow.swift)
  [ -n "$name" ] || { echo "There is no part named $part. The parts:" $(sed -n 's/^    func test[0-9]*\([A-Za-z]*\)().*/\1/p' MunimUITests/ReaderFlow.swift); exit 1; }
  only="$only -only-testing:MunimUITests/ReaderFlow/$name"
done
# Setting up a Munim nobody owns needs a server that was started and not seeded.
case "$*" in
  *Fresh*) ;;
  *) (cd ../server && MUNIM_DEBUG=1 MUNIM_DB_NAME=munim_e2e uv run python manage.py shell < ../ios/seed.py > /dev/null) ;;
esac
# One simulator, not a clone of it for each test target; no coverage report and no diagnostics
# gathered afterwards: together about forty seconds of every run (measured 2026-12-07).
# shellcheck disable=SC2086
run test -parallel-testing-enabled NO -enableCodeCoverage NO -collect-test-diagnostics never $only
