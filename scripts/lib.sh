#!/bin/bash
# Shared helpers, loaded with: . "$(dirname "$0")/lib.sh"
# Settings come from the environment first, then from OPS_ENV_FILE.

OPS_ENV_FILE="${OPS_ENV_FILE:-/etc/webapp/ops.env}"
# shellcheck disable=SC2034  # used by the scripts that load this file
SCRIPTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# env_val NAME [DEFAULT]: value of NAME, never printed to the logs.
env_val() {
    local key="$1" default="${2:-}" val="${!1:-}"
    if [ -z "$val" ] && [ -r "$OPS_ENV_FILE" ]; then
        val=$(grep -E "^[[:space:]]*${key}=" "$OPS_ENV_FILE" | tail -n 1 | cut -d= -f2- \
              | tr -d '\r' | sed -E "s/^[\"']//; s/[\"']$//")
    fi
    printf '%s' "${val:-$default}"
}
