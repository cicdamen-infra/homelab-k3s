# Rebuilding the homelab on a new server

How to bring this cluster up from scratch on a new machine, or on the same machine after a reinstall. Git holds
everything except what is listed under [What is not in Git](#what-is-not-in-git). Plan for that part first.

This guide has not been run end to end. The original cluster was set up step by step while the repo grew: k3s and
Argo CD were installed before this repo existed, and their exact install commands were never recorded. Where a step
is reconstructed rather than copied from what actually ran, it says so. Fix this file while you go.

## Before you start

### Hardware and OS

| | Current node | Needed |
|---|---|---|
| CPU | Intel N97, 4 cores, x86_64 | x86_64: `install-gvisor.sh` downloads the x86_64 build |
| Memory | 11 GiB | The quotas in `platform/coding-agents/` are sized for this. Smaller means fewer sandboxes |
| Disk | One SATA SSD at `/dev/sda` | `install-smart-export.sh` reads `DEVICE=/dev/sda`. Change it for NVMe (`/dev/nvme0`) |
| OS | Ubuntu 24.04, kernel 6.8 | Any systemd distro k3s supports; the host scripts were only run on Ubuntu 24.04 |
| Packages | `smartmontools`, `python3`, `libvirt` | libvirt is optional, see [Host-specific values](#host-specific-values) |

You need `sudo` on the host for the host steps, and `kubectl` on your Mac for the rest.

### Accounts and credentials

Gather these before you start. If you saved the old values (a password manager is the place for them), most can
be reused instead of regenerated.

| What | Used for | Where it goes |
|---|---|---|
| Tailscale tailnet (admin access) | Host networking, sandbox sidecars | Host `tailscale up`; Secret `coding-agents/tailscale-auth` |
| Tailscale auth key: tagged `tag:coding-agent`, reusable, pre-approved, not ephemeral | Sandbox sidecars joining the tailnet | `TS_AUTHKEY` in `coding-agents/tailscale-auth` |
| TransIP account `cicdamen` and an API key pair | DNS records, Let's Encrypt DNS-01 | Host file `/etc/traefik/transip-private-key` |
| Claude subscription token (`claude setup-token`) | Sandboxes, and steward if `model.auth: oauth` | `coding-agents/claude-auth`, `steward/steward-model` |
| GitHub App `cicdamen-agent`: client ID, installation IDs, private key `.pem` | 1-hour GitHub tokens for the sandboxes | `coding-agents-ops/github-app`. Lost the key? Generate a new one on the App's settings page |
| Google OAuth client and refresh token | steward calendar and chat | `steward/gateway-google` |
| VAPID key pair | steward push notifications | `steward/gateway-vapid`. Reuse the old pair, or every device has to re-enable notifications |
| Padel booking site login and login URL | padel-booker | `padel-booker/padel-booker` |
| Dashboard username and password (new is fine) | homelab-dashboard login | `homelab-dashboard/dashboard-login` |

The exact `kubectl create secret` command for each is in the component's README (linked from
[the root README](../README.md#secrets)).

## What is not in Git

Rebuilding from Git gives you every component, but empty. This is what only exists on the old node:

| Data | Where on the old node | If lost |
|---|---|---|
| Sandbox workspace: repos, HOME, T3 threads | PVC `coding-agents/workspace-coding-agent-personal` | Uncommitted and unpushed work, T3 history. Push everything first |
| Sandbox Tailscale state | PVC `coding-agents/tailscale-coding-agent-personal` | Nothing: the sandbox joins as a new machine |
| steward chat history and briefs | PVC `steward/steward-data` | Chat history |
| steward audit log, push subscriptions | PVC `steward/gateway-data` | The audit log; devices re-enable notifications |
| padel-booker preferences and run history | PVC `padel-booker/booker-data` | Preferences need setting again in the UI |
| Dashboard history | PVC `homelab-dashboard/dashboard-data` | 7 days of charts. Not worth moving |
| Let's Encrypt account and certificates | `acme.json` on the traefik PVC in `kube-system` | Nothing: Traefik requests new certificates (rate limits allow this) |
| Argo CD admin password | Secret `argocd/argocd-secret` | Nothing: a new one is generated |
| TransIP API key | `/etc/traefik/transip-private-key` | Make a new key pair at TransIP |
| T3 client pairings | In the sandbox workspace | Pair again with `scripts/pair.sh` |

PVC data is in `/var/lib/rancher/k3s/storage/<pv>_<namespace>_<pvc>/` on the node. See
[Moving data](#optional-moving-data) to carry it over.

## Host-specific values

Some addresses of the current node are written into the manifests. If the new node's Tailscale IP or LAN address
differs, change them in a PR **before** bootstrapping, because Argo deploys whatever is on `main`.
`grep -rn '100.80.102.19\|192.168.2' --exclude-dir=.git .` finds them all.

| Value | Now | Files |
|---|---|---|
| Node Tailscale IP | `100.80.102.19` | `platform/traefik/helmchartconfig.yaml` (two `hostIP`s and `ingressendpoint.ip`), `tests/netcheck.yaml`, ingress comments, docs |
| Node LAN IP (Kubernetes API) | `192.168.2.50` | `workloads/homelab-dashboard/networkpolicy.yaml` (API egress), the startup gates in `platform/coding-agents/sandboxes/base/sandbox.yaml` and `workloads/steward/steward.yaml`, `tests/netcheck.yaml` |
| LAN router | `192.168.2.254` | The same two startup gates, `tests/netcheck.yaml` |
| LAN range | inside `192.168.0.0/16` | The egress `except` lists in the coding-agents, steward and padel-booker NetworkPolicies. A LAN in `10.x` or `172.16/12` needs those lists changed, or pods can reach your LAN |
| Pod and service CIDR | `10.42.0.0/16`, `10.43.0.0/16` (k3s defaults) | `10.42.0.1` (the node, as seen by pods) in the dashboard, padel-booker and steward NetworkPolicies. Keep the k3s defaults |
| libvirt read-only socket | `/var/run/libvirt/libvirt-sock-ro` | `workloads/homelab-dashboard/dashboard.yaml`. The pod **will not start** without it (`type: Socket`). Install libvirt, or remove the mount and `HD_LIBVIRT_SOCKET` |
| SMART device | `/dev/sda` | `hosts/homelab/install-smart-export.sh` |

The startup gates refuse to start a pod until the API and LAN addresses are unreachable. If those addresses are
wrong, the gate passes without testing anything real, so get them right.

## Steps

### 1. Host

Run these in an SSH session on the new node (they need `sudo`).

1. Install the OS and set the hostname to `homelab`. Check the clock is synced (`timedatectl`: "System clock
   synchronized: yes"); padel-booker books at midnight.
2. Install Tailscale and join the tailnet: `curl -fsSL https://tailscale.com/install.sh | sh`, then
   `sudo tailscale up`. Note the Tailscale IP (`tailscale ip -4`).
   If you are replacing the old node, remove the old `homelab` machine in the Tailscale admin console first, or the
   new one is named `homelab-1`.
3. Install k3s, pinned. Reconstructed: the current node runs v1.35.4+k3s1 with default flags (flannel, the built-in
   NetworkPolicy controller, bundled Traefik and local-path all stay on):
   ```sh
   curl -sfL https://get.k3s.io | INSTALL_K3S_VERSION=v1.35.4+k3s1 sh -
   ```
   To reach the API from your Mac over Tailscale, add `INSTALL_K3S_EXEC="--tls-san <tailscale ip>"` so the
   certificate also covers that address.
4. gVisor: `sudo bash hosts/homelab/install-gvisor.sh`, then `sudo systemctl restart k3s`
   ([hosts/homelab](../hosts/homelab/README.md)).
5. SMART export: `sudo apt-get install smartmontools`, then `sudo bash hosts/homelab/install-smart-export.sh`.
6. libvirt, if you keep the dashboard's VM section: `sudo apt-get install libvirt-daemon-system`, and check
   `/var/run/libvirt/libvirt-sock-ro` exists.
7. TransIP key: create an API key pair in the TransIP control panel (account `cicdamen`), then save the private key
   as root-owned `/etc/traefik/transip-private-key`, mode `600`.
8. kubeconfig for your Mac: copy `/etc/rancher/k3s/k3s.yaml` and set `server:` to the node's address.

### 2. Repo and DNS

1. If any [host-specific value](#host-specific-values) changed, open a PR with the new values and merge it.
2. At TransIP, point these A records at the node's Tailscale IP: `argocd`, `dashboard`, `padel` and `steward`
   (all under `casperdamen.eu`).

### 3. Namespaces and Secrets

Argo creates the namespaces too, but the pods need their Secrets the moment they start. Create the namespaces
first, then every Secret from the component READMEs:

```sh
kubectl create namespace coding-agents
kubectl create namespace coding-agents-ops
kubectl create namespace steward
kubectl create namespace padel-booker
kubectl create namespace homelab-dashboard
```

Then the Secrets:
- `coding-agents`: `claude-auth`, `tailscale-auth`
- `coding-agents-ops`: `github-app`
- `steward`: `steward-caller`, `steward-model`, `gateway-google`, `gateway-vapid`
- `padel-booker`: `padel-booker`
- `homelab-dashboard`: `dashboard-login`

Argo takes over the namespaces when it syncs. They get the labels from Git (Pod Security levels included).

Before the sandbox starts, remove the old `coding-agent-personal` machine in the Tailscale admin console. Otherwise
the new one is named `coding-agent-personal-1`.

### 4. Argo CD

Reconstructed: the original Argo was installed before this repo existed.

```sh
kubectl create namespace argocd
# The manifest leaves these two out (platform/argocd). They hold the admin password and session key. Create them empty:
# argocd-server then generates both, and writes the admin password to argocd-initial-admin-secret.
kubectl -n argocd create secret generic argocd-secret
kubectl -n argocd label secret argocd-secret app.kubernetes.io/name=argocd-secret app.kubernetes.io/part-of=argocd
kubectl -n argocd create secret generic argocd-notifications-secret
kubectl apply --server-side -k platform/argocd
kubectl -n argocd rollout status deploy/argocd-server
kubectl apply -f clusters/homelab/root.yaml
```

From here Argo syncs everything in `apps/`. Watch it with `kubectl -n argocd get applications`. Until Traefik has
its certificate the UI is not at `argocd.casperdamen.eu` yet, so use
`kubectl -n argocd port-forward svc/argocd-server 8080:80`. Log in as `admin` with the password from
`kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d`, change it, then
delete `argocd-initial-admin-secret`.

### 5. Check

- Every Application Synced and Healthy: `kubectl -n argocd get applications`.
- Traefik has certificates: `https://argocd.casperdamen.eu` opens from a tailnet device without a warning. If
  Traefik doesn't pick up its config, see [platform/traefik](../platform/traefik/README.md).
- GitHub tokens: `kubectl -n coding-agents-ops create job --from=cronjob/github-token github-token-now`, then its
  logs show `token-infra: ok`.
- Sandbox isolation: `tests/netcheck.sh`.
- Pair the T3 apps again: `scripts/pair.sh personal <label>`, scanned from inside the app.
- Dashboard shows Drive Health (SMART export) and the VM section (libvirt).

## Optional: moving data

For the PVCs you want to keep (see [What is not in Git](#what-is-not-in-git)):

1. On the old node: push all work in the sandbox, then stop the workloads (`kubectl scale --replicas=0`, or delete
   the sandbox pod) so nothing writes. Copy each folder from `/var/lib/rancher/k3s/storage/`, keeping ownership:
   `sudo tar -C /var/lib/rancher/k3s/storage -czpf pvcs.tgz <folders>`.
2. On the new node, after Argo has synced, the PVCs exist and have folders of their own (the PV name in the folder
   name is new). Stop the workload, replace the new folder's contents with the old ones (`sudo tar -xzpf`, keep
   `-p`), and start it again.
3. Traefik's `acme.json`, if you copy it: `chown 0:0` it on the host, or Traefik can't read it.

## Afterwards

- Remove the old node and old sandbox machines from the tailnet if you haven't yet.
- If the old node is gone for good, revoke its TransIP API key.
- Update [hosts/homelab](../hosts/homelab/README.md) with the new machine and addresses, and fix anything in this
  guide that turned out to be wrong.
