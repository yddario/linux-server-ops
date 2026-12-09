#!/bin/bash
# Send a human alert to Telegram. Usage: alert.sh "Title" "Message"
#
# - Silent if TELEGRAM_BOT_TOKEN or TELEGRAM_CHAT_ID is empty.
# - The token goes to curl through --config on stdin: it never shows in "ps" or logs.
# - Never blocks the caller: 10 s timeout, exit code 0 even on failure.
# - E-mail addresses and phone numbers are masked (Telegram is a third party).
# - Same title at most once every ALERT_DEDUP_S seconds (no alert storm).

# shellcheck source-path=SCRIPTDIR source=lib.sh
. "$(dirname "$0")/lib.sh"

TITLE="${1:-webapp}"
MESSAGE="${2:-}"

TOKEN="$(env_val TELEGRAM_BOT_TOKEN)"
CHAT="$(env_val TELEGRAM_CHAT_ID)"
[ -z "$TOKEN" ] || [ -z "$CHAT" ] && exit 0

DEDUP_S="$(env_val ALERT_DEDUP_S 21600)"
STATE_DIR="${HOME:-/tmp}/.cache/ops-alerts"
mkdir -p "$STATE_DIR" 2>/dev/null
STATE="${STATE_DIR}/$(printf '%s' "$TITLE" | md5sum | cut -c1-16)"
if [ "$DEDUP_S" -gt 0 ] && [ -f "$STATE" ] \
   && [ $(( $(date +%s) - $(stat -c %Y "$STATE") )) -lt "$DEDUP_S" ]; then
    exit 0
fi
touch "$STATE" 2>/dev/null

TEXT="🚨 [$(hostname)] ${TITLE}
${MESSAGE}"
TEXT=$(printf '%s' "$TEXT" \
    | sed -E 's/[[:alnum:]._%+-]+@[[:alnum:].-]+\.[[:alpha:]]{2,}/[e-mail hidden]/g' \
    | sed -E 's/\+?[0-9]{3} ?[0-9]{8}/[phone hidden]/g; s/(^|[^0-9])[0-9]{8}([^0-9]|$)/\1[phone hidden]\2/g' \
    | cut -c1-3800)

CODE=$(printf 'url = "https://api.telegram.org/bot%s/sendMessage"\n' "$TOKEN" \
    | curl -s -o /dev/null -w '%{http_code}' --max-time 10 --config - \
        --data-urlencode "chat_id=${CHAT}" \
        --data-urlencode "text=${TEXT}" \
        --data-urlencode "disable_web_page_preview=true" 2>/dev/null)

if [ "$CODE" != "200" ]; then
    echo "[ALERT] Telegram send failed (HTTP ${CODE:-no answer})." >&2
fi
exit 0
