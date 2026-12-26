#!/usr/bin/env bash
# Mint GitHub App installation tokens (valid 1 h) and store them in Secret coding-agents/github-token,
# which the sandboxes mount as files. The App's private key stays in coding-agents-ops; sandboxes never see it.
# Runs every 20 min from the github-token CronJob, so a token in the Secret always has > 20 min left.
#   token        installation on CICDamen, all repositories (D37)
#   token-infra  installation on org cicdamen-infra: the repos selected on that installation (D41), push branches
#                and open PRs, and file and update issues (D42), edit workflows (D43); merging needs an approval from the operator (ruleset on main, D39). Only when the
#                github-app Secret has `infra-installation-id`. Permissions stay narrowed here; the repo set is not.
set -euo pipefail
umask 077
API=https://kubernetes.default.svc
SA=/var/run/secrets/kubernetes.io/serviceaccount
NS=coding-agents
NAME=github-token
APP=/github-app # Secret github-app: client-id, installation-id, private-key.pem
k() { curl -fsS --cacert "$SA/ca.crt" -H "Authorization: Bearer $(cat "$SA/token")" "$@"; }
b64url() { openssl base64 -A | tr '+/' '-_' | tr -d '='; }

now=$(date +%s)
header=$(printf '{"alg":"RS256","typ":"JWT"}' | b64url)
# iat 60 s in the past against clock skew; GitHub allows exp at most 10 min ahead.
payload=$(jq -cn --arg iss "$(cat "$APP/client-id")" --argjson now "$now" \
  '{iss: $iss, iat: ($now - 60), exp: ($now + 540)}' | b64url)
signature=$(printf '%s.%s' "$header" "$payload" | openssl dgst -sha256 -sign "$APP/private-key.pem" -binary | b64url)

# mint <installation id> <request body> > response.json
mint() {
  curl -fsS -X POST \
    -H "Authorization: Bearer $header.$payload.$signature" \
    -H "Accept: application/vnd.github+json" \
    -H "X-GitHub-Api-Version: 2022-11-28" \
    --data "$2" \
    "https://api.github.com/app/installations/$1/access_tokens"
}

mint "$(cat "$APP/installation-id")" '{}' > /tmp/main.json
echo '{}' > /tmp/infra.json
infra=none
if [ -s "$APP/infra-installation-id" ]; then
  # A failure here must not keep the main token from being refreshed: write what we have, fail the Job at the end.
  if mint "$(cat "$APP/infra-installation-id")" \
    '{"permissions":{"contents":"write","pull_requests":"write","issues":"write","workflows":"write","checks":"read","statuses":"read"}}' \
    > /tmp/infra.json; then
    infra=ok
  else
    echo '{}' > /tmp/infra.json
    infra=failed
  fi
fi

expires=$(jq -r .expires_at /tmp/main.json)
jq -n --slurpfile m /tmp/main.json --slurpfile i /tmp/infra.json --arg ns "$NS" --arg name "$NAME" '
  $m[0] as $m | $i[0] as $i | {
    apiVersion: "v1", kind: "Secret",
    metadata: {name: $name, namespace: $ns, labels: {"app.kubernetes.io/managed-by": "github-token-cronjob"}},
    type: "Opaque",
    data: ({token: ($m.token | @base64), expires_at: ($m.expires_at | @base64)}
      + if $i.token then {"token-infra": ($i.token | @base64), "expires_at-infra": ($i.expires_at | @base64)} else {} end)
  }' > /tmp/secret.json
rm /tmp/main.json /tmp/infra.json

if k -o /dev/null "$API/api/v1/namespaces/$NS/secrets/$NAME" 2>/dev/null; then
  k -o /dev/null -X PUT -H "Content-Type: application/json" --data @/tmp/secret.json "$API/api/v1/namespaces/$NS/secrets/$NAME"
else
  k -o /dev/null -X POST -H "Content-Type: application/json" --data @/tmp/secret.json "$API/api/v1/namespaces/$NS/secrets"
fi
rm /tmp/secret.json
echo "$NS/$NAME updated, token expires $expires, token-infra: $infra"
[ "$infra" != failed ]
