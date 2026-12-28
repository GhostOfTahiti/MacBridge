#!/bin/zsh
# The private accessory app is also the Keychain client. Never rebuild it for a new release.
set -euo pipefail
umask 077
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
cd "${0:A:h:h}"
stop() { print -u2 "Signing stopped. Check the original signing folder and card. See docs/releasing.md."; exit 1; }
case "${1:-}" in
  check) (( $# == 1 )) || stop ;;
  create) (( $# == 3 )) || stop ;;
  migrate|finish-migration|verify) (( $# == 2 )) || stop ;;
  sign) (( $# == 4 )) || stop ;;
  *) stop ;;
esac

privateDir() {
  local listing
  [[ -d "$1" && ! -L "$1" && "$1" == "${1:A}" && "$(stat -f '%u:%Lp' "$1")" == "${EUID}:700" ]] || return 1
  listing="$(ls -lde "$1")" || return 1
  [[ "$listing" != *$'\n'* ]] # No additional ACL entries.
}
regular() { [[ -f "$1" && ! -L "$1" && "$(stat -f '%u:%l' "$1")" == "${EUID}:1" ]]; }
absent() { [[ ! -e "$1" && ! -L "$1" ]]; }
plainTree() {
  local bad
  [[ -d "$1" && "$1" == "${1:A}" ]] || return 1
  bad="$(find "$1" ! -user "$EUID" -o -perm +022 -o \( ! -type d ! -type f \) -o \( -type f -links +1 \))" || return 1
  [[ -z "$bad" ]]
}

sources=(scripts/Signing.swift scripts/SigningCard.swift Sources/MacBridge/{Look,TouchCard}.swift)
opts=(-swift-version 6 -parse-as-library -D SIGNING -target arm64-apple-macosx15.0)
package() {
  local contents="$tmp/MacBridge.app/Contents" old=/Library/Developer/CommandLineTools/SDKs/MacOSX26.sdk
  [[ "$(xcode-select -p)" == /Library/Developer/CommandLineTools && -d "$old" ]] && export SDKROOT="$old"
  mkdir -p "$contents/MacOS" "$contents/Resources"
  cp -R Resources/{Fonts,AppIcon.icns} "$contents/Resources/"
  sed -e "s/@VERSION@/$(<VERSION)/" -e 's/com.inakhiya.macbridge</com.inakhiya.macbridge.signing</' -e '/NSAppleEventsUsageDescription/d' Resources/Info.plist > "$contents/Info.plist"
  swiftc $opts $sources -o "$contents/MacOS/MacBridge"
  codesign --force --sign - --options runtime --timestamp=none "$tmp/MacBridge.app"
  codesign --verify --strict "$tmp/MacBridge.app"

  # mkdir reserves the name once. A partial installation must never be adopted.
  mkdir "$card"
  cp -R "$tmp/MacBridge.app" "$card/"
  ( setopt noclobber; shasum -a 256 < "$contents/MacOS/MacBridge" > "$pin" )
}

verify() {
  local info="$app/Contents/Info.plist" resources="$app/Contents/Resources"
  privateDir "$card" && regular "$pin" && [[ "$(stat -f %Lp "$pin")" == 600 ]] || return 1
  plainTree "$card" && [[ -f "$exe" && -x "$exe" ]] || return 1
  shasum -a 256 < "$exe" | cmp -s - "$pin" || return 1
  codesign --verify --strict -R='identifier "com.inakhiya.macbridge.signing"' "$app" || return 1
  [[ "$(plutil -extract CFBundleName raw "$info")" == MacBridge &&
     "$(plutil -extract CFBundleIdentifier raw "$info")" == com.inakhiya.macbridge.signing &&
     "$(plutil -extract CFBundlePackageType raw "$info")" == APPL &&
     "$(plutil -extract CFBundleDisplayName raw "$info")" == MacBridge &&
     "$(plutil -extract CFBundleExecutable raw "$info")" == MacBridge &&
     "$(plutil -extract CFBundleIconFile raw "$info")" == AppIcon &&
     "$(plutil -extract LSUIElement raw "$info")" == true ]] || return 1
  cmp -s Resources/AppIcon.icns "$resources/AppIcon.icns" && diff -qr Resources/Fonts "$resources/Fonts"
}

mkdir -p "${MACBRIDGE_BUILD:?}"
tmp="$(mktemp -d "${MACBRIDGE_BUILD:A}/card.XXXXXXXX")"
trap 'rm -rf "$tmp"' EXIT
if [[ "$1" == check ]]; then
  folder="$tmp/signing"
  mkdir "$folder"
else
  folder="$2"
fi
privateDir "$folder" || stop
card="$folder/.signing-card"
pin="$folder/.signing-card.sha256"
app="$card/MacBridge.app"
exe="$app/Contents/MacOS/MacBridge"
key="$folder/signing.keychain-db"
legacy="$folder/pass"

if [[ "$1" == check ]]; then
  # Only the test executable runs. Never launch the card or consult local settings.
  package
  verify || stop
  swiftc $opts -D CHECK_TOUCH $sources scripts/CheckTouch.swift -o "$tmp/check"
  "$tmp/check" "$app"
  # A separate invocation from another build folder must reuse this exact client.
  : > "$key"
  MACBRIDGE_BUILD="$tmp/other" scripts/signer.sh verify "$folder"
  mv "$pin" "$tmp/pin"
  ln -s "$tmp/pin" "$pin"
  if verify; then stop; fi
  unlink "$pin"
  mv "$tmp/pin" "$pin"
  mv "$app" "$tmp/saved.app"
  if verify; then stop; fi
  mv "$tmp/saved.app" "$app"
  verify || stop
  printf x >> "$exe"
  if verify; then stop; fi
  exit 0
fi

case "$1" in
  create) absent "$key" && absent "$legacy" && regular "$3" && [[ "$3" == "${3:A}" ]] || stop ;;
  migrate|finish-migration) regular "$key" && regular "$legacy" && [[ "$(stat -f %z "$legacy")" == 48 ]] || stop ;;
  sign|verify) regular "$key" && absent "$legacy" || stop ;;
esac
if [[ "$1" == create || "$1" == migrate ]] && absent "$card" && absent "$pin"; then
  package
fi
verify || stop
[[ "$1" == verify ]] && exit 0
if [[ "$1" == sign ]]; then
  [[ "$3" == "${3:A}" && "${4:t}" == MacBridge.app ]] && regular "$3" && plainTree "$4" || stop
  [[ "$(plutil -extract CFBundleIconFile raw "$4/Contents/Info.plist")" == AppIcon ]] || stop
  cmp -s Resources/AppIcon.icns "$4/Contents/Resources/AppIcon.icns" || stop
fi

# Wait for this exact process, without Launch Services activation or argument rewriting.
completion="$("$exe" "$@")" || exit $?
# security import can write its own progress before the card's final line.
[[ "${completion##*$'\n'}" == "MacBridge signing complete" ]] || stop
