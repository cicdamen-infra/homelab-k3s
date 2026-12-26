#!/bin/bash
# Disk report and safe cleanup for an agent sandbox. Used by the sandbox-cleanup skill (cleanup-skill.md).
#
#   cleanup.sh report          where the space goes, against the pod's volume limits
#   cleanup.sh scan            what can go: tab-separated  kind  bytes  path  reason
#   cleanup.sh delete PATH...  delete paths that `scan` lists right now (re-checked, nothing else)
#
# A path is only listed if nothing has changed inside it for QUIET_HOURS and no process has a file,
# working directory or mapping inside it (/proc; works under gVisor). Kinds:
#   claude-tmp   /tmp/claude-<uid>/<project>/<session>: temp dirs of finished Claude Code sessions
#   git-garbage  tmp_pack_* / tmp_idx_* / tmp_obj_* left in a repo by a git write that died
#   cache        a folder under /cache (npm, uv, ...): rebuilt on demand
set -euo pipefail

QUIET_HOURS=${QUIET_HOURS:-24}
# Keep in step with platform/coding-agents/sandboxes/base/sandbox.yaml (emptyDir sizeLimit). Over the limit, the pod is evicted.
TMP_LIMIT_GB=${TMP_LIMIT_GB:-4}
CACHE_LIMIT_GB=${CACHE_LIMIT_GB:-10}
CACHE_DIR=${XDG_CACHE_HOME:-/cache}
REPO_ROOTS=(/workspace/projects /workspace/.t3/worktrees)

human() { numfmt --to=iec --suffix=B "$1"; }
bytes() { du -sb -- "$1" 2>/dev/null | cut -f1; }

# Every path a process of this pod has open, uses as working directory or has mapped.
OPEN=$(mktemp)
trap 'rm -f "$OPEN"' EXIT
for p in /proc/[0-9]*; do
  readlink "$p/cwd" || true
  for f in "$p"/fd/*; do readlink "$f" || true; done
  awk '$6 ~ /^\// {print $6}' "$p/maps" || true
done 2>/dev/null | sed 's/ (deleted)$//' | sort -u > "$OPEN"

in_use() { awk -v p="$1" '$0 == p || index($0, p "/") == 1 { found = 1; exit } END { exit !found }' "$OPEN"; }

# True if nothing in $1 (the path itself included) changed in the last QUIET_HOURS.
quiet() {
  local newest
  newest=$(find "$1" -printf '%T@\n' 2>/dev/null | sort -n | tail -1)
  [[ -n "$newest" ]] && (( ${newest%.*} < $(date +%s) - QUIET_HOURS * 3600 ))
}

emit() {  # kind path reason
  local p=$1 b
  quiet "$2" || return 0
  in_use "$2" && return 0
  b=$(bytes "$2") || return 0
  printf '%s\t%s\t%s\t%s\n' "$p" "$b" "$2" "$3"
}

scan() {
  local d f g
  for d in /tmp/claude-"$(id -u)"/*/*/; do
    [[ -d "$d" ]] && emit claude-tmp "${d%/}" "finished Claude Code session temp dir"
  done
  for g in $(find "${REPO_ROOTS[@]}" -maxdepth 4 -name .git -type d 2>/dev/null); do
    while IFS= read -r f; do
      emit git-garbage "$f" "leftover of a git write that died in ${g%/.git}"
    done < <(find "$g/objects" -maxdepth 2 \( -name 'tmp_pack_*' -o -name 'tmp_idx_*' -o -name 'tmp_obj_*' \) 2>/dev/null)
  done
  for d in "$CACHE_DIR"/*/; do
    [[ -d "$d" ]] && emit cache "${d%/}" "download/build cache, rebuilt on demand"
  done
  return 0
}

report() {
  local used
  echo "== volumes"
  used=$(bytes /tmp); printf '  /tmp      %8s of %sGiB limit (%d%%)\n' "$(human "$used")" "$TMP_LIMIT_GB" $(( used * 100 / (TMP_LIMIT_GB << 30) ))
  used=$(bytes "$CACHE_DIR"); printf '  %-9s %8s of %sGiB limit (%d%%)\n' "$CACHE_DIR" "$(human "$used")" "$CACHE_LIMIT_GB" $(( used * 100 / (CACHE_LIMIT_GB << 30) ))
  printf '  /workspace %7s used (PVC; no hard limit, shares the node disk: %s free)\n' \
    "$(human "$(bytes /workspace)")" "$(df -B1 --output=avail /workspace | tail -1 | xargs numfmt --to=iec --suffix=B)"
  echo "== largest under /workspace"
  du -b -d 3 /workspace 2>/dev/null | sort -rn | awk 'NR > 1 && NR <= 16 { printf "  %8s  %s\n", $1, $2 }' |
    while read -r b p; do printf '  %8s  %s\n' "$(human "$b")" "$p"; done
  echo "== Claude Code transcripts older than 30 days (kept: needed to resume a session)"
  find "$HOME/.claude/projects" -name '*.jsonl' -mtime +30 -printf '%s\n' 2>/dev/null |
    awk '{ n++; s += $1 } END { printf "  %d files, %d bytes\n", n, s }'
}

delete() {
  [[ $# -gt 0 ]] || { echo "delete: give the paths from scan" >&2; exit 2; }
  local listed p b total=0
  listed=$(scan | cut -f3)
  for p in "$@"; do
    p=${p%/}
    if ! grep -qxF -- "$p" <<< "$listed"; then
      echo "skipped  $p  (not in the current scan: changed, in use or not a candidate)" >&2
      continue
    fi
    b=$(bytes "$p")
    rm -rf --one-file-system -- "$p"
    total=$(( total + b ))
    printf 'deleted  %8s  %s\n' "$(human "$b")" "$p"
  done
  printf 'freed    %8s\n' "$(human "$total")"
}

case "${1:-}" in
  report) report ;;
  scan) scan ;;
  delete) shift; delete "$@" ;;
  *) sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 2 ;;
esac
