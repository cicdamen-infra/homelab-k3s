# archsmith

Architecture diagram studio: a workspace of diagram specs (`*.arch.yaml`) with a live draw.io preview and a chat
that edits the open spec through Claude. Installable as an app from Safari (File > Add to Dock).
Source and image: [CICDamen/archsmith](https://github.com/CICDamen/archsmith) (CI pushes
`ghcr.io/cicdamen/archsmith:main`; Renovate bumps the digest here). The studio itself is documented in its
[studio guide](https://github.com/CICDamen/archsmith/blob/main/docs/studio.md).

- `archsmith.yaml`: Deployment + Service (:4321) running `archsmith studio /workspace`. gVisor, `replicas: 1` with
  `Recreate`, non-root, read-only root filesystem. `ARCHSMITH_ALLOWED_HOSTS` names the one host it answers for.
  Probes use `/healthz`.
- `networkpolicy.yaml`: in, only Traefik on :4321. Out, DNS and public :443 for the Claude API. The browser loads
  draw.io from `embed.diagrams.net` itself.
- `ingress.yaml`: `https://archsmith.casperdamen.eu`, tailnet only. There is no app login; the tailnet is the boundary.
- `pvc.yaml`: `archsmith-workspace` (`local-path-retain`): the diagram specs, plus ratings, snapshots and lessons in
  `.archsmith/`.
- **No backup.** Losing `archsmith-workspace` loses the diagrams. Copy the ones that matter out with `kubectl cp`
  (below) and keep them in Git.

No `netpol-gate` init container as in steward: the pod holds no tool credentials, only the model token, and the
chat's tools can only touch spec text.

## Secret (by hand, not in Git)

```bash
# Model credential. A token from `claude setup-token` (Claude subscription):
kubectl -n archsmith create secret generic archsmith-model \
  --from-literal=CLAUDE_CODE_OAUTH_TOKEN='<token>'
# or an API key:
#   --from-literal=ANTHROPIC_API_KEY='<key>'
```

The pod starts without it, but every chat turn then answers with the credentials help.

## DNS (by hand)

At TransIP, add an A record `archsmith.casperdamen.eu` → `100.80.102.19` (the homelab's Tailscale IP). Traefik gets
the certificate through DNS-01 on the first request.

## Operations

```bash
kubectl -n archsmith logs deploy/archsmith
kubectl -n archsmith exec deploy/archsmith -- ls -la /workspace
# copy a diagram out, or one in (it shows in the studio's menu without a reload)
kubectl -n archsmith cp <pod>:/workspace/checkout.arch.yaml ./checkout.arch.yaml
kubectl -n archsmith cp ./checkout.arch.yaml <pod>:/workspace/checkout.arch.yaml
```
