#!/bin/zsh
# Prepare a ZIP only. See docs/releasing.md for the clean run and certificate check.
set -euo pipefail
export GIT_NO_REPLACE_OBJECTS=1
cd "${0:A:h:h}"
[[ $# == 2 && "$1" == <-> && "$2" =~ '^[0-9a-f]{64}$' ]] || { echo "Usage: scripts/release.sh RUN_ID CERTIFICATE_SHA256"; exit 1; }
commit="$(git rev-parse --verify HEAD)"
changes="$(git status --porcelain --untracked-files=no)"
[[ -z "$changes" ]] || { echo "Commit or set aside tracked changes first."; exit 1; }
curl -fsS --max-time 30 "https://api.github.com/repos/GhostOfTahiti/MacBridge/actions/runs/$1" | swift scripts/VerifyRun.swift "$commit"
[[ -f .local.env ]] && source .local.env
: "${MACBRIDGE_BUILD:?Choose a build folder}" "${MACBRIDGE_SIGNING:?Choose the existing signing identity}"
export MACBRIDGE_SIGNING="${MACBRIDGE_SIGNING:A}"
mkdir -p "$MACBRIDGE_BUILD"
work="$(mktemp -d "${MACBRIDGE_BUILD:A}/release.XXXXXXXX")"
mkdir "$work/source"
git archive "$commit" | tar -x -C "$work/source"
export MACBRIDGE_BUILD="$work/build"
"$work/source/scripts/build.sh"
cd "$work"
verify() {
  codesign --verify --strict "$1"
  codesign -d --extract-certificates="$work/$3" "$1"
  [[ "$(shasum -a 256 "$work/${3}0" | cut -d' ' -f1)" == "$2" ]] || { echo "Unexpected signing certificate."; exit 1; }
}
verify build/MacBridge.app "$2" original
ditto -c -k --keepParent build/MacBridge.app candidate.zip
ditto -x -k candidate.zip unpacked
verify unpacked/MacBridge.app "$2" unpacked-cert
mkdir pending
mv candidate.zip pending/MacBridge.zip
cd pending
shasum -a 256 MacBridge.zip > MacBridge.zip.sha256
shasum -a 256 -c MacBridge.zip.sha256
cd ..
mv pending ready
echo "Prepared $commit in $work/ready"
