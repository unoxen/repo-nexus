#!/bin/sh
# shellcheck shell=sh
# ==============================================================================
# File: plugins/vscode/hooks/after_repo_remove.sh
# Architectural Layer: Plugin Lifecycle Hook (after_repo_remove -> on_repo_remove)
# Single Responsibility: Reconcile VS Code `.code-workspace` after removing a repo.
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

on_repo_remove "$_root"
