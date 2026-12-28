#!/bin/zsh
# Puts this Mac's address online, on your own Cloudflare account. The domain has to be on that account already.
#   scripts/address.sh macbridge.example.com
# It opens Cloudflare in your browser to sign in, adds one small program and one address, and signs out again.
set -euo pipefail
here="${0:A:h:h}"; [[ -f "$here/.local.env" ]] && source "$here/.local.env"; address="${1:?Which address? For example: scripts/address.sh macbridge.example.com}"
wrangler() { if [[ -x "${WRANGLER:-}" ]]; then "$WRANGLER" "$@"; else npx --yes wrangler@4.177.0 "$@"; fi }
key="$(/Applications/MacBridge.app/Contents/MacOS/MacBridge key)"
[[ "$key" =~ '^[A-Za-z0-9+/=]{88}$' ]] || { print "This Mac's key isn't ready."; exit 1 }
export WRANGLER_SEND_METRICS=false; cd "$here/relay"
print "\nYour browser opens now. Check that it's the right Cloudflare account, then press Allow.\n"
trap 'wrangler logout > /dev/null 2>&1 || print "\nCould not sign out of Cloudflare. Run this again, or remove Wrangler in Cloudflare, My Profile, Access."' EXIT
while true; do
  # Cloudflare only waits two minutes for the Allow button.
  until wrangler login; do print; read -r "?That took too long. Press Return to try again, then press Allow in the browser: "; done
  who="$(wrangler whoami 2>/dev/null | grep -oE '[^ ]+@[^ ]+[a-z]' | head -1)"
  read -r "ok?You're signed in as ${who:-somebody}. Is ${address#*.} on this account? Press Return for yes, or type n: "
  [[ "$ok" == [Nn]* ]] || break
  wrangler logout > /dev/null 2>&1; print "\nSign out at dash.cloudflare.com, sign in to the right account, then press Return here."; read -r
done
wrangler deploy --domain "$address" --var "MAC_KEY:$key"
print "\nChecking $address. A new address can take a few minutes."
for i in {1..60}; do
  curl -fsS -m 8 "https://$address/.well-known/oauth-protected-resource" 2>/dev/null | grep -q '"MacBridge"' && { print "\nIt's online: $address\nNow open MacBridge, Setup, type the address there and press Use it."; exit 0 }
  sleep 5
done
print "\nIt's uploaded, but the address doesn't answer yet. Try https://$address in a browser in a few minutes."; exit 1
