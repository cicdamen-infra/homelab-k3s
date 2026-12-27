# platform/agent-sandbox — Sandbox controller

The [agent-sandbox](https://github.com/kubernetes-sigs/agent-sandbox) controller and its CRDs. It provides the
`Sandbox` resource (a long-lived pod plus its disks) that each agent environment in [platform/coding-agents](../coding-agents/README.md)
is built from.

## Vendored manifest (`vendor/`)

`sandbox-with-extensions-<version>.yaml` is the controller's official release file, copied unchanged (source URL and
sha256 in `kustomization.yaml`). It is ~9,000 lines, but almost all of that is generated schema, not configuration:
the four CustomResourceDefinitions (Sandbox, SandboxTemplate, SandboxClaim, SandboxWarmPool) embed the complete
OpenAPI schema of a Kubernetes pod spec, with descriptions for every field, so the API server can validate them.
Sandbox and SandboxTemplate are ~4,200 lines each. The controller itself (namespace, service account, RBAC, Service,
Deployment) is ~240 lines.

It is copied into the repo rather than referenced by URL so the version cannot change underneath us, Argo does not
depend on GitHub release downloads, and an upgrade shows up as a reviewable diff. Do not edit it by hand.

## Keeping up

Not every release matters (most change warm pools, claims, the router or SDKs, which we don't use), but security and
bug fixes do. Renovate lists new releases on the homelab-k3s Dependency Dashboard without opening a PR.

To upgrade: `scripts/update-agent-sandbox.sh v1.x.y` downloads the file, records its sha256, updates the
kustomization and prints what changed (images, objects, CRD line counts). Review, commit, push.

## CRD safety

Deleting a CRD deletes every object of that kind, so every Sandbox. The kustomization marks the CRDs
`Prune=false,Delete=false` for Argo, so they survive even if they disappear from the manifest or the app is deleted.

## Known gap

The controller does not recreate a Sandbox's pod when the Sandbox spec changes. The `roll-sandboxes` hook in
[platform/coding-agents/ops](../coding-agents/ops/README.md) covers that.
