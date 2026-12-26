# platform/coding-agents/ops — operator jobs for the sandboxes

Two jobs that need Kubernetes API access, which the sandboxes in `coding-agents` deliberately lack.

## roll-sandboxes — automatic sandbox restarts

**Why this exists:** the agent-sandbox controller (up to at least v1.0.13) does not recreate a Sandbox's pod when the
Sandbox spec changes. Without this, a new image or setting only takes effect after a manual
`scripts/restart-sandbox.sh <project>`, and Renovate updates would never actually roll out.

**What it does:** after every sync of the `coding-agents` Argo app, Argo runs the `roll-sandboxes` Job (a PostSync hook).
For each Sandbox it compares the pod's creation time with the last time Argo wrote to that Sandbox. A pod older than
that write predates the change, so the Job deletes it; the controller immediately creates a new pod from the new spec.
Workspace and Tailscale data are on PVCs and survive. Sandboxes are restarted one at a time, waiting for each to be
ready. Syncs that do not touch a Sandbox restart nothing.

| File | What |
|---|---|
| `namespace.yaml` | `coding-agents-ops`: the Jobs need Kubernetes API access, which the sandboxes in `coding-agents` deliberately lack. |
| `rbac.yaml` | Per job a ServiceAccount + Role in `coding-agents`. `sandbox-roller`: get/list Sandboxes, get/list/delete pods. `github-token-minter`: see below. |
| `roll-job.yaml` | The PostSync hook Job (non-root, read-only root filesystem, `restricted` Pod Security). |
| `roll-sandboxes.sh` | The logic (bash + curl + jq against the API), mounted from a generated ConfigMap. |

**Heads-up:** a restart ends any agent session that is running in that sandbox (threads and history stay in T3).
Changes only arrive through merges, so merge image updates when no long task is running, or opt a sandbox out with
the label `agents.homelab/auto-restart: "false"` on the Sandbox.

Logs of the last run: `kubectl -n coding-agents-ops logs job/roll-sandboxes`.

## github-token — short-lived GitHub credentials (D37)

**Why this exists:** sandboxes need GitHub access to every personal repo, including ones created later. A long-lived
token with that reach is worth stealing (a malicious package's install script or a prompt-injected agent can read it).
A GitHub App installation token has the same reach but expires after one hour, and only the App's private key can
mint a new one. The key stays here; sandboxes only ever see tokens.

**What it does:** every 20 minutes the `github-token` CronJob signs a JWT with the App key, exchanges it for an
installation token and writes it to Secret `coding-agents/github-token`. Sandboxes mount that Secret at `/run/github`; the
kubelet updates the file in place, so no restarts. `/opt/github/bin/gh` (ConfigMap `github-gh`, first on PATH) exports
the token as `GH_TOKEN` and runs the real gh; it is also git's credential helper.

**Second token (D39):** with `infra-installation-id` in Secret `github-app`, the job also mints `token-infra` from the
App's installation on org `cicdamen-infra` with Contents, Pull requests, Issues and Workflows write (Checks and Commit statuses read; Issues since D42, Workflows since D43),
narrowed at mint time to those permissions only. It covers the repos selected on that installation (D41): to give
agents a repo, add it under the App's *Repository access* in `cicdamen-infra`; no change here. Never select
`t3-agent` (image CI, D31) and never switch the installation to *All repositories*. Every selected repo needs a
`main` ruleset that requires an approval, or the token can push to `main` directly. The wrapper uses it for commands and git remotes in `cicdamen-infra`. Agents
can push branches and open PRs there, but the ruleset on `main` needs one approval, and the App cannot approve its own
PR, so nothing reaches Argo until the operator approves and merges. If minting it fails, the main token is still
written and the Job fails.

| File | What |
|---|---|
| `github-token-cronjob.yaml` | The CronJob (non-root, read-only root filesystem, key and token only in memory). |
| `mint-github-token.sh` | The logic (bash + openssl + curl + jq), mounted from a generated ConfigMap. |
| `rbac.yaml` | `github-token-minter`: get/update Secret `github-token` in `coding-agents`, and `create` for the first run (RBAC cannot limit create to one name). No other Secrets readable. |
| `../gh-wrapper.sh` | The gh wrapper mounted into the sandboxes. |

**Needs:** Secret `github-app` in `coding-agents-ops` (`client-id`, `installation-id`, `private-key.pem`, optionally
`infra-installation-id`), created by hand;
setup in `docs/agent-sandboxes.md` under *GitHub App setup*.

**If it fails:** tokens in the Secret stay valid up to 40 minutes after the last successful run; after that git and gh
in the sandboxes fail to authenticate. Logs: `kubectl -n coding-agents-ops logs job/<latest github-token job>`
(`kubectl -n coding-agents-ops get jobs`). Mint one now: `kubectl -n coding-agents-ops create job --from=cronjob/github-token github-token-now`.
