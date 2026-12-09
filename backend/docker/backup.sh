#!/bin/sh
# FinTrack backup service (the `backup` service in docker-compose.yml).
#
# Every BACKUP_INTERVAL_MINUTES it takes a consistent snapshot of the SQLite database
# (`fintrack backup`, into /tmp, which is a RAM disk) and stores it with restic in each configured
# repository: an external disk (RESTIC_REPO_SSD) and/or an off-site rest-server (RESTIC_REPO_VM).
# restic encrypts and deduplicates, so the plaintext snapshot never touches a disk, and hourly
# copies of a mostly-unchanged database cost little space. Once a day it prunes old snapshots on
# the disk and checks every repository. Each run reports to BACKUP_PING_URL (a Healthchecks.io
# check or Uptime Kuma push monitor), so a backup that fails or stops running alerts you.
#
# Usage: docker compose run --rm backup <command>
#   loop                            back up now, then every BACKUP_INTERVAL_MINUTES (the default)
#   run                             one backup now (also: docker compose exec backup fintrack-backup run)
#   init                            create missing repositories now (backups also do this)
#   snapshots [ssd|vm]              list snapshots (default: every repository)
#   restore-test [ssd|vm] [id]      restore drill: decrypt and verify a snapshot; changes nothing
#   restore [ssd|vm] [id]           replace the live database (stop the app first; see the docs)
#   restic <ssd|vm> <args...>       any restic command against one repository
#   gen-password                    print a new random RESTIC_PASSWORD
#
# No settings are needed for the external disk: the password is generated on first run (see
# ensure_password) and the disk is /disks/FinTrackBackup. The off-site server (RESTIC_REPO_VM) and
# alerts (BACKUP_PING_URL) go in backend/.env (or backup.env; see backup.env.example), so the
# output of `fintrack show-keys` pasted into backend/.env is all a new computer needs.

set -u
umask 077

STAGE=/tmp/fintrack-backup
SNAPSHOT_NAME=fintrack.db
HOST_TAG=fintrack
MAINTENANCE_STAMP=/cache/last-maintenance
KEEP_POLICY=${BACKUP_KEEP_POLICY:---keep-hourly 48 --keep-daily 31 --keep-weekly 26 --keep-monthly 24 --keep-yearly 10}

log() { echo "$(date '+%Y-%m-%d %H:%M:%S') $*"; }
die() { log "ERROR: $*" >&2; exit 1; }

db_path() {
    case "${DATABASE_URL:-}" in
        sqlite:////*) echo "/${DATABASE_URL#sqlite:////}" ;;
        *) die "backups support SQLite only (DATABASE_URL=${DATABASE_URL:-unset}); use pg_dump for Postgres." ;;
    esac
}

# The disk repository is on by default. RESTIC_REPO_SSD= (set, but empty) turns it off.
RESTIC_REPO_SSD=${RESTIC_REPO_SSD-/disks/FinTrackBackup/fintrack-restic}

repo_url() {
    case "$1" in
        ssd) echo "${RESTIC_REPO_SSD:-}" ;;
        vm) echo "${RESTIC_REPO_VM:-}" ;;
        *) die "unknown repository '$1' (use ssd or vm)" ;;
    esac
}

configured_repos() {
    for name in ssd vm; do
        [ -n "$(repo_url "$name")" ] && echo "$name"
    done
}

# restic against one named repository. The rest-server login (RESTIC_REST_USERNAME/PASSWORD)
# only applies to rest: URLs, so the disk repository ignores it.
repo_list() { configured_repos | tr '\n' ' ' | sed 's/ $//'; }

on_repo() {
    name=$1
    shift
    url=$(repo_url "$name") || exit 1
    [ -n "$url" ] || die "repository '$name' isn't configured (set RESTIC_REPO_$(echo "$name" | tr '[:lower:]' '[:upper:]') in backup.env)"
    RESTIC_REPOSITORY=$url restic "$@"
}

# Report each run to BACKUP_PING_URL, if set. Two kinds of monitor work:
#  - Healthchecks.io (or any URL like it): a plain request means success, URL + /fail a failure.
#  - Uptime Kuma push URLs (.../api/push/...): ?status=up or down (its copied query is replaced).
ping_monitor() {
    [ -n "${BACKUP_PING_URL:-}" ] || return 0
    python - "$BACKUP_PING_URL" "$1" "$2" <<'PY' || log "WARNING: couldn't report to BACKUP_PING_URL"
import sys, urllib.parse, urllib.request
url, status, msg = sys.argv[1], sys.argv[2], sys.argv[3]
if "/api/push/" in url:
    query = urllib.parse.urlencode({"status": status, "msg": msg, "ping": ""})
    url = f"{url.split('?')[0]}?{query}"
elif status != "up":
    url = url.rstrip("/") + "/fail"
try:
    urllib.request.urlopen(url, timeout=20).read()
except Exception as exc:
    sys.exit(f"{exc}")
PY
}

# Check a restored database file: SQLite's integrity check, then row counts per table.
verify_db() {
    python - "$1" <<'PY'
import sqlite3, sys
con = sqlite3.connect(f"file:{sys.argv[1]}?mode=ro", uri=True)
result = con.execute("PRAGMA integrity_check").fetchone()[0]
if result != "ok":
    sys.exit(f"Integrity check FAILED: {result}")
tables = [r[0] for r in con.execute(
    "SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%' ORDER BY name")]
print("Integrity check: ok")
for table in tables:
    count = con.execute(f'SELECT COUNT(*) FROM "{table}"').fetchone()[0]
    print(f"  {table}: {count} rows")
PY
}

# The disk repository counts only while its disk is plugged in, or once it has been used: a
# computer that never had a backup disk just skips it, while an unplugged disk that held backups
# is a failure (and an alert).
DISK_USED_STAMP=/cache/disk-used
disk_connected() {
    url=$(repo_url ssd)
    case "$url" in
        "/"*) [ -d "$(dirname "$url")" ] ;;
        *) return 0 ;;
    esac
}

# An unreachable rest-server makes restic retry for about 15 minutes per command, so check first
# that it answers at all (any HTTP reply counts) and fail the run quickly when it doesn't.
server_reachable() {
    case "$(repo_url "$1")" in
        rest:*) ;;
        *) return 0 ;;
    esac
    python - "$(repo_url "$1")" <<'PY'
import sys, urllib.error, urllib.parse, urllib.request
parts = urllib.parse.urlsplit(sys.argv[1][len("rest:"):])
url = f"{parts.scheme}://{parts.hostname}{':' + str(parts.port) if parts.port else ''}/"
try:
    urllib.request.urlopen(url, timeout=15)
except urllib.error.HTTPError:
    pass  # it answered
except Exception as exc:
    sys.exit(f"can't reach {parts.hostname}: {exc}")
PY
}

# Daily: drop old snapshots from the disk (the off-site server is append-only, so it can't
# be pruned from here, by design) and check every repository. Runs once per calendar day.
maintenance() {
    today=$(date +%F)
    [ "$(cat "$MAINTENANCE_STAMP" 2>/dev/null)" = "$today" ] && return 0
    ok=1
    for name in "$@"; do
        if [ "$name" = ssd ]; then
            # shellcheck disable=SC2086  # KEEP_POLICY is a list of flags
            on_repo ssd forget --host "$HOST_TAG" $KEEP_POLICY --prune --quiet || ok=0
            on_repo ssd check --read-data-subset=10% --quiet || ok=0
        else
            on_repo "$name" check --quiet || ok=0
        fi
    done
    if [ "$ok" = 1 ]; then
        echo "$today" > "$MAINTENANCE_STAMP"
        return 0
    fi
    return 1
}

run_backup() {
    failed=""
    active=""
    for name in $(configured_repos); do
        if [ "$name" = ssd ] && ! disk_connected; then
            if [ -f "$DISK_USED_STAMP" ]; then
                log "ERROR: the backup disk isn't connected (expected $(dirname "$(repo_url ssd)"))"
                failed="$failed ssd"
            fi
            continue
        fi
        if ! server_reachable "$name"; then
            log "ERROR: backup to $name failed (server unreachable)"
            failed="$failed $name"
            continue
        fi
        active="$active $name"
    done
    if [ -z "$active" ] && [ -z "$failed" ]; then
        log "ERROR: nowhere to back up: plug in a disk named FinTrackBackup, or set RESTIC_REPO_VM"
        ping_monitor down "nowhere to back up"
        return 1
    fi

    rm -rf "$STAGE"
    if ! fintrack backup --plaintext --dest "$STAGE" --keep 1 >/dev/null; then
        log "ERROR: couldn't snapshot the database"
        ping_monitor down "database snapshot failed"
        rm -rf "$STAGE"
        return 1
    fi
    snapshot=$(ls "$STAGE"/fintrack-*.db)

    done_repos=""
    for name in $active; do
        ensure_repo "$name" || true
        if on_repo "$name" backup --host "$HOST_TAG" --tag fintrack --quiet \
            --stdin --stdin-filename "$SNAPSHOT_NAME" < "$snapshot"; then
            log "backed up to $name"
            done_repos="$done_repos $name"
            [ "$name" = ssd ] && touch "$DISK_USED_STAMP"
        else
            log "ERROR: backup to $name failed"
            failed="$failed $name"
        fi
    done
    rm -rf "$STAGE"

    # shellcheck disable=SC2086  # a list of repository names
    if [ -n "$done_repos" ] && ! maintenance $done_repos; then
        failed="$failed maintenance"
        log "ERROR: daily prune/check failed (it will retry next run)"
    fi

    if [ -n "$failed" ]; then
        ping_monitor down "failed:$failed"
        return 1
    fi
    ping_monitor up "ok:$done_repos"
}

# Create a repository the first time it's used. restic exits with 10 only when there is no
# repository at all (a wrong password is 12), so an existing one is never touched. A disk
# repository is only created while its disk is mounted (the folder above it exists): an unplugged
# disk must fail the backup, not get a new repository on the computer's own disk.
ensure_repo() {
    name=$1
    on_repo "$name" cat config >/dev/null 2>&1
    [ $? -eq 10 ] || return 0
    url=$(repo_url "$name")
    case "$url" in
        "/"*) [ -d "$(dirname "$url")" ] || return 0 ;;
    esac
    log "$name: creating the backup repository"
    on_repo "$name" init --quiet
}

init_repos() {
    for name in $(configured_repos); do
        ensure_repo "$name" || die "couldn't create the $name repository"
    done
    log "repositories ready: $(repo_list)"
}

restore_test() {
    name=${1:-ssd}
    id=${2:-latest}
    out=/tmp/restore-test.db
    rm -f "$out"
    log "Restoring snapshot '$id' from $name into memory..."
    on_repo "$name" snapshots --host "$HOST_TAG" "$id" || die "couldn't read snapshot '$id'$PASSWORD_HINT"
    on_repo "$name" dump "$id" "/$SNAPSHOT_NAME" > "$out" || { rm -f "$out"; die "restore failed$PASSWORD_HINT"; }
    verify_db "$out" || { rm -f "$out"; die "the restored database is damaged"; }
    rm -f "$out"
    log "Restore drill passed: $name snapshot '$id' decrypts and is a valid database. Nothing was changed."
}

restore_live() {
    name=${1:-ssd}
    id=${2:-latest}
    db=$(db_path) || exit 1
    health=${BACKEND_HEALTH_URL:-http://backend:8000/api/v1/health}
    if python -c "import sys, urllib.request; urllib.request.urlopen(sys.argv[1], timeout=3)" "$health" 2>/dev/null; then
        die "FinTrack is still running. Stop it first: docker compose stop backend frontend backup
       then run: docker compose run --rm --no-deps backup restore $name $id"
    fi
    tmp="$db.restoring"
    rm -f "$tmp"
    log "Restoring snapshot '$id' from $name..."
    on_repo "$name" dump "$id" "/$SNAPSHOT_NAME" > "$tmp" || { rm -f "$tmp"; die "restore failed$PASSWORD_HINT"; }
    verify_db "$tmp" || { rm -f "$tmp"; die "the restored database is damaged; the live one was left as is"; }

    if [ -f "$db" ]; then
        old="$db.before-restore-$(date +%Y%m%d-%H%M%S)"
        mv "$db" "$old"
        for suffix in -wal -shm; do
            [ -f "$db$suffix" ] && mv "$db$suffix" "$old$suffix"
        done
        log "The previous database was kept as $old"
    fi
    mv "$tmp" "$db"
    log "Restored. Start FinTrack again: docker compose up -d"
}

loop() {
    interval=$(( ${BACKUP_INTERVAL_MINUTES:-60} * 60 ))
    # Exit promptly on `docker compose stop` (sleep runs in the background so the trap fires).
    trap 'log "stopping"; exit 0' TERM INT
    log "backing up every ${BACKUP_INTERVAL_MINUTES:-60} minutes"
    while :; do
        run_backup || true
        sleep "$interval" &
        wait $!
    done
}

# The backup password: RESTIC_PASSWORD if set (backend/.env or backup.env), otherwise one generated
# on first run and kept next to FinTrack's other keys in the data volume. It is never part of the
# backups themselves; `fintrack show-keys` prints it for your password manager.
PASSWORD_HINT=". If it says \"wrong password\": put the RESTIC_PASSWORD from your password manager in backend/.env."
ensure_password() {
    [ -n "${RESTIC_PASSWORD:-}${RESTIC_PASSWORD_FILE:-}" ] && return 0
    file="$(dirname "${KEYS_FILE:-/data/keys.env}")/backup-password"
    if [ ! -s "$file" ]; then
        tmp="$file.$$"
        python -c "import secrets; print(secrets.token_urlsafe(32))" > "$tmp" || die "couldn't create $file"
        # ln fails if the file appeared meanwhile, so two first runs can't save different passwords.
        ln "$tmp" "$file" 2>/dev/null || true
        rm -f "$tmp"
        log "generated a backup password; save it with: docker compose exec backend fintrack show-keys"
    fi
    export RESTIC_PASSWORD_FILE="$file"
}
[ "${1:-}" = gen-password ] || ensure_password

command=${1:-loop}
[ $# -gt 0 ] && shift
case "$command" in
    loop) loop ;;
    run) run_backup ;;
    init) init_repos ;;
    snapshots)
        if [ $# -gt 0 ]; then
            on_repo "$1" snapshots
        else
            for name in $(configured_repos); do
                echo "== $name"
                on_repo "$name" snapshots
            done
        fi
        ;;
    restore-test) restore_test "$@" ;;
    restore) restore_live "$@" ;;
    restic)
        [ $# -gt 0 ] || die "usage: restic <ssd|vm> <restic arguments>"
        name=$1
        shift
        on_repo "$name" "$@"
        ;;
    gen-password) python -c "import secrets; print('RESTIC_PASSWORD=' + secrets.token_urlsafe(32))" ;;
    *) die "unknown command '$command'. Commands: loop run init snapshots restore-test restore restic gen-password" ;;
esac
