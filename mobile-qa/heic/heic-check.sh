#!/usr/bin/env bash
# Throwaway: HEIC pictures of pages on an Android 8 emulator.
#   bash mobile-qa/heic/heic-check.sh <apk> <pics-dir> <results-dir>
set -u
apk=$1
pics=$2
out=$3
pkg=app.tomevoice
here=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$out/shots" "$out/maestro" "$out/ui" "$out/pdf"

dev() { adb shell "$@" 2>&1 | tr -d '\r'; }
shot() { adb exec-out screencap -p > "$out/shots/$1.png" 2>/dev/null || true; }
ui() { adb shell uiautomator dump /sdcard/ui.xml > /dev/null 2>&1; adb pull /sdcard/ui.xml "$out/ui/$1.xml" > /dev/null 2>&1 || true; }

adb wait-for-device
api=$(dev getprop ro.build.version.sdk)
model=$(dev getprop ro.product.model)
echo "Device: Android $(dev getprop ro.build.version.release) (API $api), $model, abi $(dev getprop ro.product.cpu.abilist)" | tee "$out/device.txt"
adb shell svc power stayon true || true
adb shell input keyevent KEYCODE_WAKEUP || true
adb shell wm dismiss-keyguard || true
adb shell settings put system screen_off_timeout 1800000 || true
adb shell settings put global hide_error_dialogs 1 || true
adb logcat -G 16M || true
adb logcat -c || true
adb logcat -v threadtime > "$out/logcat-live.txt" 2>&1 &

if ! adb install -r "$apk" 2>&1 | tee "$out/install.txt"; then
  echo "install failed"
fi
dev pm list packages | grep tomevoice | tee -a "$out/install.txt"
dev dumpsys package $pkg | grep -E "versionName|versionCode|minSdk|targetSdk" | tee -a "$out/install.txt"

# The pictures: in Pictures (MediaStore, after a scan) and Download.
for f in page-1.jpg page-2.heic; do
  adb push "$pics/$f" /sdcard/Pictures/$f
  adb shell am broadcast -a android.intent.action.MEDIA_SCANNER_SCAN_FILE -d "file:///sdcard/Pictures/$f" > /dev/null
done
sleep 8
{
  echo "## ls"
  dev ls -la /sdcard/Pictures/
  echo "## media files table"
  dev content query --uri content://media/external/file --projection _id:_data:mime_type:media_type --where "_data\ LIKE\ \'%page-%\'"
  echo "## media images table"
  dev content query --uri content://media/external/images/media --projection _id:_data:mime_type
} | tee "$out/media.txt"

# ------------------------------------------------------------------ cases

run_case() {
  local case=$1 pick=$2 status
  echo "::group::case $case"
  adb shell pm clear $pkg > /dev/null
  adb shell am broadcast -a android.intent.action.CLOSE_SYSTEM_DIALOGS > /dev/null 2>&1 || true
  (
    cd "$out/shots" || exit 1
    for f in open-picker find-pictures "$pick"; do
      timeout 600 maestro test -e CASE="$case" -e MODEL="$model" --format junit --output "$out/maestro/$case-$f.xml" \
        --test-output-dir "$out/maestro/$case-$f" "$here/$f.yaml" 2>&1 | tee "$out/maestro/$case-$f.log"
      status=${PIPESTATUS[0]}
      ui "$case-after-$f"
      if [ "$status" -ne 0 ]; then
        echo "FLOW FAILED: $case $f"
        maestro hierarchy > "$out/ui/$case-after-$f-maestro-hierarchy.json" 2>/dev/null || true
        exit "$status"
      fi
    done
  )
  status=$?
  # What follows (snack, OCR offer, the book opening).
  for i in 1 2 3 4 5 6; do
    shot "$case-tail-$i"
    ui "$case-tail-$i"
    sleep 4
  done
  echo "case $case exit $status" | tee -a "$out/cases.txt"
  # The bound PDF (external files dir, readable by the shell on Android 8).
  dev ls -laR /sdcard/Android/data/$pkg/files > "$out/pdf/$case-files.txt"
  mkdir -p "$out/pdf/$case"
  for p in $(dev find /sdcard/Android/data/$pkg/files -iname "*.pdf" | grep -v "Pride"); do
    adb pull "$p" "$out/pdf/$case/" > /dev/null 2>&1 || true
  done
  for p in "$out/pdf/$case"/*.pdf; do
    [ -f "$p" ] || continue
    echo "== $p" >> "$out/pdf/$case-pdfinfo.txt"
    pdfinfo "$p" >> "$out/pdf/$case-pdfinfo.txt" 2>&1 || true
    pdftoppm -r 30 -png "$p" "${p%.pdf}-page" 2>/dev/null || true
  done
  adb logcat -d -b crash > "$out/crash-$case.txt" 2>&1 || true
  echo "::endgroup::"
}

run_case a-heic-alone pick-heic
run_case b-heic-and-jpg pick-both

# ----------------------------------------------- (c) a share of the HEIC alone
# SEND with a MediaStore file URI, the read grant handed over by am.
echo "::group::case c share"
adb shell pm clear $pkg > /dev/null
dev am start -n "$pkg/.tomevoice_spike.MainActivity" > /dev/null
sleep 20
shot c-share-00-launched
id=$(dev content query --uri content://media/external/file --projection _id --where "_data\ LIKE\ \'%page-2.heic\'" | grep -oE "_id=[0-9]+" | head -n1 | cut -d= -f2)
echo "heic media id: $id" | tee "$out/share.txt"
if [ -n "$id" ]; then
  uri="content://media/external/file/$id"
  dev am start -W -a android.intent.action.SEND -t image/heic -d "$uri" --eu android.intent.extra.STREAM "$uri" \
    --grant-read-uri-permission -n "$pkg/app.tomevoice.tomevoice_spike.OpenActivity" | tee -a "$out/share.txt"
  for i in 1 2 3 4 5 6 7 8; do
    sleep 4
    shot "c-share-$i"
    ui "c-share-$i"
  done
fi
echo "::endgroup::"

# ------------------------------------------------------------------ logs
adb logcat -d -v threadtime > "$out/logcat.txt" 2>&1 || true
adb logcat -d -b crash > "$out/crash.txt" 2>&1 || true
grep -iE "tomevoice|flutter|AndroidRuntime|FATAL|ImagesPdf|heic|heif|BitmapFactory|skia" "$out/logcat.txt" > "$out/logcat-app.txt" || true
cat "$out/cases.txt" 2>/dev/null
echo "crash buffer:"; cat "$out/crash.txt"
exit 0
