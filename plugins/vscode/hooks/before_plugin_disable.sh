#!/bin/sh
# shellcheck shell=sh
# ==============================================================================
# File: plugins/vscode/hooks/before_plugin_disable.sh
# Architectural Layer: Plugin Lifecycle Hook (before_plugin_disable -> on_plugin_disable)
# Single Responsibility: Clean up plugin-managed `.code-workspace` and `.gitignore` entry on disable.
# ==============================================================================
set -e
[ -n "${RNEX_PLUGIN_NAME:-}" ] && [ "$RNEX_PLUGIN_NAME" != "vscode" ] && exit 0
_root="${RNEX_ROOT:-${NEXUS_DIR:-$PWD}}"
_hook_parent=""
case "${0:-}" in
  */*)
    _hp_cand="$(CDPATH='' cd -- "$(dirname -- "$0")/.." 2>/dev/null && pwd -P || true)"
    case "$_hp_cand" in
      *"/.rnex/"*) [ "${RNEX_IGNORE_HOOKS:-0}" = "1" ] || _hook_parent="$_hp_cand" ;;
      *) _hook_parent="$_hp_cand" ;;
    esac
    ;;
esac
_v_loaded=0
for _cand in "${RNEX_PLUGINS_DIR:+$RNEX_PLUGINS_DIR/vscode}" "$_hook_parent" "${RNEX_PLUGIN_DIR:-}" "$_root/.rnex/plugins/vscode" "$_root/plugins/vscode"; do
  [ -n "$_cand" ] || continue
  case "$_cand" in
    *"/.rnex/"*) [ "${RNEX_IGNORE_HOOKS:-0}" = "1" ] && continue ;;
  esac
  if [ -f "$_cand/plugin.sh" ]; then
    # shellcheck source=plugins/vscode/plugin.sh
    . "$_cand/plugin.sh"
    _v_loaded=1
    break
  fi
done
if [ "$_v_loaded" -ne 1 ] || ! command -v on_plugin_disable >/dev/null 2>&1; then
  printf '[✗] vscode hook: on_plugin_disable unavailable\n' >&2
  exit 1
fi

on_plugin_disable "$_root"
