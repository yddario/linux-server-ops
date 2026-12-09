#!/bin/bash
# Daily PostgreSQL backup (cron: 03:00).
#
# 1. pg_dump in custom format (-Fc, already compressed)
# 2. Integrity check: the dump's table list must be readable and contain
#    BACKUP_REQUIRED_TABLES
# 3. GPG encryption with a PUBLIC key: the private key never lives on the server
# 4. Off-site copy with rclone, ONLY of an encrypted file
# 5. Delete local backups older than BACKUP_RETENTION_DAYS
# Every failure sends an alert (alert.sh).
#
# Lessons learned (kept on purpose):
# - No "set -e" here: we read each exit code ourselves and send a clear alert.
# - No PGPASSWORD=... on the command line: it shows in "ps" and /proc/<pid>/environ.
#   The password goes into a temporary .pgpass file (mode 600), deleted on exit.
# - An empty ~/.pgpass made pg_dump fail with "fe_sendauth: no password supplied";
#   we now check that the file is not empty (-s) and fail with a clear message.

# shellcheck source-path=SCRIPTDIR source=lib.sh
. "$(dirname "$0")/lib.sh"

DB_HOST="$(env_val DB_HOST 127.0.0.1)"
DB_PORT="$(env_val DB_PORT 5432)"
DB_NAME="$(env_val DB_NAME webapp_db)"
DB_USER="$(env_val DB_USER webapp)"
DB_PASSWORD="$(env_val DB_PASSWORD)"

BACKUP_DIR="$(env_val BACKUP_DIR /home/webapp/backups)"
RETENTION_DAYS="$(env_val BACKUP_RETENTION_DAYS 30)"
REQUIRED_TABLES="$(env_val BACKUP_REQUIRED_TABLES)"
GPG_RECIPIENT="$(env_val BACKUP_GPG_RECIPIENT)"
REQUIRE_ENCRYPTION="$(env_val BACKUP_REQUIRE_ENCRYPTION 0)"
RCLONE_REMOTE="$(env_val BACKUP_RCLONE_REMOTE)"

BACKUP_FILE="${BACKUP_DIR}/backup_$(date +%Y%m%d_%H%M%S).dump"
PGPASS_TMP=""

log_info()  { echo "[BACKUP $(date '+%Y-%m-%d %H:%M:%S')] INFO  $*"; }
log_error() { echo "[BACKUP $(date '+%Y-%m-%d %H:%M:%S')] ERROR $*" >&2; }
fail() {
    "$SCRIPTS_DIR/alert.sh" "$1" "$2"
    log_error "$1: $2"
}

# shellcheck disable=SC2317,SC2329  # called by "trap cleanup EXIT"
cleanup() { [ -n "$PGPASS_TMP" ] && rm -f "$PGPASS_TMP"; }
trap cleanup EXIT

mkdir -p "$BACKUP_DIR"
chmod 700 "$BACKUP_DIR"

# --- Authentication: 1) DB_PASSWORD -> temporary .pgpass  2) ~/.pgpass not empty  3) clear failure
if [ -n "$DB_PASSWORD" ]; then
    PGPASS_TMP=$(mktemp /tmp/.pgpass_backup_XXXXXX)
    chmod 600 "$PGPASS_TMP"
    echo "${DB_HOST}:${DB_PORT}:${DB_NAME}:${DB_USER}:${DB_PASSWORD}" > "$PGPASS_TMP"
    export PGPASSFILE="$PGPASS_TMP"
elif [ -s "${HOME}/.pgpass" ]; then
    export PGPASSFILE="${HOME}/.pgpass"
else
    fail "BACKUP IMPOSSIBLE $(date '+%Y-%m-%d')" \
        "No password: set DB_PASSWORD in ${OPS_ENV_FILE} or create ~/.pgpass (mode 600)."
    exit 1
fi

# --- Production guard: never an unencrypted backup
if [ "$REQUIRE_ENCRYPTION" = "1" ] && [ -z "$GPG_RECIPIENT" ]; then
    fail "BACKUP REFUSED $(date '+%Y-%m-%d')" \
        "BACKUP_REQUIRE_ENCRYPTION=1 but BACKUP_GPG_RECIPIENT is empty."
    exit 1
fi

# --- Dump
log_info "Backup of database '${DB_NAME}'"
ERR_F=$(mktemp /tmp/backup_err_XXXXXX)
pg_dump -U "$DB_USER" -h "$DB_HOST" -p "$DB_PORT" --no-password \
    --format=custom --compress=9 --no-owner --no-acl \
    --file="$BACKUP_FILE" "$DB_NAME" 2> "$ERR_F"
CODE=$?
if [ "$CODE" -ne 0 ]; then
    ERR=$(head -5 "$ERR_F")
    rm -f "$ERR_F" "$BACKUP_FILE"
    fail "BACKUP FAILED $(date '+%Y-%m-%d')" "pg_dump exit code ${CODE}: ${ERR}"
    exit 1
fi
rm -f "$ERR_F"
chmod 600 "$BACKUP_FILE"

# --- Integrity check
if ! LIST=$(pg_restore --list "$BACKUP_FILE" 2>/dev/null); then
    rm -f "$BACKUP_FILE"
    fail "BACKUP UNREADABLE $(date '+%Y-%m-%d')" "${BACKUP_FILE}: pg_restore --list failed."
    exit 1
fi
for t in $REQUIRED_TABLES; do
    if ! grep -q "TABLE DATA public ${t} " <<< "$LIST"; then
        rm -f "$BACKUP_FILE"   # never leave a suspect, unencrypted dump on disk
        fail "BACKUP SUSPECT $(date '+%Y-%m-%d')" "${BACKUP_FILE}: table ${t} missing."
        exit 1
    fi
done
log_info "Integrity OK: $(grep -c "TABLE DATA" <<< "$LIST") data tables."

# --- Encryption (public key only on the server)
if [ -n "$GPG_RECIPIENT" ]; then
    if gpg --batch --yes --trust-model always --recipient "$GPG_RECIPIENT" \
           --output "${BACKUP_FILE}.gpg" --encrypt "$BACKUP_FILE" 2>/dev/null; then
        rm -f "$BACKUP_FILE"
        BACKUP_FILE="${BACKUP_FILE}.gpg"
        chmod 600 "$BACKUP_FILE"
        log_info "Encrypted for key ${GPG_RECIPIENT}."
    else
        rm -f "${BACKUP_FILE}.gpg"
        fail "ENCRYPTION FAILED $(date '+%Y-%m-%d')" \
            "gpg failed (is key ${GPG_RECIPIENT} imported?). Plain backup kept locally, NOT sent."
        [ "$REQUIRE_ENCRYPTION" = "1" ] && { rm -f "$BACKUP_FILE"; exit 1; }
    fi
fi
SIZE=$(du -sh "$BACKUP_FILE" | cut -f1)

# --- Off-site copy: encrypted files only
if [ -z "$RCLONE_REMOTE" ]; then
    log_info "BACKUP_RCLONE_REMOTE empty: local copy only."
elif [[ "$BACKUP_FILE" != *.gpg ]]; then
    fail "OFF-SITE COPY REFUSED $(date '+%Y-%m-%d')" \
        "File not encrypted: never sent off the server. Set BACKUP_GPG_RECIPIENT."
elif ! command -v rclone > /dev/null; then
    fail "RCLONE MISSING $(date '+%Y-%m-%d')" "BACKUP_RCLONE_REMOTE is set but rclone is not installed."
elif rclone copy "$BACKUP_FILE" "${RCLONE_REMOTE}/" --log-level INFO 2>&1; then
    log_info "Off-site copy done (${RCLONE_REMOTE})."
else
    fail "OFF-SITE COPY FAILED $(date '+%Y-%m-%d')" "rclone failed. Local backup: ${BACKUP_FILE}"
fi

# --- Retention
DELETED=$(find "$BACKUP_DIR" -maxdepth 1 -type f \( -name 'backup_*.dump' -o -name 'backup_*.dump.gpg' \) \
    -mtime "+${RETENTION_DAYS}" -delete -print 2>/dev/null | wc -l)
[ "$DELETED" -gt 0 ] && log_info "Deleted ${DELETED} old backup(s)."

log_info "Done: ${BACKUP_FILE} (${SIZE})"
exit 0
