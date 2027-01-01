#!/bin/bash
# Helpers for testing Conduit Quiet by hand on simulators. README.md here says how; docs/quiet/TESTING.md says what.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/../.." && pwd)
work=${QA_DIR:-${TMPDIR:-/tmp}/quiet-qa}
app=${QA_APP:-$(sed -n 's/^QUIET_BUNDLE_ID *= *//p' "$repo/Config/Quiet.xcconfig" | tr -d ' ')}
runner=local.quietqa.Driver.xctrunner
mkdir -p "$work"

usage() {
  cat <<'USAGE'
qa.sh tools                            builds the recording and network tools
qa.sh launch <sim> [app arguments]     starts the app so that its network can be cut
qa.sh net <sim> on|off|slow <ms>       the app's network, and only its
qa.sh driver <sim>                     keeps the driver running (leave it in a shell of its own)
qa.sh do <sim> "<command>"...          runs commands in the app: see driver/Driver.swift
qa.sh shot <sim> <out.png> [display]   a screenshot (a Duo's cover is display 1, its inside 3)
qa.sh record <sim> <seconds> <out.mov> [display]   records, then says what moved
qa.sh live <sim> 0|1|2                 that many Live Activities beside the clock
qa.sh pair <phone> <watch>             pairs the two and brings their connection up
qa.sh viewport <sim>                   a Debug build's log of every move of the chat
<sim> is a simulator's id, from: xcrun simctl list devices
USAGE
  exit 64
}

tools() {
  [ "$work/frames" -nt "$here/frames.swift" ] || swiftc -O -suppress-warnings "$here/frames.swift" -o "$work/frames"
  [ "$work/netcut.dylib" -nt "$here/netcut.c" ] || xcrun --sdk iphonesimulator clang -dynamiclib -arch arm64 \
    -mios-simulator-version-min=18.0 "$here/netcut.c" -o "$work/netcut.dylib"
}

[ $# -ge 1 ] || usage
what=$1; shift
case $what in
tools) tools ;;
launch)
  [ $# -ge 1 ] || usage
  sim=$1; shift; tools; touch "$work/net-$sim"
  xcrun simctl terminate "$sim" "$app" 2>/dev/null || true
  SIMCTL_CHILD_DYLD_INSERT_LIBRARIES="$work/netcut.dylib" SIMCTL_CHILD_QA_NET_FILE="$work/net-$sim" \
    xcrun simctl launch "$sim" "$app" "$@" ;;
net)
  [ $# -ge 2 ] || usage
  case $2 in on) : > "$work/net-$1" ;; off) echo off > "$work/net-$1" ;; slow) echo "slow ${3:-500}" > "$work/net-$1" ;; *) usage ;; esac ;;
driver)
  [ $# -eq 1 ] || usage
  (cd "$here/driver" && xcodegen generate --quiet)
  xcodebuild build-for-testing -project "$here/driver/QuietDriver.xcodeproj" -scheme Driver \
    -destination "platform=iOS Simulator,id=$1" -derivedDataPath "$work/driver-$1" -quiet
  while true; do
    TEST_RUNNER_QA_APP=$app xcodebuild test-without-building -project "$here/driver/QuietDriver.xcodeproj" -scheme Driver \
      -destination "platform=iOS Simulator,id=$1" -derivedDataPath "$work/driver-$1" > "$work/driver-$1.log" 2>&1 || true
    sleep 1
  done ;;
do)
  [ $# -ge 2 ] || usage
  box=$(xcrun simctl get_app_container "$1" $runner data)/tmp; shift
  rm -f "$box/answer"; printf '%s\n' "$@" > "$box/asking"; mv "$box/asking" "$box/ask"
  for _ in $(seq 1 1200); do [ -f "$box/answer" ] && { cat "$box/answer"; echo; exit 0; }; sleep 0.05; done
  echo "no answer: the driver needs half a minute after it starts or the app is installed" >&2; exit 1 ;;
shot)
  [ $# -ge 2 ] || usage
  xcrun simctl io "$1" screenshot ${3:+--display=$3} "$2" >/dev/null 2>&1 ;;
record)
  [ $# -ge 3 ] || usage
  tools
  xcrun simctl io "$1" recordVideo --codec=h264 --force ${4:+--display=$4} "$3" >/dev/null 2>&1 & recorder=$!
  sleep "$2"; kill -INT $recorder; wait $recorder 2>/dev/null || true
  "$work/frames" diff "$3" > "$3.tsv"; python3 "$here/motion.py" "$3.tsv" ;;
live)
  [ $# -eq 2 ] || usage
  for n in 1 2; do xcrun simctl uninstall "$1" local.quietqa.live$n 2>/dev/null || true; done
  [ "$2" = 0 ] && exit 0
  (cd "$here/live-activity" && xcodegen generate --quiet)
  for n in $(seq 1 "$2"); do
    xcodebuild build -project "$here/live-activity/QuietLive.xcodeproj" -scheme QuietLive -quiet \
      -destination "platform=iOS Simulator,id=$1" -derivedDataPath "$work/live$n" QA_SUFFIX="$n"
    xcrun simctl install "$1" "$work/live$n/Build/Products/Debug-iphonesimulator/QuietLive.app"
    xcrun simctl launch "$1" local.quietqa.live"$n" >/dev/null; sleep 3
  done
  xcrun simctl launch "$1" "$app" >/dev/null ;;
pair)
  # An iOS 27 simulator never loads the daemons that pair a Watch: the app's session with its Watch app stays
  # inactive and every request times out. Loaded by hand they work, until the simulator restarts.
  [ $# -eq 2 ] || usage
  root() { xcrun simctl list -j devices runtimes | python3 -c '
import json, sys
lists = json.load(sys.stdin)
runtime = next(name for name, devices in lists["devices"].items() for device in devices if device["udid"] == sys.argv[1])
print(next(r["runtimeRoot"] for r in lists["runtimes"] if r["identifier"] == runtime))' "$1"; }
  xcrun simctl list pairs | grep -q "$2" || xcrun simctl pair "$2" "$1"
  xcrun simctl boot "$1" 2>/dev/null || true; xcrun simctl boot "$2" 2>/dev/null || true
  xcrun simctl bootstatus "$1" >/dev/null; xcrun simctl bootstatus "$2" >/dev/null
  services="$(root "$1")/System/Library/NanoLaunchDaemons" watch="$(root "$2")/System/Library/NanoLaunchDaemonsAltAccount"
  # Just after a start they don't take, and a pairing can start the phone's services over: until they stay.
  steady=0
  for _ in $(seq 1 30); do
    if xcrun simctl spawn "$1" launchctl list 2>/dev/null | grep -q com.apple.appconduitd \
      && xcrun simctl spawn "$2" launchctl list 2>/dev/null | grep -q com.apple.appconduitd; then
      steady=$((steady + 1)); [ $steady -ge 5 ] && break
    else
      steady=0
      for daemon in appconduitd companionappd nanoappregistryd pairedsyncd; do
        xcrun simctl spawn "$1" launchctl enable "user/foreground/com.apple.$daemon" 2>/dev/null || true
        xcrun simctl spawn "$1" launchctl bootstrap user/foreground "$services/com.apple.$daemon.plist" 2>/dev/null || true
      done
      xcrun simctl spawn "$1" launchctl kickstart -k user/foreground/com.apple.wcd 2>/dev/null || true
      xcrun simctl spawn "$2" launchctl enable system/com.apple.appconduitd 2>/dev/null || true
      xcrun simctl spawn "$2" launchctl bootstrap system "$watch/com.apple.appconduitd.plist" 2>/dev/null || true
    fi
    sleep 3
  done
  [ $steady -ge 5 ] || { echo "the services didn't stay up; run it again" >&2; exit 1; }
  echo "Now install the Watch app on the Watch, and start both apps." ;;
viewport)
  [ $# -eq 1 ] || usage
  xcrun simctl spawn "$1" log stream --level debug --style compact --predicate 'subsystem == "com.milim.relay" AND category == "viewport"' ;;
*) usage ;;
esac
