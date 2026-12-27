#!/usr/bin/env bash
# Recreate sandbox pods that are older than the last change Argo made to their Sandbox.
# Why: agent-sandbox (<= v1.0.13) does not roll a standalone Sandbox's pod when its spec changes.
# Runs as an Argo PostSync hook of the `coding-agents` app. Opt out per Sandbox with label agents.homelab/auto-restart=false.
set -euo pipefail
API=https://kubernetes.default.svc
SA=/var/run/secrets/kubernetes.io/serviceaccount
NS=coding-agents
k() { curl -fsS --cacert "$SA/ca.crt" -H "Authorization: Bearer $(cat "$SA/token")" "$@"; }

# name, opt-out label, time of Argo's last write to the Sandbox (spec/metadata, not status)
k "$API/apis/agents.x-k8s.io/v1beta1/namespaces/$NS/sandboxes" | jq -r '.items[] | [
    .metadata.name,
    (.metadata.labels["agents.homelab/auto-restart"] // "true"),
    ([.metadata.managedFields[]? | select(.manager == "argocd-controller" and (.subresource // "") == "") | .time] | max // "")
  ] | @tsv' > /tmp/sandboxes.tsv

status=0
while IFS=$'\t' read -r name auto changed; do
  if [ "$auto" = "false" ]; then echo "$name: auto-restart disabled, skipping"; continue; fi
  pod=$(k "$API/api/v1/namespaces/$NS/pods/$name" 2>/dev/null || true)
  if [ -z "$pod" ]; then echo "$name: no pod (controller is creating it), skipping"; continue; fi
  created=$(jq -r .metadata.creationTimestamp <<<"$pod")
  uid=$(jq -r .metadata.uid <<<"$pod")
  if [ -z "$changed" ] || [[ ! "$created" < "$changed" ]]; then
    echo "$name: pod ($created) is newer than last Sandbox change (${changed:-never}), nothing to do"; continue
  fi
  echo "$name: pod ($created) predates Sandbox change ($changed) -> recreating"
  k -X DELETE "$API/api/v1/namespaces/$NS/pods/$name" -o /dev/null
  ready=""
  for _ in $(seq 1 120); do # up to 10 min: image pull, netpol gate, t3 startup
    sleep 5
    new=$(k "$API/api/v1/namespaces/$NS/pods/$name" 2>/dev/null || true)
    [ -n "$new" ] || continue
    [ "$(jq -r .metadata.uid <<<"$new")" != "$uid" ] || continue
    ready=$(jq -r '.status.containerStatuses[]? | select(.name == "t3") | .ready' <<<"$new")
    [ "$ready" = "true" ] && break
  done
  if [ "$ready" = "true" ]; then echo "$name: new pod ready"; else echo "$name: new pod NOT ready after 10 min" >&2; status=1; fi
done < /tmp/sandboxes.tsv
exit $status
