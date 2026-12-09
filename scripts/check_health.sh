#!/bin/bash
# Local probe of the app's /health page (cron: every 5 minutes).
#
# Expects flat JSON like {"db":"ok","redis":"ok"}.
# Alerts only after 2 failures in a row (10 min): a normal restart does not
# wake anybody up. Sends "recovered" when everything is "ok" again.
# It cannot see a full server outage: that needs an EXTERNAL probe.

# shellcheck source-path=SCRIPTDIR source=lib.sh
. "$(dirname "$0")/lib.sh"

URL="$(env_val HEALTH_URL http://127.0.0.1/health)"
STATE_DIR="${HOME:-/tmp}/.cache/ops-health"
FAILS_F="${STATE_DIR}/failures"
ALERT_F="${STATE_DIR}/alert_sent"
THRESHOLD=2

mkdir -p "$STATE_DIR" 2>/dev/null
log() { echo "[HEALTH $(date '+%Y-%m-%d %H:%M:%S')] $*"; }

RESPONSE=$(curl -s --max-time 10 "$URL" 2>/dev/null)
CODE=$?

if [ "$CODE" -ne 0 ] || [ -z "$RESPONSE" ]; then
    PROBLEM="/health does not answer (curl code ${CODE}): nginx or Gunicorn stopped?"
else
    # Components whose value is not "ok"
    BAD=$(printf '%s' "$RESPONSE" | grep -o '"[a-z_]*":"[a-z_]*"' | grep -v '":"ok"' | tr -d '"' | tr '\n' ' ')
    PROBLEM="${BAD:+failing component(s): ${BAD}}"
fi

if [ -z "$PROBLEM" ]; then
    if [ -f "$ALERT_F" ]; then
        log "Recovered: ${RESPONSE}"
        ALERT_DEDUP_S=0 "$SCRIPTS_DIR/alert.sh" "✅ Recovered: /health all ok" "$RESPONSE"
        rm -f "$ALERT_F"
    fi
    echo 0 > "$FAILS_F"
    exit 0
fi

FAILS=$(( $(cat "$FAILS_F" 2>/dev/null || echo 0) + 1 ))
echo "$FAILS" > "$FAILS_F"
log "Failure ${FAILS}/${THRESHOLD}: ${PROBLEM}"

if [ "$FAILS" -ge "$THRESHOLD" ] && [ ! -f "$ALERT_F" ]; then
    "$SCRIPTS_DIR/alert.sh" "[ALERT] Platform health" \
        "${PROBLEM}
Response: ${RESPONSE:-none}
Check: curl -s ${URL} ; systemctl status webapp nginx"
    touch "$ALERT_F"
fi
exit 1
