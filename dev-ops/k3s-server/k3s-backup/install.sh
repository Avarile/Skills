#!/bin/sh
# install.sh: install k3s-backup as root-owned files plus systemd timers.
#   sudo ./install.sh              install / upgrade (keeps an existing /etc/k3s-backup/config.toml)
#   sudo ./install.sh --uninstall  remove the tool and timers (backups on /mnt/storage are kept)
set -eu

[ "$(id -u)" -eq 0 ] || { echo "run with sudo" >&2; exit 1; }
cd "$(dirname "$0")"

UNITS="k3s-backup.service k3s-backup.timer k3s-backup-verify.service k3s-backup-verify.timer"

if [ "${1:-}" = "--uninstall" ]; then
  systemctl disable --now k3s-backup.timer k3s-backup-verify.timer 2>/dev/null || true
  for u in $UNITS; do rm -f "/etc/systemd/system/$u"; done
  rm -f /usr/local/sbin/k3s-backup /usr/local/sbin/k3s-backup-verify
  rm -rf /usr/local/share/doc/k3s-backup
  systemctl daemon-reload
  echo "uninstalled. kept: /etc/k3s-backup/ and /mnt/storage/k3s-backup/"
  exit 0
fi

python3 -c 'import sys; sys.exit(0 if sys.version_info >= (3, 11) else 1)' \
  || { echo "python3 >= 3.11 required" >&2; exit 1; }
mountpoint -q /mnt/storage || { echo "/mnt/storage is not mounted" >&2; exit 1; }
[ "$(stat -c %d /mnt/storage)" != "$(stat -c %d /)" ] || { echo "/mnt/storage is on the root disk" >&2; exit 1; }
python3 -c "import ast; ast.parse(open('k3s-backup').read())" || { echo "k3s-backup does not parse" >&2; exit 1; }

install -o root -g root -m 0755 k3s-backup /usr/local/sbin/k3s-backup
ln -sfn k3s-backup /usr/local/sbin/k3s-backup-verify
install -d -o root -g root -m 0755 /etc/k3s-backup
if [ -f /etc/k3s-backup/config.toml ]; then
  echo "keeping existing /etc/k3s-backup/config.toml (new defaults: $(pwd)/config.toml)"
else
  install -o root -g root -m 0644 config.toml /etc/k3s-backup/config.toml
fi
install -d -o root -g root -m 0755 /usr/local/share/doc/k3s-backup
install -o root -g root -m 0644 README.md /usr/local/share/doc/k3s-backup/README.md
for u in $UNITS; do install -o root -g root -m 0644 "systemd/$u" "/etc/systemd/system/$u"; done

install -d -o root -g adm  -m 0750 /mnt/storage/k3s-backup
install -d -o root -g adm  -m 0750 /mnt/storage/k3s-backup/snapshots
install -d -o root -g root -m 0755 /mnt/storage/k3s-backup/status

systemctl daemon-reload
systemd-analyze verify /etc/systemd/system/k3s-backup.service /etc/systemd/system/k3s-backup-verify.service || true
systemctl enable --now k3s-backup.timer k3s-backup-verify.timer

echo
echo "installed $(/usr/local/sbin/k3s-backup --version). Timers:"
systemctl list-timers k3s-backup.timer k3s-backup-verify.timer --no-pager
cat <<'EOF'

First run (about 1 minute), then prove the checks work:
  sudo systemctl start k3s-backup.service && journalctl -u k3s-backup -n 40 --no-pager
  sudo k3s-backup selftest
  sudo k3s-backup verify --deep
  k3s-backup status
EOF
