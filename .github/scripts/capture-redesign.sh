#!/bin/bash
# Captures Echo's main screens on a booted simulator: capture-redesign.sh <udid> <app> <outdir>
set -u
SIM="$1"; APP="$2"; OUT="$3"
BUNDLE=com.echomusic.app
mkdir -p "$OUT"
xcrun simctl install "$SIM" "$APP"
CONTAINER=$(xcrun simctl get_app_container "$SIM" $BUNDLE data)
python3 .github/scripts/seed-home-preview.py "$CONTAINER"
xcrun simctl status_bar "$SIM" override --time '9:41' --batteryState charged --batteryLevel 100 --cellularBars 4 --wifiBars 3

shoot() { # shoot <name> <tab> <previewScreen> [wait] [style]
  local name="$1" tab="$2" screen="$3" wait="${4:-6}" style="${5:-standard}"
  xcrun simctl terminate "$SIM" $BUNDLE >/dev/null 2>&1 || true
  xcrun simctl spawn "$SIM" defaults write $BUNDLE tabBarConfiguration.v1 -string \
    "{\"tabs\":[\"home\",\"library\",\"podcasts\",\"search\",\"$tab\"],\"schemaVersion\":2,\"startTab\":\"$tab\"}"
  if [ "$tab" = home ] || [ "$tab" = library ] || [ "$tab" = podcasts ] || [ "$tab" = search ]; then
    xcrun simctl spawn "$SIM" defaults write $BUNDLE tabBarConfiguration.v1 -string \
      "{\"tabs\":[\"home\",\"library\",\"podcasts\",\"fetch\",\"search\"],\"schemaVersion\":2,\"startTab\":\"$tab\"}"
  fi
  xcrun simctl launch "$SIM" $BUNDLE -hasCompletedEchoOnboarding YES -selectedLanguage en \
    -appearanceMode system -appearanceStyle "$style" -echoPreviewScreen "$screen" >/dev/null
  sleep "$wait"
  xcrun simctl io "$SIM" screenshot "$OUT/$name.png" >/dev/null 2>&1
}

for MODE in light dark; do
  xcrun simctl ui "$SIM" appearance "$MODE"
  shoot "$MODE-home" home none 8
  shoot "$MODE-library" library none 7
  shoot "$MODE-podcasts" podcasts none 7
  shoot "$MODE-fetch" fetch none
  shoot "$MODE-search" search none
  shoot "$MODE-settings" settings none
  for S in nowPlaying lyrics queue album playlist artist songs appearance theme; do
    shoot "$MODE-$S" home "$S" 7
  done
done

# The other styles.
for STYLE in hifi crate; do
  for MODE in light dark; do
    xcrun simctl ui "$SIM" appearance "$MODE"
    shoot "$STYLE-$MODE-home" home none 8 "$STYLE"
    shoot "$STYLE-$MODE-library" library none 7 "$STYLE"
    shoot "$STYLE-$MODE-nowPlaying" home nowPlaying 7 "$STYLE"
    shoot "$STYLE-$MODE-album" home album 7 "$STYLE"
  done
done

# First run: onboarding in light mode.
xcrun simctl ui "$SIM" appearance light
xcrun simctl terminate "$SIM" $BUNDLE >/dev/null 2>&1 || true
xcrun simctl launch "$SIM" $BUNDLE -hasCompletedEchoOnboarding NO -selectedLanguage en >/dev/null
sleep 5
xcrun simctl io "$SIM" screenshot "$OUT/light-onboarding.png" >/dev/null 2>&1
# Large text check on Home.
xcrun simctl ui "$SIM" content_size accessibility-extra-large
shoot "light-home-largetext" home none 9
shoot "light-nowPlaying-largetext" home nowPlaying 7
xcrun simctl ui "$SIM" content_size large
# Empty library.
xcrun simctl terminate "$SIM" $BUNDLE >/dev/null 2>&1 || true
rm -f "$CONTAINER/Documents/EchoSongs.json" "$CONTAINER/Documents"/home-preview-*.wav
shoot "light-home-empty" home none 5
shoot "light-library-empty" library none 5
ls -la "$OUT"
