#!/usr/bin/env bash
# Verify sandbox network isolation from a throwaway gVisor pod in the agents namespace.
# Expected: DNS ok, internet :443 REACHABLE, everything else blocked.
set -euo pipefail
cd "$(dirname "$0")"
kubectl -n agents delete pod netcheck --ignore-not-found >/dev/null
kubectl apply -f netcheck.yaml >/dev/null
kubectl -n agents wait --for=jsonpath='{.status.phase}'=Succeeded pod/netcheck --timeout=180s >/dev/null
kubectl -n agents logs netcheck
kubectl -n agents delete pod netcheck --wait=false >/dev/null
