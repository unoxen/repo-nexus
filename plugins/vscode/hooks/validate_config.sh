#!/bin/sh
# shellcheck shell=sh
# ==============================================================================
# File: plugins/vscode/hooks/validate_config.sh
# Architectural Layer: Plugin Configuration Validator Hook (Fail-Fast Contract)
# Single Responsibility: Validate `plugins.vscode.codeWorkspace` schema prior to sync completion.
# ==============================================================================
set -e
_root="${RNEX_ROOT:-${NEXUS_DIR:-$PWD}}"
_hook_parent="$(CDPATH='' cd -- "$(dirname -- "$0")/.." 2>/dev/null && pwd -P || true)"
for _cand in "${RNEX_PLUGIN_DIR:-}" "$_hook_parent" "$_root/.rnex/plugins/vscode" "${RNEX_PLUGINS_DIR:+$RNEX_PLUGINS_DIR/vscode}" "$_root/plugins/vscode"; do
  if [ -n "$_cand" ] && [ -f "$_cand/plugin.sh" ]; then
    # shellcheck source=plugins/vscode/plugin.sh
    . "$_cand/plugin.sh"
    break
  fi
done

on_validate_config "$_root"
