#!/usr/bin/env bash
# Manually recreate a sandbox pod (e.g. to get a clean process state).
# Spec changes normally roll out on their own via the roll-sandboxes hook (platform/agents/ops).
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
