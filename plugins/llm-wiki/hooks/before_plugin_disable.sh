#!/bin/sh
# shellcheck shell=sh
# ============================================================================
# plugins/llm-wiki/hooks/before_plugin_disable.sh — Wiki skill cleanup
# ============================================================================
set -e
[ -n "${RNEX_PLUGIN_NAME:-}" ] && [ "$RNEX_PLUGIN_NAME" != "llm-wiki" ] && exit 0
_root="${RNEX_ROOT:-${NEXUS_DIR:-}}"
[ -n "$_root" ] || { printf 'Error: RNEX_ROOT not set\n' >&2; exit 1; }
RNEX_ROOT="$_root"

if ! command -v rnex_unregister_user_skill >/dev/null 2>&1; then
  for _env_cand in "$RNEX_ROOT/.rnex/bin/rnex-env.sh" "$RNEX_ROOT/.rnex/rnex-env.sh" "${RNEX_LIB_DIR:+$RNEX_LIB_DIR/sdk.sh}" "$RNEX_ROOT/lib/sdk.sh"; do
    # shellcheck source=/dev/null
    [ -n "$_env_cand" ] && [ -f "$_env_cand" ] && { . "$_env_cand"; break; }
  done
fi

if command -v rnex_unregister_user_skill >/dev/null 2>&1; then
  rnex_unregister_user_skill "ingest" "llm-wiki"
  rnex_unregister_user_skill "lint" "llm-wiki"
fi
