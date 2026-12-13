# Host: homelab

Setup that lives on the node itself rather than in Kubernetes. These steps need `sudo`.
They are kept in this repo so the node can be rebuilt the same way: every version is pinned and checksummed.

Machine: bare-metal Intel N97 (4 cores, 11 GiB), Ubuntu 24.04, k3s v1.35.4+k3s1 (containerd 2.x).
LAN 192.168.2.50, Tailscale 100.80.102.19.

## gVisor runtime

**Why:** agent sandboxes run code we did not write (dependencies, agent-generated scripts). A normal container shares
the host kernel, so a kernel bug can be an escape. gVisor puts a user-space kernel between the container and the host:
the sandbox's system calls hit gVisor, not Linux. Kubernetes cannot install a container runtime by itself, so this
part is a host script; the cluster side (the `gvisor` RuntimeClass that pods select) is in `platform/gvisor/`.

```sh
sudo bash hosts/homelab/install-gvisor.sh   # pinned release, sha512-checked, does not restart k3s
sudo systemctl restart k3s                   # ask first: briefly interrupts the API
```

What the script does:
- Installs `runsc`, `containerd-shim-runsc-v1` and the `gvisor-bin/` helper folder into `/usr/local/bin`.
  runsc looks for `gvisor-bin/gvisor_sentry` next to itself.
- Writes `/etc/containerd/runsc.toml` with `systemd-cgroup = "true"`, because the kubelet uses the systemd cgroup driver.
- Writes `/var/lib/rancher/k3s/agent/etc/containerd/config-v3.toml.tmpl`. It starts with
  `{{ template "base" . }}` and adds the `runsc` runtime. On k3s with containerd 2.x the file is
  `config-v3.toml.tmpl`, not `config.toml.tmpl`.

Check: `sudo grep -A6 runtimes.runsc /var/lib/rancher/k3s/agent/etc/containerd/config.toml`.
The `gvisor` RuntimeClass itself is managed by Argo in `platform/gvisor/`.

To upgrade, update `GVISOR_VERSION` and `SHA512` in the script, re-run it, and restart k3s.

## SMART export for the dashboard

**Why:** homelab-dashboard shows the SSD's Drive Health and Temperature from SMART data. Reading SMART means sending
ATA commands to `/dev/sda`, which a Pod could only do with the device in its device cgroup and `CAP_SYS_RAWIO`, and
that capability allows any passthrough command, writes included (`readOnly` doesn't stop opening a device for
write). So the host reads the drive instead and the Pod reads a file: it gets no device and no capability
(homelab-dashboard ADR-0003). The cost is freshness: the reading is at most about 5 minutes old.

```sh
sudo bash hosts/homelab/install-smart-export.sh   # safe to re-run
```

What the script does:
- Stops if `smartctl` is missing (it is installed on `homelab`; otherwise `sudo apt-get install smartmontools`), or
  `python3`, which checks that the output is JSON.
- Writes `/usr/local/libexec/homelab-smart-export`, which runs `smartctl --json --all /dev/sda` (only reads: no
  self-test, no setting changed) and writes the output to a temp file in `/var/lib/homelab-dashboard/smart/`, then
  renames it to `smartctl.json` there, so a reader never sees half a file. smartctl's exit status is a bitmask that
  is often non-zero on a working drive, and the dashboard reads `smartctl.exit_status` from the JSON, so the file
  is replaced on any status; only empty or non-JSON output leaves the old file (which the dashboard then shows as
  stale after 15 minutes).
- Writes `homelab-smart-export.service`, sandboxed: read-only system, writable only in that folder, no network, no
  home, private `/tmp`, `/dev/sda` the only device, and `CAP_SYS_RAWIO` the only capability. smartctl opens a SATA
  drive read-write to send its commands, so the device rule allows that; only the command (`--all`) keeps it to
  reading.
- Writes `homelab-smart-export.timer` (1 minute after boot, then every 5 minutes), enables it, and runs the
  service once. It fails if that run couldn't read the drive (for example if the sandbox blocks it), with
  smartctl's messages.

The dashboard Pod mounts the folder (not the file, which a rename would replace under a file mount) read-only at
`/host/smart` (`workloads/homelab-dashboard/`). Until the script has run, Drive Health shows "unavailable".

Check:
```sh
systemctl list-timers homelab-smart-export.timer
sudo cat /var/lib/homelab-dashboard/smart/smartctl.json | head
journalctl -u homelab-smart-export.service -n 5   # "wrote ... (smartctl exit status 0)"
```
