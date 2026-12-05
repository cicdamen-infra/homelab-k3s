#!/usr/bin/env bash
# Recreate a sandbox pod so it picks up Sandbox spec changes (e.g. a new image tag).
# agent-sandbox v1.0.12 does not roll standalone Sandbox pods when the spec changes.
# Workspace and Tailscale state live on PVCs and survive.
# Usage: scripts/restart-sandbox.sh <project>      e.g. scripts/restart-sandbox.sh test
set -euo pipefail
project=${1:?usage: restart-sandbox.sh <project>}
name="agent-${project}"
want=$(kubectl -n agents get sandbox "$name" -o jsonpath='{.spec.podTemplate.spec.containers[0].image}')
have=$(kubectl -n agents get pod "$name" -o jsonpath='{.spec.containers[0].image}' 2>/dev/null || true)
echo "spec image: $want"
echo "pod image:  ${have:-<no pod>}"
kubectl -n agents delete pod "$name" --ignore-not-found
echo "Waiting for $name to be ready..."
for _ in $(seq 1 60); do
  if [ "$(kubectl -n agents get pod "$name" -o jsonpath='{.status.containerStatuses[?(@.name=="t3")].ready}' 2>/dev/null)" = true ]; then
    kubectl -n agents get pod "$name"
    exit 0
  fi
  sleep 5
done
echo "Timed out; check: kubectl -n agents describe pod $name" >&2
exit 1
