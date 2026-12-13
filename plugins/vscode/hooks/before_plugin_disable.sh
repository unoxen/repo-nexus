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
_hook_parent="$(CDPATH='' cd -- "$(dirname -- "$0")/.." 2>/dev/null && pwd -P || true)"
for _cand in "${RNEX_PLUGIN_DIR:-}" "$_hook_parent" "$_root/.rnex/plugins/vscode" "${RNEX_PLUGINS_DIR:+$RNEX_PLUGINS_DIR/vscode}" "$_root/plugins/vscode"; do
  if [ -n "$_cand" ] && [ -f "$_cand/plugin.sh" ]; then
    # shellcheck source=plugins/vscode/plugin.sh
    . "$_cand/plugin.sh"
    break
  fi
done

on_plugin_disable "$_root"
