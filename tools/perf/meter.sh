#!/bin/bash
# Measures how smoothly the app runs on a real iPhone, with nobody holding it.
#
#   tools/perf/meter.sh <device id> <label> [camera] [extra launch arguments]
#
# Builds an optimised build with the development hooks (FrameMeter, -demoStart, -demoStop), installs it, opens a scan
# by itself and prints, second by second: frames the main thread was ready for, redraws of the face markers, and the
# worst gap between two frames (8 ms is a perfect 120 Hz). Then every late frame around the opening of the scan.
#
#   meter.sh <id> scan                    replays a 44-person sweep (demo/g44.jpg, analysed by the real engine)
#   meter.sh <id> cam camera              the real camera: also prints the capture format and frames analysed a second
#   meter.sh <id> screens -demoStop 12    walks Scan -> Check -> Result -> Scan -> Result after 12 s
#
# WAIT=<seconds to run, default 34>   SPAN=<seconds after opening to list late frames for, default 3>
# The device id is the one `xcrun devicectl list devices` prints. The report is kept in /tmp/headcount-meter/<label>.json.
set -e
D=$1; LABEL=$2; shift 2
HERE=$(cd "$(dirname "$0")" && pwd); P=$(cd "$HERE/../.." && pwd); OUT=/tmp/headcount-meter; B=com.jasperaelvoet.headcount
cd "$P"
xcodegen generate >/dev/null 2>&1
xcodebuild -project HeadCount.xcodeproj -scheme HeadCount -configuration Release -destination "id=$D" -derivedDataPath $OUT/build \
  -allowProvisioningUpdates 'SWIFT_ACTIVE_COMPILATION_CONDITIONS=DEBUG' build 2>&1 | grep -E "error:|\*\* BUILD" | sort -u | cut -c1-250
xcrun devicectl device install app --device $D $OUT/build/Build/Products/Release-iphoneos/HeadCount.app >/dev/null 2>&1
if [ "$1" = camera ]; then
  shift; ARGS="-expected 44 -demoStart YES -frameMeter YES $*"
else
  for f in g44.jpg g44.json; do
    xcrun devicectl device copy to --device $D --domain-type appDataContainer --domain-identifier $B --source "$HERE/demo/$f" --destination Documents/$f >/dev/null 2>&1
  done
  ARGS="-demoImage g44.jpg -demoRecording g44.json -expected 44 -demoStart YES -frameMeter YES $*"
fi
xcrun devicectl device process launch --terminate-existing --device $D -- $B $ARGS 2>&1 | tail -1
perl -e "select(undef,undef,undef,${WAIT:-34})"
xcrun devicectl device copy from --device $D --domain-type appDataContainer --domain-identifier $B --source Documents/frames.json --destination $OUT/$LABEL.json >/dev/null 2>&1
python3 - $OUT/$LABEL.json $LABEL ${SPAN:-3} <<'PY'
import json, sys
r = json.load(open(sys.argv[1])); s = r["seconds"]
print(sys.argv[2], "| screen max", r["screenMaxFPS"], "| seconds", len(s), "|", r.get("notes"))
if any("analysed" in x for x in s):
    print(" camera analysed/s: ", " ".join(f"{x.get('analysed', 0):.0f}" for x in s))
    print(" camera skipped/s:  ", " ".join(f"{x.get('skipped', 0):.0f}" for x in s))
print(" fps per second:    ", " ".join(f"{x['fps']:.0f}" for x in s))
print(" marker redraws/s:  ", " ".join(f"{x.get('markerDraws', 0):.0f}" for x in s))
print(" worst gap ms:      ", " ".join(f"{x['worstMs']:.0f}" for x in s))
log = sorted(r.get("log", []), key=lambda x: x["t"])
t0 = next((x["t"] for x in log if x.get("event") == "open"), 0)
print(" late frames from the opening:", " ".join((f"[{x['event']} {x['t']-t0:+.2f}]" if "event" in x else f"{x['t']-t0:+.2f}s:{x['lateMs']:.0f}ms")
                                                  for x in log if -0.3 < x["t"] - t0 < float(sys.argv[3])))
PY
