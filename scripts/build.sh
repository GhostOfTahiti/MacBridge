#!/bin/zsh
# Builds MacBridge.app. Everything it makes goes in $MACBRIDGE_BUILD (default: .build), never in the source.
#   scripts/build.sh           build
#   scripts/build.sh test      run the tests first
#   scripts/build.sh test-only [Wrangler version]   CI runs the release build separately
#   scripts/build.sh install   build, then put it in /Applications and open it
set -euo pipefail
here="${0:A:h:h}"; out="${MACBRIDGE_BUILD:-}"
[[ -f "$here/.local.env" ]] && source "$here/.local.env"
out="${out:-${MACBRIDGE_BUILD:-$here/.build}}"; app="$out/MacBridge.app"
cd "$here"; mkdir -p "$out"
# Apple's small developer kit can't build SwiftUI with its version 27 SDK. The version 26 one in the same kit works.
old=/Library/Developer/CommandLineTools/SDKs/MacOSX26.sdk
[[ "$(xcode-select -p)" == /Library/Developer/CommandLineTools && -d "$old" ]] && export SDKROOT="$old"
swift=(--scratch-path "$out/swift" --cache-path "$out/swift-cache")
case "${1:-}" in
  ''|install) ;;
  test) swift test $swift ;;
  test-only)
    swift+=(--disable-index-store -debug-info-format none)
    if [[ -n "${2:-}" ]]; then
      # Build the entire suite while npm installs the relay, then require both.
      npm install --prefix "$out/tools" --no-audit --no-fund "wrangler@$2" &
      installPID=$!
      swift build --build-tests $swift
      wait "$installPID"
      export WRANGLER="$out/tools/node_modules/.bin/wrangler"
      [[ -x "$WRANGLER" ]] || exit 1
      swift+=(--skip-build)
    fi
    swift test $swift
    exit 0 ;;
  *) echo "Unknown build option. To prepare a release, use scripts/release.sh."; exit 1 ;;
esac
# Debug records embed the builder's local source and build paths in the app.
swift build -c release -debug-info-format none $swift
bin="$out/swift/release"

new="$out/new/MacBridge.app"; rm -rf "$out/new"; mkdir -p "$new/Contents/MacOS" "$new/Contents/Resources"
cp "$bin/MacBridge" "$new/Contents/MacOS/"
cp -R Resources/Fonts Resources/{bar,logo,torii}.png Resources/{sand,water}.metal Resources/AppIcon.icns "$new/Contents/Resources/"
sed "s/@VERSION@/$(<VERSION)/" Resources/Info.plist > "$new/Contents/Info.plist"

# macOS remembers permissions by signature. scripts/signing.sh makes one that stays the same; without it the app still
# runs, but macOS asks for the permissions again after every build.
sign="${MACBRIDGE_SIGNING:-$out/signing}"; key="$sign/signing.keychain-db"
if [[ -f "$key" ]]; then
  [[ ! -L "$key" && ! -e "$sign/pass" ]] || { echo "Check the signing identity and follow docs/releasing.md for migration."; exit 1; }
  MACBRIDGE_BUILD="$out" scripts/signer.sh sign "${sign:a}" "$here/Resources/app.entitlements" "${new:A}"
elif [[ -n "${MACBRIDGE_SIGNING:-}" ]]; then
  print -u2 "The configured signing key is missing. Nothing was installed."
  exit 1
else
  codesign --force --options runtime --timestamp=none --sign - --entitlements Resources/app.entitlements "$new"
fi
codesign --verify --strict "$new"
rm -rf "$app"; mv "$new" "$app"; rm -rf "$out/new"
echo "Built $app"

if [[ "${1:-}" == install ]]; then
  # The app itself, also when it was opened quietly. Not its helpers, which end in "connect <name>".
  running() { pgrep -f '^/Applications/MacBridge.app/Contents/MacOS/MacBridge( quiet)?$' > /dev/null }
  running && { osascript -e 'tell application id "com.inakhiya.macbridge" to quit' 2>/dev/null || true; for i in {1..40}; do running || break; sleep 0.25; done }
  running && { echo "Not installed: MacBridge is waiting for you in an open card or window. Close it and try again."; exit 1 }
  # The one that's there is kept, so Setup can go back to it.
  now="$(plutil -extract CFBundleShortVersionString raw /Applications/MacBridge.app/Contents/Info.plist 2>/dev/null || true)"; keep="$HOME/Library/Application Support/MacBridge/Versions"
  [[ -n "$now" && "$now" != "$(<VERSION)" ]] && { mkdir -p "$keep"; rm -rf "$keep/MacBridge $now.app"; ditto /Applications/MacBridge.app "$keep/MacBridge $now.app" }
  # Swapped in one step, so a helper can never start a half-copied app.
  rm -rf /Applications/.MacBridge.new.app; ditto "$app" /Applications/.MacBridge.new.app
  rm -rf /Applications/MacBridge.app; mv /Applications/.MacBridge.new.app /Applications/MacBridge.app
  sleep 0.5; running || open -g /Applications/MacBridge.app --args quiet; echo "Installed in /Applications"
fi
