#!/usr/bin/env bash
# Phase 1 — install gVisor (pinned) and register runsc with k3s containerd.
# Does NOT restart k3s. Run with: sudo bash install-gvisor.sh
set -euo pipefail
GVISOR_VERSION=20261123.2
SHA512=bd0c27a0ad9489d5df82bce740512311db01755e2bc5be66564bbdf8febddf8eec46881a1d02fc79f7b2d167b6a320dc7596259df4d20f2e8dcf36db2273e967
URL=https://storage.googleapis.com/gvisor/releases/release/${GVISOR_VERSION}/x86_64/gvisor.tar.bz2
TMPL=/var/lib/rancher/k3s/agent/etc/containerd/config-v3.toml.tmpl

tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
curl -fsSL "$URL" -o "$tmp/gvisor.tar.bz2"
echo "${SHA512}  $tmp/gvisor.tar.bz2" | sha512sum -c -
tar -xjf "$tmp/gvisor.tar.bz2" -C "$tmp" runsc containerd-shim-runsc-v1 gvisor-bin
install -m 0755 -o root -g root "$tmp/runsc" "$tmp/containerd-shim-runsc-v1" /usr/local/bin/
install -d -m 0755 -o root -g root /usr/local/bin/gvisor-bin
install -m 0755 -o root -g root "$tmp"/gvisor-bin/* /usr/local/bin/gvisor-bin/
/usr/local/bin/runsc --version

# runsc options: kubelet uses the systemd cgroup driver on this host.
mkdir -p /etc/containerd
cat > /etc/containerd/runsc.toml <<'TOML'
[runsc_config]
  systemd-cgroup = "true"
TOML

# Extend (not replace) the k3s default containerd 2.x config.
if [ -e "$TMPL" ]; then
  echo "ERROR: $TMPL already exists — not overwriting. Show it to Claude." >&2; exit 1
fi
cat > "$TMPL" <<'TOML'
{{ template "base" . }}

[plugins.'io.containerd.cri.v1.runtime'.containerd.runtimes.runsc]
  runtime_type = "io.containerd.runsc.v1"

[plugins.'io.containerd.cri.v1.runtime'.containerd.runtimes.runsc.options]
  TypeUrl = "io.containerd.runsc.v1.options"
  ConfigPath = "/etc/containerd/runsc.toml"
TOML
echo "Installed. Template written to $TMPL. k3s NOT restarted yet."
