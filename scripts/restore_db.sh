#!/bin/bash
# Restore a backup made by backup_db.sh.
#
# Usage: restore_db.sh <file .dump or .dump.gpg> <target database> [--confirm-production]
#
# Restore test (throw-away database, name ending in _test):
#   restore_db.sh /home/webapp/backups/backup_20261124_030000.dump webapp_test
# Disaster recovery (overwrites the real database; stop the app first):
#   restore_db.sh backup.dump.gpg webapp_db --confirm-production
#
# - A .gpg file is decrypted with the PRIVATE key, which lives only on the
#   machine that restores, never on the production server.
# - Refuses a database whose name does not end in _test without --confirm-production.
# - pg_restore --clean --if-exists: can be run again on an existing database.
# - Shows how long it took and how many tables were restored.
# A backup is only proven when a restore works: test it regularly.

# shellcheck source-path=SCRIPTDIR source=lib.sh
. "$(dirname "$0")/lib.sh"

FILE="${1:-}"
TARGET="${2:-}"
CONFIRM="${3:-}"

DB_HOST="$(env_val DB_HOST 127.0.0.1)"
DB_PORT="$(env_val DB_PORT 5432)"
DB_USER="$(env_val DB_USER webapp)"
DB_PASSWORD="$(env_val DB_PASSWORD)"

log()   { echo "[RESTORE $(date '+%H:%M:%S')] $*"; }
error() { echo "[RESTORE $(date '+%H:%M:%S')] ERROR $*" >&2; }

if [ -z "$FILE" ] || [ -z "$TARGET" ]; then
    echo "Usage: $0 <file .dump|.dump.gpg> <target database> [--confirm-production]" >&2
    exit 2
fi
if [ ! -f "$FILE" ]; then
    error "file not found: $FILE"
    exit 2
fi
if [[ "$TARGET" != *_test ]] && [ "$CONFIRM" != "--confirm-production" ]; then
    error "database '$TARGET' does not end in _test: add --confirm-production to overwrite it."
    exit 2
fi

PGPASS_TMP=""
PLAIN_TMP=""
# shellcheck disable=SC2317,SC2329  # called by "trap cleanup EXIT"
cleanup() {
    [ -n "$PGPASS_TMP" ] && rm -f "$PGPASS_TMP"
    [ -n "$PLAIN_TMP" ] && rm -f "$PLAIN_TMP"
}
trap cleanup EXIT

if [ -n "$DB_PASSWORD" ]; then
    PGPASS_TMP=$(mktemp /tmp/.pgpass_restore_XXXXXX)
    chmod 600 "$PGPASS_TMP"
    echo "${DB_HOST}:${DB_PORT}:*:${DB_USER}:${DB_PASSWORD}" > "$PGPASS_TMP"
    export PGPASSFILE="$PGPASS_TMP"
fi

START=$(date +%s)
SOURCE="$FILE"
if [[ "$FILE" == *.gpg ]]; then
    PLAIN_TMP=$(mktemp /tmp/restore_XXXXXX.dump)
    chmod 600 "$PLAIN_TMP"
    log "Decrypting $(basename "$FILE")..."
    if ! gpg --batch --yes --output "$PLAIN_TMP" --decrypt "$FILE" 2>/dev/null; then
        error "cannot decrypt (private key missing from this keyring?)."
        exit 1
    fi
    SOURCE="$PLAIN_TMP"
fi

if ! pg_restore --list "$SOURCE" > /dev/null 2>&1; then
    error "not a readable pg_dump -Fc file."
    exit 1
fi

log "Restoring into '$TARGET'..."
ERR_F=$(mktemp /tmp/restore_err_XXXXXX)
pg_restore -U "$DB_USER" -h "$DB_HOST" -p "$DB_PORT" --no-password \
    --clean --if-exists --no-owner --no-acl --exit-on-error \
    -d "$TARGET" "$SOURCE" 2> "$ERR_F"
CODE=$?
if [ "$CODE" -ne 0 ]; then
    error "pg_restore failed (code $CODE):"
    head -10 "$ERR_F" >&2
    rm -f "$ERR_F"
    exit 1
fi
rm -f "$ERR_F"
log "Restore finished in $(( $(date +%s) - START )) s."

if ! TABLES=$(psql -U "$DB_USER" -h "$DB_HOST" -p "$DB_PORT" --no-password -d "$TARGET" -At -c \
    "SELECT count(*) FROM information_schema.tables WHERE table_schema = 'public';" 2>&1); then
    error "check failed: $TABLES"
    exit 1
fi
log "✅ Restore checked: ${TABLES} tables in schema public."
exit 0
