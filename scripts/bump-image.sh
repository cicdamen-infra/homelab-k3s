#!/usr/bin/env bash
# Pin the agent sandbox image to a CI-built tag, by digest. Normally Renovate does this (PR when :main moves);
# use this script to pin a specific build or when you don't want to wait for Renovate.
# Usage: scripts/bump-image.sh            -> what :main points to now (latest build of cicdamen-infra/t3-agent)
#        scripts/bump-image.sh <tag>      -> a specific build, e.g. 0.1.14-48f5585148d7 (tags are <t3 version>-<sha12>)
# Then: review, commit, push. Argo syncs and the roll-sandboxes hook restarts the sandbox pods (platform/coding-agents/ops).
set -euo pipefail
repo=cicdamen-infra/t3-agent
root="$(dirname "$0")/.."
# Every kustomization that pins the image: the sandboxes and the auto-restart job.
files=("$root/platform/coding-agents/sandboxes/base/kustomization.yaml" "$root/platform/coding-agents/ops/kustomization.yaml")
# legacy agent-personal (D46), until platform/agents is removed
[ -d "$root/platform/agents" ] && files+=("$root/platform/agents/sandboxes/base/kustomization.yaml" "$root/platform/agents/ops/kustomization.yaml")
tag=${1:-main}
token=$(curl -fsS "https://ghcr.io/token?scope=repository:${repo}:pull" | jq -r .token)
digest=$(curl -fsS -I -H "Authorization: Bearer $token" \
  -H 'Accept: application/vnd.oci.image.index.v1+json, application/vnd.oci.image.manifest.v1+json, application/vnd.docker.distribution.manifest.v2+json' \
  "https://ghcr.io/v2/${repo}/manifests/${tag}" | awk -F': ' 'tolower($1)=="docker-content-digest"{print $2}' | tr -d '\r')
[ -n "$digest" ] || { echo "no digest for ${repo}:${tag}" >&2; exit 1; }
# Replace the digest in the `newTag: <tag>@<digest>` line of the t3-agent entry.
python3 - "$digest" "$tag" "${files[@]}" <<'EOF'
import re, sys
digest, tag, *paths = sys.argv[1:]
for path in paths:
    s = open(path).read()
    new, n = re.subn(r"(newName: ghcr\.io/cicdamen-infra/t3-agent\n\s+newTag: [^@\s]+@)sha256:[0-9a-f]+", rf"\g<1>{digest}", s)
    if n != 1:
        sys.exit(f"t3-agent newTag@digest line not found in {path}")
    open(path, "w").write(new)
EOF
echo "t3-agent -> ${tag} (${digest})"
git -C "$root" diff --stat
