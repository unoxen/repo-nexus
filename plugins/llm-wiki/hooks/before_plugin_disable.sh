#!/bin/sh
# shellcheck shell=sh
# ============================================================================
# plugins/llm-wiki/hooks/before_plugin_disable.sh — Wiki skill cleanup
# ============================================================================
set -e
[ -n "${RNEX_PLUGIN_NAME:-}" ] && [ "$RNEX_PLUGIN_NAME" != "llm-wiki" ] && exit 0
_root="${RNEX_ROOT:-${NEXUS_DIR:-}}"
[ -n "$_root" ] || { printf 'Error: RNEX_ROOT not set\n' >&2; exit 1; }

if ! command -v rnex_sdk_clean_plugin_skills >/dev/null 2>&1; then
  for _env_cand in "${RNEX_LIB_DIR:+$RNEX_LIB_DIR/sdk.sh}" "$_root/lib/sdk.sh" "$_root/.rnex/bin/rnex-env.sh" "$_root/.rnex/rnex-env.sh"; do
    case "$_env_cand" in *"/.rnex/"*) [ "${RNEX_IGNORE_HOOKS:-0}" = "1" ] && continue ;; esac
    # shellcheck source=/dev/null
    [ -n "$_env_cand" ] && [ -f "$_env_cand" ] && { . "$_env_cand"; break; }
  done
fi

command -v rnex_sdk_clean_plugin_skills >/dev/null 2>&1 || exit 0
rnex_sdk_clean_plugin_skills "$_root" "llm-wiki"
