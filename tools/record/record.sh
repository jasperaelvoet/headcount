#!/bin/bash
# Records the whole app on a real iPhone with nobody holding it: a UI test taps through the intro, types the number,
# scans, answers, finishes, and Xcode records the phone's screen meanwhile.
#
#   tools/record/record.sh <device id> [out.mp4]
#
# The phone must be unlocked and stay awake. The device id is the one `xcrun devicectl list devices` prints.
# In place of the lens the app plays class.mp4 (`-demoVideo`, debug builds only) and counts it live with the real
# engine. class.mp4 is Pexels video 8196798 (a teacher and five students at a blackboard, free licence) turned into a
# phone-shaped sweep out and back:
#
#   ffmpeg -i 8196798.mp4 -filter_complex "[0:v]split[a][b];[b]reverse[r];[a][r]concat=n=2:v=1,crop=w=562:h=1000:\
#     x='1358*(1-cos(PI*t/8.92))/2':y='40+25*sin(1.7*t)',scale=1080:1920:flags=lanczos,fps=30,format=yuv420p" \
#     -an -c:v libx264 -crf 18 class.mp4
#
# class-wide.mp4 is the same for an unfolded screen, where the tall clip would lose the faces: crop=w=1080:h=760:
# x='840*(1-cos(PI*t/8.92))/2':y='60+15*sin(1.7*t)',scale=1620:1140. The walkthrough picks by the shape of the screen.
#
# PEOPLE=<number typed, default 6>  SWEEP=<seconds of scanning, default 19>  ANSWERS=<s|t per "Same person?" question>
# FEED=<launch arguments for the picture, default "-demoVideo class.mp4">
set -e
D=$1; OUT=${2:-build/record/phone.mp4}
HERE=$(cd "$(dirname "$0")" && pwd); P=$(cd "$HERE/../.." && pwd); W=$P/build/record; B=com.jasperaelvoet.headcount
cd "$P"; mkdir -p "$W"
xcodegen generate >/dev/null 2>&1
xcodebuild -project HeadCount.xcodeproj -scheme HeadCount -configuration Debug -destination "id=$D" -derivedDataPath $W/dd \
  -allowProvisioningUpdates build-for-testing 2>&1 | grep -E "error:|\*\* " | sort -u | cut -c1-250
xcrun devicectl device install app --device $D $W/dd/Build/Products/Debug-iphoneos/HeadCount.app 2>&1 | tail -1
for f in class.mp4 class-wide.mp4; do
  xcrun devicectl device copy to --device $D --domain-type appDataContainer --domain-identifier $B \
    --source "$HERE/$f" --destination Documents/$f 2>&1 | tail -1
done
rm -rf $W/phone.xcresult $W/phone
for v in PEOPLE SWEEP ANSWERS FEED; do [ -n "${!v}" ] && export TEST_RUNNER_$v="${!v}"; done
xcodebuild -project HeadCount.xcodeproj -scheme HeadCount -configuration Debug -destination "id=$D" -derivedDataPath $W/dd \
  -allowProvisioningUpdates -resultBundlePath $W/phone.xcresult test-without-building 2>&1 | grep -E "error|Test Case|\*\* " | cut -c1-250 || true
xcrun xcresulttool export attachments --path $W/phone.xcresult --output-path $W/phone >/dev/null 2>&1
cp "$(ls -S $W/phone/*.mp4 | head -1)" "$OUT"
echo "recording: $OUT"
