# platform/agents/ops — automatic sandbox restarts

**Why this exists:** the agent-sandbox controller (up to at least v1.0.13) does not recreate a Sandbox's pod when the
Sandbox spec changes. Without this, a new image or setting only takes effect after a manual
`scripts/restart-sandbox.sh <project>`, and Renovate updates would never actually roll out.

**What it does:** after every sync of the `agents` Argo app, Argo runs the `roll-sandboxes` Job (a PostSync hook).
For each Sandbox it compares the pod's creation time with the last time Argo wrote to that Sandbox. A pod older than
that write predates the change, so the Job deletes it; the controller immediately creates a new pod from the new spec.
Workspace and Tailscale data are on PVCs and survive. Sandboxes are restarted one at a time, waiting for each to be
ready. Syncs that do not touch a Sandbox restart nothing.

| File | What |
|---|---|
| `namespace.yaml` | `agents-ops`: the Job needs Kubernetes API access, which the sandboxes in `agents` deliberately lack. |
| `rbac.yaml` | ServiceAccount + Role in `agents`: get/list Sandboxes, get/list/delete pods. Nothing else. |
| `roll-job.yaml` | The PostSync hook Job (non-root, read-only root filesystem, `restricted` Pod Security). |
| `roll-sandboxes.sh` | The logic (bash + curl + jq against the API), mounted from a generated ConfigMap. |

**Heads-up:** a restart ends any agent session that is running in that sandbox (threads and history stay in T3).
Changes only arrive through merges, so merge image updates when no long task is running, or opt a sandbox out with
the label `agents.homelab/auto-restart: "false"` on the Sandbox.

Logs of the last run: `kubectl -n agents-ops logs job/roll-sandboxes`.
