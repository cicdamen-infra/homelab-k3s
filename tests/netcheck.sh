#!/usr/bin/env bash
# Verify sandbox network isolation from a throwaway gVisor pod in a sandbox namespace.
# Usage: tests/netcheck.sh [namespace]   (default coding-agents; agents for the legacy sandbox, D46)
# Expected: DNS ok, internet :443 REACHABLE, everything else blocked.
set -euo pipefail
cd "$(dirname "$0")"
ns=${1:-coding-agents}
kubectl -n "$ns" delete pod netcheck --ignore-not-found >/dev/null
kubectl -n "$ns" apply -f netcheck.yaml >/dev/null
kubectl -n "$ns" wait --for=jsonpath='{.status.phase}'=Succeeded pod/netcheck --timeout=180s >/dev/null
kubectl -n "$ns" logs netcheck
kubectl -n "$ns" delete pod netcheck --wait=false >/dev/null
