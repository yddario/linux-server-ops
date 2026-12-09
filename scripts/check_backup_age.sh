#!/bin/bash
# Alert if the newest backup is too old (cron: every hour).
#
# backup_db.sh alerts when it FAILS. But a backup that never RUNS (server off
# at 03:00, cron stopped) shows nowhere. This script catches that case.
# Alerts once, then sends "recovered". BACKUP_MAX_AGE_HOURS=0 disables it.
# Exit code: 0 if up to date, 1 if not.

# shellcheck source-path=SCRIPTDIR source=lib.sh
. "$(dirname "$0")/lib.sh"

DIR="$(env_val BACKUP_DIR /home/webapp/backups)"
MAX_H="$(env_val BACKUP_MAX_AGE_HOURS 26)"
STATE_DIR="${HOME:-/tmp}/.cache/ops-health"
ALERT_F="${STATE_DIR}/backup_alert_sent"

log() { echo "[BACKUP-AGE $(date '+%Y-%m-%d %H:%M:%S')] $*"; }

if ! [[ "$MAX_H" =~ ^[0-9]+$ ]]; then
    log "Invalid BACKUP_MAX_AGE_HOURS (\"${MAX_H}\"): using 26."
    MAX_H=26
fi
if [ "$MAX_H" -eq 0 ]; then
    log "Check disabled (BACKUP_MAX_AGE_HOURS=0)."
    exit 0
fi
mkdir -p "$STATE_DIR" 2>/dev/null

NEWEST=$(find "$DIR" -maxdepth 1 -type f \( -name 'backup_*.dump' -o -name 'backup_*.dump.gpg' \) \
             -printf '%T@ %p\n' 2>/dev/null | sort -n | tail -n 1)

AGE_H=""
if [ -z "$NEWEST" ]; then
    PROBLEM="no backup in ${DIR}"
else
    AGE_H=$(( ( $(date +%s) - ${NEWEST%%.*} ) / 3600 ))
    PROBLEM=""
    if [ "$AGE_H" -ge "$MAX_H" ]; then
        PROBLEM="newest backup is ${AGE_H} h old (limit ${MAX_H} h): ${NEWEST#* }"
    fi
fi

if [ -z "$PROBLEM" ]; then
    if [ -f "$ALERT_F" ]; then
        log "Recovered: ${NEWEST#* }"
        ALERT_DEDUP_S=0 "$SCRIPTS_DIR/alert.sh" "✅ Recovered: backup up to date" "${NEWEST#* } (${AGE_H} h)"
        rm -f "$ALERT_F"
    fi
    exit 0
fi

log "$PROBLEM"
if [ ! -f "$ALERT_F" ]; then
    "$SCRIPTS_DIR/alert.sh" "[ALERT] Backup missing" \
        "${PROBLEM}
See /home/webapp/logs/backup.log and \"crontab -l\".
Run by hand: ${SCRIPTS_DIR}/backup_db.sh"
    touch "$ALERT_F"
fi
exit 1
