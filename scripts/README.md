# scripts — operator helpers

Day-to-day tasks that are not cluster state. Run from your Mac with `kubectl` pointed at the cluster.

| Script | What |
|---|---|
| `pair.sh <project> [label]` | Pair a T3 client with `coding-agent-<project>` (a full name also works: `agent-personal` is the legacy sandbox in `agents`, D46): mints a 10-minute token inside the sandbox and prints a QR code. Scan it from inside the T3 app, not the camera. |
| `restart-sandbox.sh <project>` | Recreate a sandbox pod by hand and wait until it is ready. Spec changes roll out on their own ([platform/coding-agents/ops](../platform/coding-agents/ops/README.md)). Workspace and Tailscale state survive. |
| `bump-image.sh [tag]` | Pin the sandbox image to a CI build by digest (default: what `main` points to now). Normally Renovate does this. |
| `update-agent-sandbox.sh <version>` | Upgrade the vendored agent-sandbox release ([platform/agent-sandbox](../platform/agent-sandbox/README.md)) and print what changed. |

The scripts change files or pods; commit and push file changes so Argo picks them up.
