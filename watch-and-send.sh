#!/usr/bin/env bash
# OPTIONAL: watch a directory for NEW dump files and send them to Telegram.
#
# Use dump-and-send.sh instead if you need the script to create the dump.
# This watcher is for hosts where dumps already land on disk (Coolify
# scheduled backups, another cron, etc.).
#
# Works for any folder with .dmp / .dump / .sql(.gz) — Coolify path is just
# a common default: /data/coolify/backups/databases
#
# Env file (default /etc/telegram-db-backup.env):
#   TELEGRAM_BOT_TOKEN
#   TELEGRAM_CHAT_ID
#   TELEGRAM_MESSAGE_THREAD_ID   optional fallback forum topic
#   BACKUP_ROOT                 default /data/coolify/backups/databases
#   PROJECT_MAP                 optional map file
#   STATE_FILE                  default /var/lib/telegram-db-backup/sent.tsv
#   MAX_BYTES                   default 49000000 (~Telegram Bot API limit)

set -euo pipefail

ENV_FILE="${TELEGRAM_BACKUP_ENV_FILE:-/etc/telegram-db-backup.env}"
if [[ -f "$ENV_FILE" ]]; then
  set -a
  # shellcheck disable=SC1090
  . <(tr -d '\r' <"$ENV_FILE")
  set +a
fi

BOT_TOKEN="${TELEGRAM_BOT_TOKEN:-}"
CHAT_ID="${TELEGRAM_CHAT_ID:-}"
DEFAULT_THREAD="${TELEGRAM_MESSAGE_THREAD_ID:-${TELEGRAM_TOPIC_ID:-}}"
ROOT="${BACKUP_ROOT:-${COOLIFY_BACKUP_ROOT:-/data/coolify/backups/databases}}"
MAP_FILE="${PROJECT_MAP:-/etc/telegram-db-backup.map}"
STATE_FILE="${STATE_FILE:-/var/lib/telegram-db-backup/sent.tsv}"
MAX_BYTES="${MAX_BYTES:-49000000}"

if [[ -z "$BOT_TOKEN" || -z "$CHAT_ID" ]]; then
  echo "Error: TELEGRAM_BOT_TOKEN and TELEGRAM_CHAT_ID missing (check ${ENV_FILE})"
  exit 1
fi

if [[ ! -d "$ROOT" ]]; then
  echo "Error: backup root missing: $ROOT"
  exit 1
fi

mkdir -p "$(dirname "$STATE_FILE")"
touch "$STATE_FILE"

declare -A LABELS=()
declare -A THREADS=()
if [[ -f "$MAP_FILE" ]]; then
  while IFS= read -r line || [[ -n "$line" ]]; do
    line="${line%%#*}"
    line="$(echo "$line" | xargs)"
    [[ -z "$line" ]] && continue
    key="${line%%|*}"
    rest="${line#*|}"
    key="$(echo "$key" | xargs)"
    [[ -z "$key" || -z "$rest" ]] && continue
    if [[ "$rest" == *"|"* ]]; then
      label="${rest%%|*}"
      thread="${rest#*|}"
      thread="${thread%%|*}"
    else
      label="$rest"
      thread=""
    fi
    label="$(echo "$label" | xargs)"
    thread="$(echo "$thread" | xargs)"
    [[ -z "$label" ]] && continue
    LABELS["$key"]="$label"
    THREADS["$key"]="$thread"
  done <"$MAP_FILE"
else
  echo "Warning: no map at $MAP_FILE — filenames use parent folder name"
fi

resolve_for_path() {
  local path="$1"
  local key
  MATCH_LABEL=""
  MATCH_THREAD=""
  for key in "${!LABELS[@]}"; do
    if [[ "$path" == *"$key"* ]]; then
      MATCH_LABEL="${LABELS[$key]}"
      MATCH_THREAD="${THREADS[$key]:-}"
      return 0
    fi
  done
  MATCH_LABEL="$(basename "$(dirname "$path")")"
  MATCH_THREAD=""
}

already_sent() {
  grep -Fxq "$1" "$STATE_FILE" 2>/dev/null
}

mark_sent() {
  echo "$1" >>"$STATE_FILE"
}

send_file() {
  local file="$1"
  local nice_name="$2"
  local caption="$3"
  local thread="${4:-}"
  local size
  size="$(stat -c%s "$file" 2>/dev/null || stat -f%z "$file")"
  if (( size > MAX_BYTES )); then
    echo "Skip (too large for Telegram ${size}B): $file"
    return 1
  fi
  if [[ -n "$thread" ]]; then
    echo "Send → $nice_name (${size} bytes) topic=${thread}"
  else
    echo "Send → $nice_name (${size} bytes)"
  fi
  local -a form=(
    -F "chat_id=${CHAT_ID}"
    -F "document=@${file};filename=${nice_name}"
    -F "caption=${caption}"
  )
  if [[ -n "$thread" ]]; then
    form+=(-F "message_thread_id=${thread}")
  fi
  curl -sS -f "${form[@]}" \
    "https://api.telegram.org/bot${BOT_TOKEN}/sendDocument" >/dev/null
}

SENT=0
SKIPPED=0

while IFS= read -r -d '' file; do
  size="$(stat -c%s "$file" 2>/dev/null || stat -f%z "$file")"
  mtime="$(stat -c%Y "$file" 2>/dev/null || stat -f%m "$file")"
  key="${file}|${size}|${mtime}"

  if already_sent "$key"; then
    SKIPPED=$((SKIPPED + 1))
    continue
  fi

  if (( size < 1024 )); then
    echo "Skip tiny/incomplete: $file"
    continue
  fi

  resolve_for_path "$file"
  label="$MATCH_LABEL"
  thread="${MATCH_THREAD:-$DEFAULT_THREAD}"
  stamp="$(date -u -d "@${mtime}" +%Y-%m-%d-%H%M%S 2>/dev/null || date -u -r "$mtime" +%Y-%m-%d-%H%M%S)"
  ext="${file##*.}"
  # .sql.gz → keep compound extension in the Telegram filename
  base="$(basename "$file")"
  if [[ "$base" == *.sql.gz ]]; then
    nice="${label}-db-${stamp}.sql.gz"
  else
    nice="${label}-db-${stamp}.${ext}"
  fi
  caption="${label} - backup - ${stamp} UTC - $(basename "$file")"

  if send_file "$file" "$nice" "$caption" "$thread"; then
    mark_sent "$key"
    SENT=$((SENT + 1))
  else
    echo "Failed send: $file"
  fi
done < <(
  find "$ROOT" -type f \( \
    -name 'pg-dump-*.dmp' -o \
    -name 'pg-dump-*.dump' -o \
    -name '*.dmp' -o \
    -name '*.dump' -o \
    -name '*.sql' -o \
    -name '*.sql.gz' \
  \) -print0 2>/dev/null
)

echo "Done. sent=${SENT} already_known=${SKIPPED}"
