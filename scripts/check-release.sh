#!/bin/zsh
# Synthetic GitHub responses and a disposable ad hoc helper. No network or release identity.
set -euo pipefail
cd "${0:A:h:h}"
mkdir -p "${MACBRIDGE_BUILD:?}"
tmp="$(mktemp -d "$MACBRIDGE_BUILD/check.XXXXXXXX")"
trap 'rm -rf "$tmp"' EXIT
scripts/signer.sh check
swiftc scripts/VerifyRun.swift -o "$tmp/verify"
run='{"head_sha":"abc","head_branch":"main","event":"workflow_dispatch","status":"completed","conclusion":"success","path":".github/workflows/tests.yml","repository":{"full_name":"GhostOfTahiti/MacBridge"},"head_repository":{"full_name":"GhostOfTahiti/MacBridge"}}'
print -r -- "$run" | "$tmp/verify" abc
for field in abc main workflow_dispatch completed success tests.yml GhostOfTahiti; do
  if print -r -- "${run/$field/wrong}" | "$tmp/verify" abc 2>/dev/null; then
    echo "Accepted a wrong $field value"; exit 1
  fi
done
if "$tmp/verify" abc </dev/null 2>/dev/null; then exit 1; fi

# Exercise the real stop conditions in isolation. Only the fixture builder can run.
tmp=${tmp:A}
mkdir -p "$tmp/scripts" "$tmp/tree/scripts"
print -r -- '#!/bin/zsh' > "$tmp/tree/scripts/build.sh"
print -r -- '[[ "$fault" != build ]]' >> "$tmp/tree/scripts/build.sh"
chmod +x "$tmp/tree/scripts/build.sh"
tar -cf "$tmp/tree.tar" -C "$tmp/tree" scripts
export fixture="$tmp" response="$run" MACBRIDGE_SIGNING="$tmp/fake"
fingerprint="$(printf cert | shasum -a 256 | cut -d' ' -f1)"
cat > "$tmp/scripts/prepare" <<'STUBS'
git() {
  case "$1" in
    rev-parse) echo abc ;;
    status) [[ "$*" == *--untracked-files=no* ]] || echo '?? local.png'
            if [[ "$fault" == tracked ]]; then echo ' M VERSION'; fi ;;
    archive) [[ "$2" == abc && "$fault" != archive ]] && cat "$fixture/tree.tar" ;;
    *) return 1 ;;
  esac
}
curl() { if [[ "$fault" == cached ]]; then print -r -- "${response/workflow_dispatch/push}"; else print -r -- "$response"; fi; [[ "$fault" != network ]] }
swift() { "$fixture/verify" "$2" }
codesign() {
  local stage=${3%%/*}
  [[ "$fault" != "$stage-$1" ]] || return 1
  if [[ "$1" == -d ]]; then
    printf cert > "${2#*=}0"
    if [[ "$fault" == "$stage-cert" ]]; then printf wrong > "${2#*=}0"; fi
  fi
}
ditto() { [[ "$fault" != "$1" ]] || return 1; if [[ "$1" == -c ]]; then printf zip > candidate.zip; fi }
shasum() {
  if [[ "$3" == -c && "$fault" == checksum ]]; then printf corrupt >> MacBridge.zip; fi
  command shasum "$@"
}
STUBS
cat scripts/release.sh >> "$tmp/scripts/prepare"
for fault in none tracked network cached archive build {build,unpacked}-{--verify,-d,cert} -c -x checksum; do
  export fault MACBRIDGE_BUILD="$tmp/out-$fault"
  result=0
  zsh -f "$tmp/scripts/prepare" 123 "$fingerprint" > "$tmp/log" 2>&1 || result=$?
  ready=("$MACBRIDGE_BUILD"/release.*/ready(N))
  if [[ "$fault" == none ]]; then
    (( result == 0 && $#ready == 1 )) || { cat "$tmp/log"; exit 1; }
  elif (( result == 0 || $#ready != 0 )); then
    echo "Prepared despite $fault"; exit 1
  fi
done
echo "Release gate checks passed."
