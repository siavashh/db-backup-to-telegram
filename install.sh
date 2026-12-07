#!/usr/bin/env bash
# Install scripts to /opt/telegram-db-backup and seed /etc/telegram-db-backup.env
# if missing. Does not install cron (run setup-cron.sh after editing env).
#
#   sudo bash install.sh

set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
DEST="${INSTALL_DIR:-/opt/telegram-db-backup}"
ENV_FILE="${TELEGRAM_BACKUP_ENV_FILE:-/etc/telegram-db-backup.env}"

if [[ "$(id -u)" -ne 0 ]]; then
  echo "Run as root: sudo bash install.sh"
  exit 1
fi

mkdir -p "$DEST"
install -m 0755 \
  "$HERE/dump-and-send.sh" \
  "$HERE/watch-and-send.sh" \
  "$HERE/setup-cron.sh" \
  "$DEST/"

if [[ ! -f "$ENV_FILE" ]]; then
  install -m 0600 "$HERE/env.example" "$ENV_FILE"
  echo "Created ${ENV_FILE} from env.example - edit TELEGRAM_* and DB settings."
else
  echo "Keeping existing ${ENV_FILE}"
fi

if [[ ! -f /etc/telegram-db-backup.map && -f "$HERE/project.map.example" ]]; then
  install -m 0644 "$HERE/project.map.example" /etc/telegram-db-backup.map
  echo "Created /etc/telegram-db-backup.map (watch mode only)."
fi

mkdir -p /var/lib/telegram-db-backup

echo ""
echo "Installed to ${DEST}"
echo "Next:"
echo "  1. nano ${ENV_FILE}"
echo "  2. TELEGRAM_BACKUP_ENV_FILE=${ENV_FILE} ${DEST}/dump-and-send.sh"
echo "  3. ${DEST}/setup-cron.sh dump"
