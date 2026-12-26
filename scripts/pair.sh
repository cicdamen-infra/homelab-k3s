#!/usr/bin/env bash
# Pair a T3 Code client (phone/Mac) with a project sandbox over Tailscale.
# Usage: scripts/pair.sh <project> [label]      e.g. scripts/pair.sh personal iphone-app
# Scan the QR from INSIDE the T3 app (Add environment). The iPhone camera opens it in the
# browser, which consumes the one-time token for a web session instead.
# Mints a 10-minute pairing token inside the sandbox and prints a QR code for
# https://coding-agent-<project>.<tailnet>/pair#token=... (t3 pair alone would advertise 127.0.0.1).
set -euo pipefail
project=${1:?usage: pair.sh <project> [label]}
case $project in
  agent-*) name=$project; ns=agents ;;                  # legacy sandbox (D46), e.g. agent-personal
  coding-agent-*) name=$project; ns=coding-agents ;;
  *) name="coding-agent-${project}"; ns=coding-agents ;;
esac
label=${2:-phone}
tailnet=${TAILNET:-$(tailscale status --json | jq -r .MagicDNSSuffix)} # e.g. tailXXXX.ts.net
host="${name}.${tailnet}"
kubectl -n "$ns" exec -it "$name" -c t3 -- sh -c '
  tok=$(t3 pair --base-dir /workspace/.t3 --ttl 10m --label "$1" 2>/dev/null | sed -n "s/^Token: //p")
  [ -n "$tok" ] || { echo "t3 pair failed" >&2; exit 1; }
  url="https://$2/pair#token=$tok"
  uvx -q --from qrcode==8.2 qr "$url"
  echo
  echo "Pairing URL: $url"
  echo "Manual entry in the app: host $2  code $tok"
  echo "Expires in 10 minutes."
' sh "$label" "$host"
