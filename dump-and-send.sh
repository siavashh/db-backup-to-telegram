#!/usr/bin/env bash
# Dump a database and send the file to Telegram (sendDocument).
#
# This is the default path for most people (VPS, Docker Compose, bare metal).
# If something else already writes dump files to disk (e.g. Coolify), use
# watch-and-send.sh instead so you do not dump twice.
#
# Required:
#   TELEGRAM_BOT_TOKEN
#   TELEGRAM_CHAT_ID
#
# Postgres — pick ONE connection style:
#   A) Docker:  DB_CONTAINER=my-postgres
#   B) URL:     DATABASE_URL=postgresql://user:pass@host:5432/dbname
#   C) Libpq:   PGHOST / PGPORT / PGUSER / PGPASSWORD / PGDATABASE
#
# MySQL / MariaDB — set ENGINE=mysql|mariadb, then:
#   A) Docker:  DB_CONTAINER=my-mysql  DATABASE_NAME=mydb
#   B) Host:    DATABASE_HOST=127.0.0.1 DATABASE_NAME=mydb DATABASE_USER=…
#
# Optional:
#   LABEL=myapp
#   BACKUP_SCHEMAS=public          # Postgres: comma list, or empty/all for whole DB
#   BACKUP_DIR=/tmp/telegram-db-backups
#   TELEGRAM_CAPTION_PREFIX=MyApp DB
#   TELEGRAM_MESSAGE_THREAD_ID=    # forum topic
#   KEEP_LOCAL=0
#   TELEGRAM_BACKUP_ENV_FILE=/etc/telegram-db-backup.env

set -euo pipefail

ENV_FILE="${TELEGRAM_BACKUP_ENV_FILE:-}"
if [[ -n "$ENV_FILE" && -f "$ENV_FILE" ]]; then
  set -a
  # shellcheck disable=SC1090
  . <(tr -d '\r' <"$ENV_FILE")
  set +a
elif [[ -f /etc/telegram-db-backup.env ]]; then
  set -a
  # shellcheck disable=SC1091
  . <(tr -d '\r' </etc/telegram-db-backup.env)
  set +a
fi

BOT_TOKEN="${TELEGRAM_BOT_TOKEN:-}"
CHAT_ID="${TELEGRAM_CHAT_ID:-}"
THREAD="${TELEGRAM_MESSAGE_THREAD_ID:-${TELEGRAM_TOPIC_ID:-}}"
ENGINE="${ENGINE:-postgres}"
BACKUP_SCHEMAS="${BACKUP_SCHEMAS-public}"
BACKUP_DIR="${BACKUP_DIR:-/tmp/telegram-db-backups}"
CAPTION_PREFIX="${TELEGRAM_CAPTION_PREFIX:-DB backup}"
KEEP_LOCAL="${KEEP_LOCAL:-0}"
CONTAINER="${DB_CONTAINER:-${SUPABASE_DB_CONTAINER:-}}"
LABEL="${LABEL:-backup}"
TIMESTAMP="$(date -u +%Y-%m-%d-%H%M%S)"
MAX_BYTES=$((49 * 1024 * 1024))
PG_USER="${DATABASE_USER:-${PGUSER:-postgres}}"
PG_DB="${DATABASE_NAME:-${PGDATABASE:-postgres}}"

if [[ -z "$BOT_TOKEN" || -z "$CHAT_ID" ]]; then
  echo "Error: set TELEGRAM_BOT_TOKEN and TELEGRAM_CHAT_ID"
  exit 1
fi

mkdir -p "$BACKUP_DIR"

send_document() {
  local file="$1"
  local caption="$2"
  local size
  size="$(stat -f%z "$file" 2>/dev/null || stat -c%s "$file")"
  if (( size > MAX_BYTES )); then
    echo "Error: ${file} is ${size} bytes (> Telegram ~50MB)."
    echo "Compress harder, dump fewer schemas, use S3, or try backupgram (MTProto)."
    return 1
  fi
  echo "Sending $(basename "$file") (${size} bytes) → Telegram…"
  local -a form=(
    -F "chat_id=${CHAT_ID}"
    -F "document=@${file}"
    -F "caption=${caption}"
  )
  if [[ -n "$THREAD" ]]; then
    form+=(-F "message_thread_id=${THREAD}")
  fi
  curl -sS -f "${form[@]}" \
    "https://api.telegram.org/bot${BOT_TOKEN}/sendDocument" >/dev/null
  echo "Sent OK"
}

dump_postgres_to() {
  local schema="$1"
  local out="$2"
  local -a schema_args=()
  [[ -n "$schema" ]] && schema_args=(--schema="$schema")

  if [[ -n "$CONTAINER" ]]; then
    docker exec -t "$CONTAINER" \
      pg_dump -U "$PG_USER" -d "$PG_DB" "${schema_args[@]}" -Fc >"$out"
    return
  fi

  local url="${DATABASE_URL:-${SUPABASE_DB_URL:-}}"
  if [[ -n "$url" ]]; then
    url="${url/postgres:\/\//postgresql:\/\/}"
    pg_dump "$url" "${schema_args[@]}" -Fc -f "$out"
    return
  fi

  if [[ -n "${PGHOST:-}${DATABASE_HOST:-}" ]]; then
    export PGHOST="${PGHOST:-$DATABASE_HOST}"
    export PGPORT="${PGPORT:-${DATABASE_PORT:-5432}}"
    export PGUSER="$PG_USER"
    export PGDATABASE="$PG_DB"
    [[ -n "${DATABASE_PASSWORD:-}" ]] && export PGPASSWORD="$DATABASE_PASSWORD"
    pg_dump "${schema_args[@]}" -Fc -f "$out"
    return
  fi

  echo "Error: postgres needs DB_CONTAINER, DATABASE_URL, or PGHOST/DATABASE_HOST"
  exit 1
}

dump_mysql_family_to() {
  local out="$1"
  local dump_bin="mysqldump"
  [[ "$ENGINE" == "mariadb" ]] && dump_bin="mariadb-dump"
  local db="${DATABASE_NAME:-}"
  if [[ -z "$db" ]]; then
    echo "Error: set DATABASE_NAME for ${ENGINE}"
    exit 1
  fi

  local -a auth=()
  [[ -n "${DATABASE_USER:-}" ]] && auth+=(-u "$DATABASE_USER")
  [[ -n "${DATABASE_PASSWORD:-}" ]] && auth+=(-p"$DATABASE_PASSWORD")

  if [[ -n "$CONTAINER" ]]; then
    docker exec -t "$CONTAINER" "$dump_bin" "${auth[@]}" \
      --single-transaction --routines --triggers "$db" | gzip -c >"$out"
    return
  fi

  local host="${DATABASE_HOST:-${MYSQL_HOST:-}}"
  local port="${DATABASE_PORT:-${MYSQL_PORT:-3306}}"
  if [[ -z "$host" ]]; then
    echo "Error: set DB_CONTAINER or DATABASE_HOST for ${ENGINE}"
    exit 1
  fi
  "$dump_bin" "${auth[@]}" -h "$host" -P "$port" \
    --single-transaction --routines --triggers "$db" | gzip -c >"$out"
}

maybe_verify_pg() {
  local out="$1"
  if command -v pg_restore >/dev/null 2>&1; then
    pg_restore --list "$out" >/dev/null 2>&1 || \
      echo "Warning: pg_restore --list failed for ${out}"
  fi
}

SENT=()

case "$ENGINE" in
  postgres|postgresql|pg)
    # Empty / all / * → one whole-database dump
    if [[ -z "${BACKUP_SCHEMAS}" || "${BACKUP_SCHEMAS}" == "all" || "${BACKUP_SCHEMAS}" == "*" ]]; then
      OUT="${BACKUP_DIR}/${LABEL}-full-${TIMESTAMP}.dump"
      echo "Dumping postgres (whole DB) → ${OUT}"
      dump_postgres_to "" "$OUT"
      maybe_verify_pg "$OUT"
      send_document "$OUT" "${CAPTION_PREFIX} - full - ${TIMESTAMP} UTC"
      SENT+=("$OUT")
      [[ "$KEEP_LOCAL" != "1" ]] && rm -f "$OUT"
    else
      IFS=',' read -ra SCHEMAS <<<"$BACKUP_SCHEMAS"
      for raw in "${SCHEMAS[@]}"; do
        SCHEMA="$(echo "$raw" | xargs)"
        [[ -z "$SCHEMA" ]] && continue
        if ! [[ "$SCHEMA" =~ ^[a-z_][a-z0-9_]*$ ]]; then
          echo "Skip invalid schema: $SCHEMA"
          continue
        fi
        OUT="${BACKUP_DIR}/${LABEL}-${SCHEMA}-${TIMESTAMP}.dump"
        echo "Dumping postgres schema ${SCHEMA} → ${OUT}"
        dump_postgres_to "$SCHEMA" "$OUT"
        maybe_verify_pg "$OUT"
        send_document "$OUT" "${CAPTION_PREFIX} - ${SCHEMA} - ${TIMESTAMP} UTC"
        SENT+=("$OUT")
        [[ "$KEEP_LOCAL" != "1" ]] && rm -f "$OUT"
      done
    fi
    ;;
  mysql|mariadb)
    OUT="${BACKUP_DIR}/${LABEL}-${ENGINE}-${TIMESTAMP}.sql.gz"
    echo "Dumping ${ENGINE} → ${OUT}"
    dump_mysql_family_to "$OUT"
    send_document "$OUT" "${CAPTION_PREFIX} - ${ENGINE} - ${TIMESTAMP} UTC"
    SENT+=("$OUT")
    [[ "$KEEP_LOCAL" != "1" ]] && rm -f "$OUT"
    ;;
  *)
    echo "Error: unsupported ENGINE=${ENGINE} (use postgres, mysql, or mariadb)"
    exit 1
    ;;
esac

echo "Done. Sent ${#SENT[@]} file(s)."
