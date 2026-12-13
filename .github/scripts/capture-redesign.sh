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

shoot() { # shoot <name> <tab> <previewScreen> [wait]
  local name="$1" tab="$2" screen="$3" wait="${4:-5}"
  xcrun simctl terminate "$SIM" $BUNDLE >/dev/null 2>&1 || true
  xcrun simctl spawn "$SIM" defaults write $BUNDLE tabBarConfiguration.v1 -string \
    "{\"tabs\":[\"home\",\"library\",\"podcasts\",\"search\",\"$tab\"],\"schemaVersion\":2,\"startTab\":\"$tab\"}"
  if [ "$tab" = home ] || [ "$tab" = library ] || [ "$tab" = podcasts ] || [ "$tab" = search ]; then
    xcrun simctl spawn "$SIM" defaults write $BUNDLE tabBarConfiguration.v1 -string \
      "{\"tabs\":[\"home\",\"library\",\"podcasts\",\"fetch\",\"search\"],\"schemaVersion\":2,\"startTab\":\"$tab\"}"
  fi
  xcrun simctl launch "$SIM" $BUNDLE -hasCompletedEchoOnboarding YES -selectedLanguage en \
    -appearanceMode system -echoPreviewScreen "$screen" >/dev/null
  sleep "$wait"
  xcrun simctl io "$SIM" screenshot "$OUT/$name.png" >/dev/null 2>&1
}

for MODE in light dark; do
  xcrun simctl ui "$SIM" appearance "$MODE"
  shoot "$MODE-home" home none 6
  shoot "$MODE-library" library none
  shoot "$MODE-podcasts" podcasts none
  shoot "$MODE-fetch" fetch none
  shoot "$MODE-search" search none
  shoot "$MODE-settings" settings none
  for S in nowPlaying lyrics queue album playlist artist songs appearance; do
    shoot "$MODE-$S" home "$S" 7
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
shoot "light-home-largetext" home none 6
shoot "light-nowPlaying-largetext" home nowPlaying 7
xcrun simctl ui "$SIM" content_size large
# Empty library.
xcrun simctl terminate "$SIM" $BUNDLE >/dev/null 2>&1 || true
rm -f "$CONTAINER/Documents/EchoSongs.json" "$CONTAINER/Documents"/home-preview-*.wav
shoot "light-home-empty" home none 5
shoot "light-library-empty" library none 5
ls -la "$OUT"
