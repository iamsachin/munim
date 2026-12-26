#!/bin/sh
# Builds the app and puts it on the builder's own iPhone and iPad, which must be connected to
# this Mac (by cable or the same network) and unlocked. `phone.sh iPad` is for one of them. Signing comes from
# apps/ios/Signing.xcconfig, which is each builder's own and not in the repository.
set -eu
root=$(cd "$(dirname "$0")/../../.." && pwd)
found=$(mktemp)
xcrun devicectl list devices --json-output "$found" > /dev/null 2>&1 || true
# The real ones this Mac knows: a simulator is not one.
devices=$(python3 -I -c '
import json, sys
for one in json.load(open(sys.argv[1])).get("result", {}).get("devices", []):
    hardware = one.get("hardwareProperties", {})
    if hardware.get("reality") == "physical" and hardware.get("deviceType") in (sys.argv[2:] or ["iPhone", "iPad"]):
        print(hardware["deviceType"], one["identifier"])
' "$found" "$@")
rm -f "$found"
[ -n "$devices" ] || { echo "No iPhone or iPad is known to this Mac. Connect it and try again."; exit 1; }

cd "$root/apps/ios"
MUNIM_SIMULATOR='generic/platform=iOS' ./build.sh build -allowProvisioningUpdates | grep -E "error:|\*\* BUILD" || true
app=build/Build/Products/Debug-iphoneos/Munim.app
[ -d "$app" ] || { echo "The build made no app."; exit 1; }
failed=0
while read -r kind device; do
  installed=
  # A locked one refuses (error 4016), and it locks itself quickly: tried a few times.
  for attempt in 1 2 3 4 5 6; do
    if xcrun devicectl device install app --device "$device" "$app" 2>&1 < /dev/null | grep -q "App installed"; then
      installed=yes
      break
    fi
    sleep 10
  done
  if [ -n "$installed" ]; then
    echo "installed on the $kind"
  else
    echo "Built but not installed: the $kind is locked or not connected. Unlock it and run: phone.sh $kind"
    failed=1
  fi
done <<EOF
$devices
EOF
exit $failed
