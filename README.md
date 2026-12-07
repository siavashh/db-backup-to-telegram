# db-backup-to-telegram

Small bash toolkit: dump a database on a schedule and send the file to a Telegram chat.

- **Postgres**, **MySQL**, and **MariaDB**
- Docker container, connection URL, or host client
- Optional **folder watcher** if something else already writes dumps (e.g. Coolify)
- Cron helper included

No SaaS, no agents - just `curl` + `pg_dump` / `mysqldump`.

> Telegram Bot API accepts about **50 MB** per document. Larger dumps need compression, a narrower dump, object storage, or a tool with MTProto upload such as [backupgram](https://github.com/ganiyevuz/backupgram).

## Requirements

- Linux or macOS host that can reach the database
- `bash`, `curl`
- Dump clients: `pg_dump` (Postgres) and/or `mysqldump` / `mariadb-dump`, **or** Docker with the DB container on the same host
- A Telegram bot token and a chat id

## Quick start

```bash
git clone https://github.com/YOUR_USER/db-backup-to-telegram.git
cd db-backup-to-telegram
sudo bash install.sh
sudo nano /etc/telegram-db-backup.env   # token, chat, DB connection
sudo TELEGRAM_BACKUP_ENV_FILE=/etc/telegram-db-backup.env \
  bash /opt/telegram-db-backup/dump-and-send.sh
sudo bash /opt/telegram-db-backup/setup-cron.sh dump   # hourly
```

`setup-cron.sh` defaults to **dump** mode. Use `watch` only when dumps already land on disk.

## Telegram setup

1. Create a bot with [@BotFather](https://t.me/BotFather) and copy the token.
2. Put the bot in a **private** group (Topics optional for multiple apps).
3. Set `TELEGRAM_CHAT_ID` (groups look like `-100…`).
4. Optional forum topic: open the topic link `t.me/c/<n>/<thread>/…` - `<thread>` is `message_thread_id`.

## Configuration

Copy [`env.example`](env.example) to `/etc/telegram-db-backup.env` (`install.sh` does this) and `chmod 600` it.

### Postgres in Docker

```bash
ENGINE=postgres
LABEL=myapp
DB_CONTAINER=my-postgres
DATABASE_USER=postgres
DATABASE_NAME=postgres
BACKUP_SCHEMAS=public          # or all for whole DB
```

### Postgres via URL

Needs `pg_dump` on the host:

```bash
DATABASE_URL=postgresql://user:pass@127.0.0.1:5432/mydb
BACKUP_SCHEMAS=all
```

### Postgres via host vars

```bash
DATABASE_HOST=127.0.0.1
DATABASE_PORT=5432
DATABASE_USER=postgres
DATABASE_PASSWORD=secret
DATABASE_NAME=mydb
```

### MySQL / MariaDB in Docker

```bash
ENGINE=mysql
DB_CONTAINER=my-mysql
DATABASE_NAME=mydb
DATABASE_USER=root
DATABASE_PASSWORD=secret
```

### MySQL on the host

Needs `mysqldump` or `mariadb-dump`:

```bash
ENGINE=mysql
DATABASE_HOST=127.0.0.1
DATABASE_NAME=mydb
DATABASE_USER=root
DATABASE_PASSWORD=secret
```

## Modes

| Mode | Script | Use when |
|------|--------|----------|
| **dump** (default) | `dump-and-send.sh` | Script should create the dump, then send it |
| **watch** | `watch-and-send.sh` | Another process already writes `.dmp` / `.dump` / `.sql(.gz)` under `BACKUP_ROOT` |

### Watch mode (Coolify and friends)

1. Confirm dump files exist (Coolify example: `/data/coolify/backups/databases/`).
2. Set `BACKUP_ROOT`, optional `PROJECT_MAP`, `STATE_FILE` in the env file.
3. Map path substrings to labels / forum topics - see [`project.map.example`](project.map.example):

```text
unique-substring|friendly-name|message_thread_id
```

```bash
sudo bash /opt/telegram-db-backup/setup-cron.sh watch
```

Watch cron defaults to every 10 minutes. The dump schedule still belongs to Coolify (or whatever writes the files).

## Ops

| Task | Command |
|------|---------|
| Manual dump | `TELEGRAM_BACKUP_ENV_FILE=/etc/telegram-db-backup.env bash /opt/telegram-db-backup/dump-and-send.sh` |
| Manual watch scan | same env + `watch-and-send.sh` |
| Re-send one watched file | remove its line from `STATE_FILE`, run the watcher |
| Change schedule | `CRON_SPEC='0 */6 * * *' sudo -E bash /opt/telegram-db-backup/setup-cron.sh dump` |
| Logs | `/var/log/telegram-db-backup.log` after `setup-cron.sh` |

Watcher skips files already recorded (path\|size\|mtime), under 1 KiB, or over ~49 MB.

## Security

- A Telegram chat that receives dumps holds **full database copies**. Private group, trusted members only.
- Prefer a bot used only for backups. `chmod 600` the env file.
- Encrypting before send (`gpg` / `openssl`) is a good extra step; not built in yet.
- This is convenient offsite delivery, not a complete backup strategy. Keep disk or object-storage retention for anything you care about.

## Layout

```text
dump-and-send.sh      # default: dump then send
watch-and-send.sh     # optional: forward existing dump files
setup-cron.sh         # install cron (default: dump, hourly)
install.sh            # copy scripts + seed env
env.example
project.map.example   # watch mode labels / topics
LICENSE               # MIT
```

## Related projects

| Project | Notes |
|---------|-------|
| [backupgram](https://github.com/ganiyevuz/backupgram) | Fuller Postgres product (Docker, retention, restore, large files) |
| [hkfuertes/telegram-db-backup](https://github.com/hkfuertes/telegram-db-backup) | Tiny Docker cron image for MySQL or Postgres |

## License

MIT - see [LICENSE](LICENSE).
