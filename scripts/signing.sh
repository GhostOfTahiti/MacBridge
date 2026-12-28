#!/bin/zsh
# Set up a new local identity, or explicitly protect an existing one. See docs/releasing.md.
set -euo pipefail
umask 077
here="${0:A:h:h}"
[[ -f "$here/.local.env" ]] && source "$here/.local.env"
build="${MACBRIDGE_BUILD:-$here/.build}"
out="${MACBRIDGE_SIGNING:-$build/signing}"
key="$out/signing.keychain-db"
case "${1:-}" in
  migrate|finish-migration)
    [[ -f "$key" && ! -L "$key" && -f "$out/pass" && ! -L "$out/pass" ]] || exit 1
    swift "$here/scripts/Signing.swift" "$1" "$out"
    if [[ "$1" == migrate ]]; then
      echo "Verified. The old file remains. Confirm your offline backup before finish-migration."
    else
      echo "Verified again. Removed the old password file."
    fi
    exit 0 ;;
  '') ;;
  *) exit 1 ;;
esac
[[ ! -e "$out/pass" && ! -L "$out/pass" ]] || { echo "Use scripts/signing.sh migrate first."; exit 1; }
[[ -f "$key" ]] && { echo "Already there."; exit 0; }
mkdir -p "$out" "$build"; chmod 700 "$out"
before=("${(@f)$(security list-keychains -d user | sed -e 's/^ *"//' -e 's/"$//')}")
[[ -n "${before[1]:-}" ]] || exit 1
tmp="$(mktemp -d "$build/identity.XXXXXXXX")"
trap 'rm -rf "$tmp"; security list-keychains -d user -s "${before[@]}"' EXIT
printf '[req]\ndistinguished_name=d\nx509_extensions=x\nprompt=no\n[d]\nCN=MacBridge\n[x]\nbasicConstraints=critical,CA:false\nkeyUsage=critical,digitalSignature\nextendedKeyUsage=critical,codeSigning\n' > "$tmp/c"
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -keyout "$tmp/k" -out "$tmp/p" -config "$tmp/c" 2>/dev/null
/usr/bin/openssl pkcs12 -export -keypbe PBE-SHA1-3DES -certpbe PBE-SHA1-3DES -macalg sha1 -inkey "$tmp/k" -in "$tmp/p" -out "$tmp/i.p12" -passout pass: -name MacBridge
swift "$here/scripts/Signing.swift" create "$out" "${tmp:A}/i.p12"
echo "Made. Your next builds use it."
