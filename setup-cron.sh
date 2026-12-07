#!/usr/bin/env bash
# Install a cron job for dump-and-send.sh (default) or watch-and-send.sh.
#
# Usage (on the server):
#   sudo bash setup-cron.sh              # dump hourly (most people)
#   sudo bash setup-cron.sh dump
#   sudo bash setup-cron.sh watch        # only if dumps already land on disk
#
# Optional: CRON_SPEC='0 */6 * * *' sudo -E bash setup-cron.sh dump
#
# Expects env at /etc/telegram-db-backup.env (or TELEGRAM_BACKUP_ENV_FILE).

set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
MODE="${1:-dump}"
ENV_FILE="${TELEGRAM_BACKUP_ENV_FILE:-/etc/telegram-db-backup.env}"
STATE_DIR="${STATE_DIR:-/var/lib/telegram-db-backup}"
LOG="${BACKUP_LOG:-/var/log/telegram-db-backup.log}"

case "$MODE" in
  dump)
    SCRIPT="${HERE}/dump-and-send.sh"
    CRON_SPEC="${CRON_SPEC:-0 * * * *}"
    ;;
  watch)
    SCRIPT="${HERE}/watch-and-send.sh"
    # Poll often; another process creates the dump files on its own schedule
    CRON_SPEC="${CRON_SPEC:-*/10 * * * *}"
    ;;
  *)
    echo "Usage: $0 [dump|watch]"
    echo "  dump  (default) run pg_dump/mysqldump then Telegram"
    echo "  watch forward new files from BACKUP_ROOT (Coolify / existing dumps)"
    exit 1
    ;;
esac

chmod +x "$SCRIPT" "${HERE}/watch-and-send.sh" "${HERE}/dump-and-send.sh" 2>/dev/null || true

if [[ ! -f "$ENV_FILE" ]]; then
  echo "Missing ${ENV_FILE}"
  echo "Copy env.example → ${ENV_FILE}, fill TELEGRAM_BOT_TOKEN + TELEGRAM_CHAT_ID (+ DB settings), chmod 600."
  exit 1
fi

# shellcheck disable=SC1090
set -a
# shellcheck source=/dev/null
. "$ENV_FILE"
set +a

if [[ -z "${TELEGRAM_BOT_TOKEN:-}" || -z "${TELEGRAM_CHAT_ID:-}" ]]; then
  echo "${ENV_FILE} must set TELEGRAM_BOT_TOKEN and TELEGRAM_CHAT_ID"
  exit 1
fi

if [[ "$MODE" == "dump" ]]; then
  eng="${ENGINE:-postgres}"
  has_src=0
  [[ -n "${DB_CONTAINER:-}${SUPABASE_DB_CONTAINER:-}" ]] && has_src=1
  [[ -n "${DATABASE_URL:-}${SUPABASE_DB_URL:-}" ]] && has_src=1
  [[ -n "${PGHOST:-}${DATABASE_HOST:-}" ]] && has_src=1
  if [[ "$has_src" -eq 0 ]]; then
    echo "Warning: dump mode needs DB_CONTAINER, DATABASE_URL, or DATABASE_HOST/PGHOST in ${ENV_FILE}"
  fi
  echo "Engine: ${eng}"
fi

chmod 600 "$ENV_FILE" 2>/dev/null || true
umask 077
mkdir -p "$STATE_DIR"

CRON_LINE="${CRON_SPEC} TELEGRAM_BACKUP_ENV_FILE=${ENV_FILE} ${SCRIPT} >> ${LOG} 2>&1"
TMP="$(mktemp)"
crontab -l 2>/dev/null | grep -v 'watch-and-send\|dump-and-send\|telegram-db-backup' >"$TMP" || true
echo "$CRON_LINE" >>"$TMP"
crontab "$TMP"
rm -f "$TMP"

echo ""
echo "Installed cron (${MODE}):"
echo "  ${CRON_LINE}"
echo "Env: ${ENV_FILE}"
echo "Log: ${LOG}"
echo ""
echo "Test: TELEGRAM_BACKUP_ENV_FILE=${ENV_FILE} ${SCRIPT}"
