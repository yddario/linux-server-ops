#!/bin/bash
# Switch a small lab VM between a light mode and the full stack, to save RAM.
# Usage: sudo ./ops-mode.sh code|full|stop|status
#   code   : database and Redis only (to write code and run tests)
#   full   : everything (to test the app)
#   stop   : stop the app, keep database and Redis
#   status : state of each service
set -euo pipefail
BASE=(postgresql pgbouncer redis-server)
APP=(webapp webapp-engine@0)
case "${1:-}" in
  code)   systemctl start "${BASE[@]}"; systemctl stop "${APP[@]}"; echo "CODE mode: database + Redis only." ;;
  full)   systemctl start "${BASE[@]}" "${APP[@]}"; echo "FULL mode: whole stack." ;;
  stop)   systemctl stop "${APP[@]}"; echo "App stopped (database + Redis kept)." ;;
  status) for u in "${BASE[@]}" "${APP[@]}" nginx; do printf '%-22s %s\n' "$u" "$(systemctl is-active "$u" || true)"; done ;;
  *)      echo "Usage: sudo $0 code|full|stop|status"; exit 1 ;;
esac
