#!/usr/bin/env bash
# Pin the agent sandbox image to a CI-built tag, by digest.
# Usage: scripts/bump-image.sh            -> newest custom-<sha> tag (latest build of the fork's `custom` branch)
#        scripts/bump-image.sh <tag>      -> a specific tag, e.g. custom-57f96e29b7e8
# Then: review, commit, push, wait for Argo, scripts/restart-sandbox.sh <project>.
set -euo pipefail
repo=cicdamen-infra/t3-agent
file="$(dirname "$0")/../platform/agents/sandboxes/base/kustomization.yaml"
tag=${1:-}
if [ -z "$tag" ]; then
  # Newest successful build of `custom` -> custom-<sha12>
  sha=$(curl -fsS "https://api.github.com/repos/cicdamen-infra/t3code/actions/workflows/sandbox-image.yml/runs?branch=custom&status=success&per_page=1" |
    jq -r '.workflow_runs[0].head_sha')
  tag="custom-${sha:0:12}"
fi
token=$(curl -fsS "https://ghcr.io/token?scope=repository:${repo}:pull" | jq -r .token)
digest=$(curl -fsS -I -H "Authorization: Bearer $token" \
  -H 'Accept: application/vnd.oci.image.index.v1+json, application/vnd.oci.image.manifest.v1+json, application/vnd.docker.distribution.manifest.v2+json' \
  "https://ghcr.io/v2/${repo}/manifests/${tag}" | awk -F': ' 'tolower($1)=="docker-content-digest"{print $2}' | tr -d '\r')
[ -n "$digest" ] || { echo "no digest for ${repo}:${tag}" >&2; exit 1; }
# Replace the digest line of the t3-agent entry (the line after `newName: ghcr.io/...t3-agent`).
python3 - "$file" "$digest" "$tag" <<'EOF'
import re, sys
path, digest, tag = sys.argv[1:]
s = open(path).read()
new, n = re.subn(r"(newName: ghcr\.io/cicdamen-infra/t3-agent\n\s+digest: )\S+.*", rf"\g<1>{digest} # {tag}", s)
if n != 1:
    sys.exit("t3-agent digest line not found")
open(path, "w").write(new)
EOF
echo "t3-agent -> ${tag} (${digest})"
git -C "$(dirname "$0")/.." diff --stat
