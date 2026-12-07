#!/bin/sh
# Builds the iPhone app and puts it on the builder's own iPhone, which must be connected to
# this Mac (by cable or the same network) and unlocked. Signing comes from
# apps/ios/Signing.xcconfig, which is each builder's own and not in the repository.
set -eu
root=$(cd "$(dirname "$0")/../../.." && pwd)
found=$(mktemp)
xcrun devicectl list devices --json-output "$found" > /dev/null 2>&1 || true
# The first real iPhone this Mac knows: a simulator is not one.
device=$(python3 -I -c '
import json, sys
for one in json.load(open(sys.argv[1])).get("result", {}).get("devices", []):
    hardware = one.get("hardwareProperties", {})
    if hardware.get("reality") == "physical" and hardware.get("deviceType") == "iPhone":
        print(one["identifier"]); break
' "$found")
rm -f "$found"
[ -n "$device" ] || { echo "No iPhone is known to this Mac. Connect it and try again."; exit 1; }

cd "$root/apps/ios"
MUNIM_SIMULATOR='generic/platform=iOS' ./build.sh build -allowProvisioningUpdates | grep -E "error:|\*\* BUILD" || true
app=build/Build/Products/Debug-iphoneos/Munim.app
[ -d "$app" ] || { echo "The build made no app."; exit 1; }
# A locked phone refuses (error 4016), and it locks itself quickly: tried a few times.
for attempt in 1 2 3 4 5 6; do
  if xcrun devicectl device install app --device "$device" "$app" 2>&1 | grep -q "App installed"; then
    echo "installed on the iPhone"
    exit 0
  fi
  sleep 10
done
echo "It was built but not installed: the iPhone is locked or not connected. Unlock it and run this again."
exit 1
