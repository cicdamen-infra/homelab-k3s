#!/usr/bin/env bash
# Upgrade the vendored agent-sandbox release file (platform/agent-sandbox/vendor/).
# Why vendored: the version can't change underneath us, Argo doesn't depend on GitHub downloads, and an
# upgrade is a reviewable diff. This script does the mechanical part; you review and commit.
# Usage: scripts/update-agent-sandbox.sh v1.0.13
# Renovate lists new releases on its Dependency Dashboard (homelab-k3s) without opening a PR.
set -euo pipefail
new=${1:?usage: update-agent-sandbox.sh <version, e.g. v1.0.13>}
[[ "$new" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "version must look like v1.2.3" >&2; exit 1; }
dir="$(cd "$(dirname "$0")/.." && pwd)/platform/agent-sandbox"
kust="$dir/kustomization.yaml"
old=$(grep -o -E 'vendor/sandbox-with-extensions-v[0-9.]+\.yaml' "$kust" | grep -o -E 'v[0-9.]+[0-9]')
[ "$old" != "$new" ] || { echo "already on $new"; exit 0; }
url="https://github.com/kubernetes-sigs/agent-sandbox/releases/download/${new}/sandbox-with-extensions.yaml"
oldfile="$dir/vendor/sandbox-with-extensions-${old}.yaml"
newfile="$dir/vendor/sandbox-with-extensions-${new}.yaml"

curl -fsSL -o "$newfile" "$url"
sha=$(sha256sum "$newfile" | cut -d' ' -f1)

# What changed, so the review can focus: images, kinds, and which CRDs changed at all.
summary() { grep -E '^kind:|^  name:|image:' "$1" | sed 's/^ *//'; }
echo "== $old -> $new  (sha256 $sha)"
echo "== objects / images:"
diff <(summary "$oldfile") <(summary "$newfile") && echo "   (no change in objects or images)"
echo "== lines changed per object:"
python3 - "$oldfile" "$newfile" <<'EOF'
import sys, difflib, re
def split(path):
    docs = {}
    for d in open(path).read().split("\n---\n"):
        k = re.search(r"^kind: (\S+)", d, re.M); n = re.search(r"^  name: (\S+)", d, re.M)
        if k and n: docs[f"{k.group(1)} {n.group(1)}"] = d.splitlines()
    return docs
a, b = split(sys.argv[1]), split(sys.argv[2])
for key in sorted(set(a) | set(b)):
    if key not in a: print(f"   + {key} (new)"); continue
    if key not in b: print(f"   - {key} (removed)"); continue
    n = sum(1 for l in difflib.unified_diff(a[key], b[key], n=0) if l[:1] in "+-" and l[:3] not in ("+++", "---"))
    if n: print(f"   ~ {key}: {n} lines")
EOF

rm "$oldfile"
sed -i \
  -e "s|releases/download/${old}/|releases/download/${new}/|" \
  -e "s|^# sha256: .*|# sha256: ${sha}|" \
  -e "s|vendor/sandbox-with-extensions-${old}.yaml|vendor/sandbox-with-extensions-${new}.yaml|" \
  "$kust"
kubectl kustomize "$dir" >/dev/null
echo "== updated $kust; review with: git diff -M --stat; git diff -M platform/agent-sandbox"
echo "   Release notes: https://github.com/kubernetes-sigs/agent-sandbox/releases/tag/${new}"
