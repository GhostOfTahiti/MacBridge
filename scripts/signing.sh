#!/bin/zsh
# Once per Mac: makes a private signature for your own builds, so macOS keeps MacBridge's permissions after an update.
# It lives in its own keychain file, in the build folder or in $MACBRIDGE_SIGNING. Your login keychain stays as it was. Never share or commit it.
set -euo pipefail
here="${0:A:h:h}"; [[ -f "$here/.local.env" ]] && source "$here/.local.env"; out="${MACBRIDGE_SIGNING:-${MACBRIDGE_BUILD:-$here/.build}/signing}"; key="$out/signing.keychain-db"
[[ -f "$key" ]] && { echo "Already there."; exit 0; }
mkdir -p "$out"; chmod 700 "$out"; umask 077
before=("${(@f)$(security list-keychains -d user | sed -e 's/^ *"//' -e 's/"$//')}")
pass="$(openssl rand -hex 24)"; print -rn -- "$pass" > "$out/pass"; tmp="$(mktemp -d)"
printf '[req]\ndistinguished_name=d\nx509_extensions=x\nprompt=no\n[d]\nCN=MacBridge\n[x]\nbasicConstraints=critical,CA:false\nkeyUsage=critical,digitalSignature\nextendedKeyUsage=critical,codeSigning\n' > "$tmp/c"
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -keyout "$tmp/k" -out "$tmp/p" -config "$tmp/c" 2>/dev/null
/usr/bin/openssl pkcs12 -export -keypbe PBE-SHA1-3DES -certpbe PBE-SHA1-3DES -macalg sha1 -inkey "$tmp/k" -in "$tmp/p" -out "$tmp/i.p12" -passout "pass:$pass" -name MacBridge
security create-keychain -p "$pass" "$key"; security set-keychain-settings "$key"; security unlock-keychain -p "$pass" "$key"
security import "$tmp/i.p12" -k "$key" -P "$pass" -T /usr/bin/codesign > /dev/null
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$pass" "$key" > /dev/null
security list-keychains -d user -s "${before[@]}"
rm -rf "$tmp"; echo "Made. Your next builds use it."
