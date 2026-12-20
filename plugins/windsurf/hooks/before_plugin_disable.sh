#!/bin/sh
# shellcheck shell=sh
# ============================================================================
# File: plugins/windsurf/hooks/before_plugin_disable.sh
# Architectural Layer: Plugin Lifecycle Hook (before_plugin_disable)
# Single Responsibility: Clean up managed Windsurf IDE artifacts on disable.
# ============================================================================
set -e
[ -n "${RNEX_PLUGIN_NAME:-}" ] && [ "$RNEX_PLUGIN_NAME" != "windsurf" ] && exit 0
_root="${RNEX_ROOT:-${NEXUS_DIR:-$PWD}}"
if ! command -v rnex_sdk_disable_provider >/dev/null 2>&1; then
  for _env_cand in "${RNEX_LIB_DIR:+$RNEX_LIB_DIR/sdk.sh}" "$_root/lib/sdk.sh" "$_root/.rnex/bin/rnex-env.sh" "$_root/.rnex/rnex-env.sh"; do
    case "$_env_cand" in
      *"/.rnex/"*) [ "${RNEX_IGNORE_HOOKS:-0}" = "1" ] && continue ;;
    esac
    # shellcheck source=/dev/null
    [ -n "$_env_cand" ] && [ -f "$_env_cand" ] && { . "$_env_cand"; break; }
  done
fi
command -v rnex_sdk_disable_provider >/dev/null 2>&1 || { printf '[✗] windsurf hook: rnex_sdk_disable_provider unavailable\n' >&2; exit 1; }

rnex_sdk_disable_provider "$_root" "windsurf"
