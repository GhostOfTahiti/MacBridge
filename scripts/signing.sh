#!/bin/zsh
# Set up a new local identity, or explicitly protect an existing one. See docs/releasing.md.
set -euo pipefail
umask 077
here="${0:A:h:h}"
[[ -f "$here/.local.env" ]] && source "$here/.local.env"
build="${MACBRIDGE_BUILD:-$here/.build}"
out="${MACBRIDGE_SIGNING:-$build/signing}"
build="${build:a}"
out="${out:a}"
[[ "$out" == "${out:A}" && ! -L "$out" ]] || exit 1
key="$out/signing.keychain-db"
card() { MACBRIDGE_BUILD="$build" "$here/scripts/signer.sh" "$1" "$out" "${@:2}"; }
case "${1:-}" in
  migrate|finish-migration)
    (( $# == 1 )) || exit 1
    card "$1"
    if [[ "$1" == migrate ]]; then
      echo "Verified. The old file remains. Confirm your offline backup before finish-migration."
    else
      echo "Verified again. Removed the old password file."
    fi
    exit 0 ;;
  '') (( $# == 0 )) || exit 1 ;;
  *) exit 1 ;;
esac
[[ ! -e "$out/pass" && ! -L "$out/pass" ]] || { echo "Use scripts/signing.sh migrate first."; exit 1; }
if [[ -e "$key" || -L "$key" ]]; then
  card verify
  echo "Already there."
  exit 0
fi
mkdir -p "$out" "$build"
[[ "$out" == "${out:A}" && "$(stat -f '%u:%Lp' "$out")" == "${EUID}:700" ]] || exit 1
before=("${(@f)$(security list-keychains -d user | sed -e 's/^ *"//' -e 's/"$//')}")
[[ -n "${before[1]:-}" ]] || exit 1
tmp="$(mktemp -d "$build/identity.XXXXXXXX")"
trap 'rm -rf "$tmp"; security list-keychains -d user -s "${before[@]}"' EXIT
printf '[req]\ndistinguished_name=d\nx509_extensions=x\nprompt=no\n[d]\nCN=MacBridge\n[x]\nbasicConstraints=critical,CA:false\nkeyUsage=critical,digitalSignature\nextendedKeyUsage=critical,codeSigning\n' > "$tmp/c"
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -keyout "$tmp/k" -out "$tmp/p" -config "$tmp/c" 2>/dev/null
/usr/bin/openssl pkcs12 -export -keypbe PBE-SHA1-3DES -certpbe PBE-SHA1-3DES -macalg sha1 -inkey "$tmp/k" -in "$tmp/p" -out "$tmp/i.p12" -passout pass: -name MacBridge
card create "${tmp:A}/i.p12"
echo "Made. Your next builds use it."
