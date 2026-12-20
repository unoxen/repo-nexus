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
  for _env_cand in "${RNEX_LIB_DIR:+$RNEX_LIB_DIR/sdk.sh}" "$_root/lib/sdk.sh" "$_root/.rnex/bin/rnex-env.sh" "$_root/.rnex/rnex-env.sh"; do
    case "$_env_cand" in
      *"/.rnex/"*) [ "${RNEX_IGNORE_HOOKS:-0}" = "1" ] && continue ;;
    esac
    # shellcheck source=/dev/null
    [ -n "$_env_cand" ] && [ -f "$_env_cand" ] && { . "$_env_cand"; break; }
  done
fi
command -v rnex_sdk_disable_provider >/dev/null 2>&1 || { printf '[✗] cursor hook: rnex_sdk_disable_provider unavailable\n' >&2; exit 1; }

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
  mkdir -p "$_root/.rnex/tmp"
  _cursor_lock="$_root/.rnex/tmp/cursor.lock"
  (
    _RNEX_LOCK_OWNER=""
    _cursor_dis_cleanup() {
      command -v rnex_lock_release >/dev/null 2>&1 && rnex_lock_release "$_cursor_lock"
    }
    trap '_cursor_dis_cleanup' EXIT
    trap '_cursor_dis_cleanup; exit 130' INT
    trap '_cursor_dis_cleanup; exit 143' TERM
    trap '_cursor_dis_cleanup; exit 129' HUP
    if command -v rnex_lock_acquire >/dev/null 2>&1; then
      rnex_lock_acquire "$_cursor_lock" 30 || exit 1
    fi
    clean_rnex_instructions "$_mdc"
    # Remove file only if empty or solely matching rnex-generated default YAML frontmatter
    if [ -f "$_mdc" ]; then
      _mdc_rest="$(sed -e '/^[[:space:]]*$/d' "$_mdc" 2>/dev/null || true)"
      _mdc_def="$(printf '%s\n%s\n%s\n%s\n%s' '---' 'description: Repo Nexus Virtual Meta-Repo routing protocol' 'globs: *' 'alwaysApply: true' '---')"
      if [ -z "$_mdc_rest" ] || [ "$_mdc_rest" = "$_mdc_def" ]; then
        rm -f "$_mdc"
      fi
    fi
  ) || exit 1
fi
rnex_sdk_disable_provider "$_root" "cursor"
