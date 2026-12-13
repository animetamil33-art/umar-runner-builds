#!/usr/bin/env bash
# UMAR Runner coin collection test.
#
# Reproduces the gesture Bilal reported and measures what the game does with it:
# play, sit in the centre lane, run into a coin line, press and hold the screen for
# 12 seconds, release, then watch the coin counter for six seconds while the player
# runs straight.
#
# It is written to be run from inside an emulator step, so it assumes the emulator is
# already booted and adb is on PATH. It does NOT set up the emulator.
#
#   bash tools/coin-test.sh                 # installs ./app.apk, three runs
#   bash tools/coin-test.sh v3.5.31         # downloads that release tag first
#   RUNS=5 bash tools/coin-test.sh app.apk  # more runs
#
# Everything it prints goes to the run log; frames, prefs dumps and logs go to
# coin-test-out/ so the whole thing can be uploaded as one artifact.
#
# What to look at afterwards, and what the gate checks:
#   - runN-04-hold.png: a frame taken 11 s into the hold. If the player is jumping,
#     rolling or sliding in it, the gesture was not Bilal's hold and the count is void.
#   - runN-05-release.png, -06-p1.png, -07-p2.png, -08-p4.png, -09-p6.png: the coin
#     counter at release and at 1, 2, 4 and 6 seconds after, player running straight.
#     The bug is the counter rising after release.
#   - runN-10-line.png: coins on the road in his own lane, so the road can be counted
#     against the counter one for one.
#   - runN-11-end.png: the COINS FOR APPA total.
#   - runN-prefs-*.txt: the number the game persists, grepped and printed per run.

set -u

APK_ARG="${1:-app.apk}"
RUNS="${RUNS:-3}"
PKG="com.umarrunner"
OUT="${OUT:-coin-test-out}"
PLAY_X=159
PLAY_Y=585
HOLD_X=160
HOLD_Y=430
HOLD_SECONDS=12

mkdir -p "$OUT"

say() { echo "[coin-test] $*"; }

# --- APK ---------------------------------------------------------------------------
if [ -f "$APK_ARG" ]; then
  APK="$APK_ARG"
else
  APK="$OUT/UMAR_Runner_${APK_ARG}.apk"
  say "downloading release $APK_ARG"
  curl -sSL -o "$APK" \
    "https://github.com/animetamil33-art/umar-runner-builds/releases/download/${APK_ARG}/UMAR_Runner_${APK_ARG}.apk" \
    || say "DOWNLOAD FAILED"
fi
say "apk: $APK"
ls -l "$APK" 2>/dev/null
sha256sum "$APK" 2>/dev/null

adb wait-for-device
adb shell wm size || true
adb install -r "$APK" || say "INSTALL FAILED"
sleep 2
adb shell dumpsys package "$PKG" | grep -E "versionCode|versionName" | tee "$OUT/pkg.txt"

# --- helpers -----------------------------------------------------------------------
shot() { adb exec-out screencap -p > "$OUT/$1" 2>/dev/null || say "screencap $1 failed"; }

ocr() {  # ocr <png> <label>
  [ -f "$OUT/$1" ] || return 0
  if command -v tesseract >/dev/null 2>&1; then
    printf '%s: ' "$2"
    tesseract "$OUT/$1" - --psm 6 2>/dev/null | tr -d '\r' | tr '\n' ' '
    echo
  else
    say "tesseract not installed, skipping OCR of $1"
  fi
}

hud() {  # hud <png-tag>  -> crops the top strip and OCRs both halves
  local tag="$1"
  if command -v convert >/dev/null 2>&1; then
    convert "$OUT/$tag.png" -crop 100%x14%+0+0 +repage "$OUT/$tag-hud.png" 2>/dev/null
    convert "$OUT/$tag.png" -crop 50%x14%+0+0 +repage "$OUT/$tag-hud-left.png" 2>/dev/null
    convert "$OUT/$tag.png" -crop 50%x14%+50%+0 +repage "$OUT/$tag-hud-right.png" 2>/dev/null
    ocr "$tag-hud-left.png" "  HUD left"
    ocr "$tag-hud-right.png" "  HUD right"
  else
    say "imagemagick not installed, skipping HUD crop for $tag"
  fi
}

prefs() {  # prefs <tag>
  adb shell cat /data/data/$PKG/shared_prefs/*.xml > "$OUT/$1.txt" 2>&1
  echo "  persisted counters ($1):"
  grep -oE '<[A-Za-z]*(coin|Coin)[A-Za-z]*[^>]*>[^<]*' "$OUT/$1.txt" || echo "    no coin key found"
  grep -oE '<int name="[^"]*" value="[0-9]+"' "$OUT/$1.txt" | head -20 | sed 's/^/    /'
}

# --- runs --------------------------------------------------------------------------
for i in $(seq 1 "$RUNS"); do
  echo
  echo "================ RUN $i of $RUNS ================"
  adb shell am force-stop "$PKG"
  sleep 2
  adb logcat -c
  adb shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1
  sleep 8
  shot "run$i-00-menu.png"

  # 1. PLAY, same coordinates the launch test uses
  adb shell input tap "$PLAY_X" "$PLAY_Y"
  sleep 2
  shot "run$i-01-play.png"

  # 2. one swipe right into the coin lane. The player starts centre; the coin lines
  #    are centre and right, so one swipe puts him on the right hand line.
  adb shell input swipe 70 430 250 430 120
  sleep 1
  shot "run$i-02-lane.png"

  # 3. run into a long coin line
  sleep 10
  shot "run$i-03-before-hold.png"
  shot "run$i-10-line.png"

  # 4. a real press, hold and release. Print the exit status of the press so a
  #    motionevent-less image is visible in the log rather than silent.
  adb shell input motionevent DOWN "$HOLD_X" "$HOLD_Y"
  DOWN_RC=$?
  echo "  motionevent DOWN exit status: $DOWN_RC"
  if [ "$DOWN_RC" -ne 0 ]; then
    say "motionevent unsupported, falling back to a long swipe for the hold"
    adb shell input swipe "$HOLD_X" "$HOLD_Y" $((HOLD_X + 2)) "$HOLD_Y" $((HOLD_SECONDS * 1000))
    HOLD_DONE=1
  else
    HOLD_DONE=0
  fi

  sleep 11
  shot "run$i-04-hold.png"          # must show him running, not jumping or rolling
  sleep 1

  if [ "$HOLD_DONE" -eq 0 ]; then
    adb shell input motionevent UP "$HOLD_X" "$HOLD_Y"
    echo "  motionevent UP exit status: $?"
  fi
  shot "run$i-05-release.png"
  prefs "run$i-prefs-release"
  hud "run$i-05-release"

  # 5. the six seconds after release, player running straight: the bug shows here
  sleep 1; shot "run$i-06-p1.png"; hud "run$i-06-p1"
  sleep 1; shot "run$i-07-p2.png"; hud "run$i-07-p2"
  sleep 2; shot "run$i-08-p4.png"; hud "run$i-08-p4"
  sleep 2; shot "run$i-09-p6.png"; hud "run$i-09-p6"

  # 6. let the run finish so the COINS FOR APPA card shows
  sleep 20
  shot "run$i-11-end.png"
  shot "run$i-12-end.png"
  prefs "run$i-prefs-after"
  adb logcat -d -s UMARDBG > "$OUT/run$i-umardbg.txt" 2>/dev/null
  adb logcat -d > "$OUT/run$i-logcat.txt" 2>/dev/null

  echo "  --- run $i on-screen reads ---"
  ocr "run$i-05-release.png" "  release frame"
  ocr "run$i-12-end.png" "  end card"

  echo "  --- run $i magnet debug lines: $(wc -l < "$OUT/run$i-umardbg.txt" 2>/dev/null || echo 0) ---"
done

echo
echo "================ SUMMARY ================"
for i in $(seq 1 "$RUNS"); do
  echo "run $i:"
  echo "  prefs after: $(grep -oE '<int name="[^"]*coin[^"]*" value="[0-9]+"' "$OUT/run$i-prefs-after.txt" 2>/dev/null | tr '\n' ' ')"
  echo "  frames: $(ls "$OUT"/run$i-*.png 2>/dev/null | wc -l)"
done
echo "artifacts in $OUT"
