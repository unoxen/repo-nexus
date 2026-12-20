#!/bin/sh
# shellcheck shell=sh
# ============================================================================
# File: plugins/gemini/hooks/after_sync.sh
# Architectural Layer: Plugin Lifecycle Hook (after_sync)
# Single Responsibility: Reconcile Google Gemini / Antigravity instruction file,
# ignore file, skills, and hooks.
# ============================================================================
set -e
_root="${RNEX_ROOT:-${NEXUS_DIR:-$PWD}}"
if ! command -v rnex_sdk_sync_provider >/dev/null 2>&1; then
  for _env_cand in "${RNEX_LIB_DIR:+$RNEX_LIB_DIR/sdk.sh}" "$_root/lib/sdk.sh" "$_root/.rnex/bin/rnex-env.sh" "$_root/.rnex/rnex-env.sh"; do
    case "$_env_cand" in
      *"/.rnex/"*) [ "${RNEX_IGNORE_HOOKS:-0}" = "1" ] && continue ;;
    esac
    # shellcheck source=/dev/null
    [ -n "$_env_cand" ] && [ -f "$_env_cand" ] && { . "$_env_cand"; break; }
  done
fi
command -v rnex_sdk_sync_provider >/dev/null 2>&1 || { printf '[✗] gemini hook: rnex_sdk_sync_provider unavailable\n' >&2; exit 1; }

rnex_sdk_sync_provider "$_root" "gemini"
