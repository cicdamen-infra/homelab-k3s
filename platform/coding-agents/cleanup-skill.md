---
name: sandbox-cleanup
description: Show where disk space goes in this agent sandbox and clean up safely what agents left behind (finished Claude Code session temp dirs, dead git writes, caches). Use when the user asks to clean up, free space, check disk usage, or when /tmp or /cache is near its limit.
---

# Sandbox cleanup

This sandbox is a Kubernetes pod. `/tmp` (4 GiB) and `/cache` (10 GiB) are emptyDir volumes with a size limit:
going over it gets the pod evicted, which ends every running session. `/workspace` (repos, `HOME`, T3 state) is a
persistent volume on the node's disk.

All work goes through `~/.claude/skills/sandbox-cleanup/cleanup.sh`. Never delete with `rm` yourself: `delete`
re-checks every path (nothing changed for 24 h, no process has anything inside open) right before it removes it.

1. Run `bash ~/.claude/skills/sandbox-cleanup/cleanup.sh report` and summarise it: how full `/tmp` and `/cache`
   are against their limits, and the largest folders under `/workspace`.
2. Run `bash ~/.claude/skills/sandbox-cleanup/cleanup.sh scan`. Each line is `kind  bytes  path  reason`.
   Show the candidates as a table (human sizes), grouped by kind, with the total. If there are none, say so and stop.
3. Ask which to delete: all, some kinds, or specific paths. Wait for the answer.
4. Run `bash ~/.claude/skills/sandbox-cleanup/cleanup.sh delete <path>...` with exactly the approved paths and
   report what it deleted, what it skipped and the space freed.

Rules:
- Only `scan` output can be deleted. If the user wants something else gone (a repo's `node_modules`, old
  transcripts, `.t3` data), explain what it is and what is lost, and leave it to the user unless they insist.
- Never touch uncommitted or unpushed work, `~/.claude/projects` (needed to resume sessions) or `/workspace/.t3`.
- `cache` entries are safe but make the next install or build slower; say so when proposing them.
