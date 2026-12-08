#!/usr/bin/env bash
# Mint a GitHub App installation token (valid 1 h) and store it in Secret agents/github-token,
# which the sandboxes mount as a file. The App's private key stays in agents-ops; sandboxes never see it.
# Runs every 20 min from the github-token CronJob, so a token in the Secret always has > 20 min left.
set -euo pipefail
umask 077
API=https://kubernetes.default.svc
SA=/var/run/secrets/kubernetes.io/serviceaccount
NS=agents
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

curl -fsS -X POST \
  -H "Authorization: Bearer $header.$payload.$signature" \
  -H "Accept: application/vnd.github+json" \
  -H "X-GitHub-Api-Version: 2022-11-28" \
  "https://api.github.com/app/installations/$(cat "$APP/installation-id")/access_tokens" > /tmp/response.json

expires=$(jq -r .expires_at /tmp/response.json)
jq -n --rawfile r /tmp/response.json --arg ns "$NS" --arg name "$NAME" '($r | fromjson) as $t | {
    apiVersion: "v1", kind: "Secret",
    metadata: {name: $name, namespace: $ns, labels: {"app.kubernetes.io/managed-by": "github-token-cronjob"}},
    type: "Opaque",
    data: {token: ($t.token | @base64), expires_at: ($t.expires_at | @base64)}
  }' > /tmp/secret.json
rm /tmp/response.json

if k -o /dev/null "$API/api/v1/namespaces/$NS/secrets/$NAME" 2>/dev/null; then
  k -o /dev/null -X PUT -H "Content-Type: application/json" --data @/tmp/secret.json "$API/api/v1/namespaces/$NS/secrets/$NAME"
else
  k -o /dev/null -X POST -H "Content-Type: application/json" --data @/tmp/secret.json "$API/api/v1/namespaces/$NS/secrets"
fi
rm /tmp/secret.json
echo "$NS/$NAME updated, token expires $expires"
