#!/usr/bin/env bash
# UMAR Runner coin collection test, v2.
#
# Three runs against one build:
#   run 1  no hold. Dense 0.4 s frames for the whole run so coins on the road in the
#          player's own lane can be counted against the HUD counter one for one.
#          Then the end-card phase: frames at 0, 3 and 6 s with no tap, one tap in the
#          middle of the card, then frames of the intro and the next run.
#   run 2  press and hold 10 s starting about 1 s after PLAY, release, then 0.3 s frames.
#   run 3  the same press with a 5 s hold, so the run survives long enough to watch the
#          counter for several seconds after release. A run ends at about 200 m, roughly
#          13-15 s, so a 10 s hold cannot leave a long window.
# The hold starts early because the run ends at about 246 m, roughly 15-17 s in; a hold
# started later lands on the end card and measures nothing.
#
# Usage: bash tools/coin-test.sh v3.5.31      (release tag or local apk path)
#        RUNS=3 OUT=coin-test-out bash tools/coin-test.sh app.apk

set -u

APK_ARG="${1:-app.apk}"
RUNS="${RUNS:-3}"
PKG="com.umarrunner"
OUT="${OUT:-coin-test-out}"
PLAY_X=159
PLAY_Y=585
HOLD_X=160
HOLD_Y=430

mkdir -p "$OUT"
say() { echo "[coin-test] $*"; }
shot() { adb exec-out screencap -p > "$OUT/$1" 2>/dev/null || say "screencap $1 failed"; }

if [ -f "$APK_ARG" ]; then
  APK="$APK_ARG"
else
  APK="$OUT/UMAR_Runner_${APK_ARG}.apk"
  say "downloading release $APK_ARG"
  curl -sSL -o "$APK" "https://github.com/animetamil33-art/umar-runner-builds/releases/download/${APK_ARG}/UMAR_Runner_${APK_ARG}.apk" || say "DOWNLOAD FAILED"
fi
ls -l "$APK" 2>/dev/null
sha256sum "$APK" 2>/dev/null

adb wait-for-device
adb root || say "adb root failed"
adb wait-for-device
sleep 2
adb shell wm size || true
adb install -r "$APK" || say "INSTALL FAILED"
sleep 2
adb shell dumpsys package "$PKG" | grep -E "versionCode|versionName" | tee "$OUT/pkg.txt"

prefs() {  # prefs <tag>
  adb shell cat /data/data/$PKG/shared_prefs/*.xml > "$OUT/$1.txt" 2>&1
  echo "  persisted ints ($1):"
  grep -oE '<int name="[^"]*" value="[0-9]+"' "$OUT/$1.txt" | sed 's/^/    /' | head -20
  grep -qi 'Permission denied' "$OUT/$1.txt" && say "prefs read denied"
  return 0
}

hold_down() {
  adb shell input motionevent DOWN "$HOLD_X" "$HOLD_Y"
  HOLD_RC=$?
  echo "  motionevent DOWN exit status: $HOLD_RC"
  if [ "$HOLD_RC" -ne 0 ]; then
    say "motionevent unsupported, using a long swipe instead"
    adb shell input swipe "$HOLD_X" "$HOLD_Y" $((HOLD_X + 2)) "$HOLD_Y" 10000 &
    HOLD_PID=$!
    return 1
  fi
  return 0
}

for i in $(seq 1 "$RUNS"); do
  echo
  echo "================ RUN $i of $RUNS ================"
  adb shell am force-stop "$PKG"
  sleep 2
  adb logcat -c
  adb shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1
  sleep 8
  shot "run$i-00-menu.png"
  prefs "run$i-prefs-before"

  adb shell input tap "$PLAY_X" "$PLAY_Y"
  sleep 1

  if [ "$i" -eq 1 ]; then
    # intro burst: no sleeps, so the frames land as fast as screencap allows from the
    # tap onward. This is the window that shows the cot scene, the get up, the walk and
    # the white flash on a build that has an intro.
    for f in $(seq 1 10); do
      shot "run$i-i$(printf %02d "$f").png"
    done
    adb shell input swipe 70 430 250 430 120
    sleep 1
    shot "run$i-01-lane.png"
    # dense capture, no hold
    for f in $(seq 1 40); do
      shot "run$i-f$(printf %02d "$f").png"
      sleep 0.4
    done

    # end-card phase (v3.5.37): the card is expected to stay up until tapped.
    # card-00 lands right after the f-series, so card-03 and card-06 prove it is
    # still on screen 3 s and 6 s later with no tap. Then one tap in the middle of
    # the card, then 0.3 s frames for the intro, then 1 s frames for the next run.
    shot "run$i-card-00.png"
    sleep 3
    shot "run$i-card-03.png"
    sleep 3
    shot "run$i-card-06.png"
    adb shell input tap 160 400
    for f in $(seq 1 8); do
      shot "run$i-card-tap$(printf %02d "$f").png"
      sleep 0.3
    done
    for f in $(seq 1 6); do
      sleep 1
      shot "run$i-card-after$(printf %02d "$f").png"
    done
  else
    # the press starts after any intro: 3 s covers a 1.9 s intro plus the splash
    sleep 2
    shot "run$i-01-lane.png"
    if [ "$i" -eq 2 ]; then HOLD_S=10; else HOLD_S=5; fi
    say "hold ${HOLD_S}s starting right after PLAY"
    hold_down; HOLD_FALLBACK=$?
    sleep 5
    shot "run$i-02-hold5.png"
    sleep $((HOLD_S - 7))
    shot "run$i-03-holdend.png"
    if [ "$HOLD_FALLBACK" -eq 0 ]; then
      adb shell input motionevent UP "$HOLD_X" "$HOLD_Y"
      echo "  motionevent UP exit status: $?"
    else
      wait "$HOLD_PID" 2>/dev/null
    fi
    prefs "run$i-prefs-release"
    shot "run$i-04-release.png"
    for f in $(seq 1 30); do
      sleep 0.3
      shot "run$i-r$(printf %02d "$f").png"
    done
    for f in $(seq 1 12); do
      sleep 1
      shot "run$i-s$(printf %02d "$f").png"
    done
  fi

  shot "run$i-90-end.png"
  prefs "run$i-prefs-after"
  adb logcat -d -s UMARDBG > "$OUT/run$i-umardbg.txt" 2>/dev/null
  adb logcat -d > "$OUT/run$i-logcat.txt" 2>/dev/null
  echo "  frames: $(ls "$OUT"/run$i-*.png 2>/dev/null | wc -l)"
done

echo
echo "================ SUMMARY ================"
for i in $(seq 1 "$RUNS"); do
  echo "run $i:"
  grep -oE '<int name="[^"]*" value="[0-9]+"' "$OUT/run$i-prefs-after.txt" 2>/dev/null | sed 's/^/  /'
done
echo "artifacts in $OUT"
