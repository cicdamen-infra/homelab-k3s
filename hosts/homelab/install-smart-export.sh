#!/usr/bin/env bash
# Export the SSD's SMART data to a file every 5 minutes, for homelab-dashboard's Drive Health (its ADR-0003).
# The dashboard Pod reads the file through a read-only mount of its folder and never touches /dev/sda.
# Safe to re-run: it rewrites the same files. Run with: sudo bash hosts/homelab/install-smart-export.sh
set -euo pipefail

DEVICE=/dev/sda
OUT_DIR=/var/lib/homelab-dashboard/smart
RUNNER=/usr/local/libexec/homelab-smart-export
UNIT=homelab-smart-export

if [ "$(id -u)" -ne 0 ]; then
  echo "ERROR: run as root: sudo bash $0" >&2; exit 1
fi
if ! command -v smartctl >/dev/null; then
  echo "ERROR: smartctl not found. Install smartmontools first: sudo apt-get install smartmontools" >&2; exit 1
fi
if ! command -v python3 >/dev/null; then
  echo "ERROR: python3 is needed to check smartctl's output is JSON." >&2; exit 1
fi

install -d -m 0755 -o root -g root "$OUT_DIR" /usr/local/libexec

# The runner: one read of the drive, written atomically (temp file in the same folder, then rename).
# smartctl's exit status is a bitmask that is often non-zero on a readable drive (bit 6: errors in the drive's log,
# bit 3: the drive says it is failing), and the dashboard interprets smartctl.exit_status from the JSON itself.
# So the file is replaced whenever the output is a JSON object, whatever the status; only empty or non-JSON output
# leaves the last file in place (the dashboard then sees it age and shows it as stale).
cat > "$RUNNER" <<RUNNER
#!/usr/bin/env bash
set -uo pipefail
tmp=\$(mktemp "$OUT_DIR/.smartctl.json.XXXXXX") || exit 1
trap 'rm -f "\$tmp"' EXIT
status=0
# --all only reads: identity, health, attributes and the drive's logs. No self-test, no setting changed.
smartctl --json --all "$DEVICE" > "\$tmp" || status=\$?
if ! python3 -I -c 'import json, sys; assert isinstance(json.load(open(sys.argv[1])), dict)' "\$tmp" 2>/dev/null; then
  echo "smartctl exited \$status with empty or non-JSON output; keeping the last $OUT_DIR/smartctl.json" >&2
  exit 1
fi
chmod 0644 "\$tmp"
mv -f "\$tmp" "$OUT_DIR/smartctl.json"
echo "wrote $OUT_DIR/smartctl.json (smartctl exit status \$status)"
RUNNER
chmod 0755 "$RUNNER"

cat > "/etc/systemd/system/$UNIT.service" <<UNIT
[Unit]
Description=Export $DEVICE SMART data for homelab-dashboard
Documentation=https://github.com/cicdamen-infra/homelab-k3s/blob/main/hosts/homelab/README.md

[Service]
Type=oneshot
ExecStart=$RUNNER
# Sandbox: the only writable path is the output folder and /dev/sda the only device. smartctl opens a SATA drive
# read-write to send SG_IO, so the device rule is rw; what keeps it to reading is the command line (--all).
ProtectSystem=strict
ReadWritePaths=$OUT_DIR
ProtectHome=yes
PrivateTmp=yes
PrivateNetwork=yes
DevicePolicy=closed
DeviceAllow=$DEVICE rw
# SG_IO ATA passthrough needs CAP_SYS_RAWIO; root owns the device and the folder, so nothing else is needed.
CapabilityBoundingSet=CAP_SYS_RAWIO
NoNewPrivileges=yes
ProtectKernelTunables=yes
ProtectKernelModules=yes
ProtectKernelLogs=yes
ProtectControlGroups=yes
ProtectClock=yes
ProtectHostname=yes
RestrictAddressFamilies=AF_UNIX
RestrictNamespaces=yes
RestrictRealtime=yes
RestrictSUIDSGID=yes
LockPersonality=yes
SystemCallArchitectures=native
UNIT

cat > "/etc/systemd/system/$UNIT.timer" <<UNIT
[Unit]
Description=Export $DEVICE SMART data for homelab-dashboard every 5 minutes

[Timer]
OnBootSec=1min
OnUnitActiveSec=5min
AccuracySec=10s

[Install]
WantedBy=timers.target
UNIT

systemctl daemon-reload
systemctl enable --now "$UNIT.timer"
# Run it once now, so the file exists and a broken sandbox shows up here rather than on the dashboard.
if ! systemctl start "$UNIT.service"; then
  echo "ERROR: the first export failed. See: journalctl -u $UNIT.service" >&2; exit 1
fi
# smartctl writes JSON even when it could not open the drive (exit bits 0-1), so check what it read.
if ! python3 -I - "$OUT_DIR/smartctl.json" <<'PY'
import json, sys
smartctl = json.load(open(sys.argv[1])).get("smartctl", {})
status = smartctl.get("exit_status", 1)
for message in smartctl.get("messages", []):
    print("smartctl:", message.get("string", ""), file=sys.stderr)
sys.exit(1 if status & 0b11 else 0)
PY
then
  echo "ERROR: smartctl could not read $DEVICE (messages above). See: journalctl -u $UNIT.service" >&2; exit 1
fi
echo "Installed. $OUT_DIR/smartctl.json is rewritten every 5 minutes by $UNIT.timer."
