#!/bin/sh
# shellcheck shell=sh
# ============================================================================
# File: plugins/cursor/hooks/before_plugin_disable.sh
# Architectural Layer: Plugin Lifecycle Hook (before_plugin_disable)
# Single Responsibility: Clean up managed Cursor IDE artifacts on disable.
# ============================================================================
set -e
[ -n "${RNEX_PLUGIN_NAME:-}" ] && [ "$RNEX_PLUGIN_NAME" != "cursor" ] && exit 0
_root="${RNEX_ROOT:-${NEXUS_DIR:-$PWD}}"
if ! command -v rnex_sdk_disable_provider >/dev/null 2>&1; then
  for _env_cand in "$_root/.rnex/bin/rnex-env.sh" "$_root/.rnex/rnex-env.sh" "${RNEX_LIB_DIR:+$RNEX_LIB_DIR/sdk.sh}" "$_root/lib/sdk.sh"; do
    # shellcheck source=/dev/null
    [ -n "$_env_cand" ] && [ -f "$_env_cand" ] && { . "$_env_cand"; break; }
  done
fi

_mdc="$_root/.cursor/rules/rnex-context.mdc"
_root_canon="$(cd -P -- "$_root" 2>/dev/null && pwd -P || true)"
_cursor_ok=0
if [ -n "$_root_canon" ] && [ -d "$_root/.cursor" ] && [ ! -L "$_root/.cursor" ] && \
   [ -d "$_root/.cursor/rules" ] && [ ! -L "$_root/.cursor/rules" ]; then
  _rules_canon="$(cd -P -- "$_root/.cursor/rules" 2>/dev/null && pwd -P || true)"
  if [ "$_rules_canon" = "$_root_canon/.cursor/rules" ]; then
    _cursor_ok=1
  fi
fi
if [ "$_cursor_ok" -eq 1 ] && [ -f "$_mdc" ] && [ ! -L "$_mdc" ]; then
  clean_rnex_instructions "$_mdc"
  # Remove file if only the generated YAML frontmatter remains
  if [ -f "$_mdc" ]; then
    _mdc_body="$(awk 'BEGIN{fm=0} NR==1 && /^---$/{fm=1; next} fm && /^---$/{fm=0; next} !fm && /[^[:space:]]/{print} END{if (fm) print "unclosed"}' "$_mdc")"
    [ -n "$_mdc_body" ] || rm -f "$_mdc"
  fi
fi
rnex_sdk_disable_provider "$_root" "cursor"
