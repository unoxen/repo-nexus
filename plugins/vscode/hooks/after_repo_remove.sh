#!/bin/sh
# shellcheck shell=sh
# ==============================================================================
# File: plugins/vscode/hooks/after_repo_remove.sh
# Architectural Layer: Plugin Lifecycle Hook (after_repo_remove -> on_repo_remove)
# Single Responsibility: Reconcile VS Code `.code-workspace` after removing a repo.
# ==============================================================================
set -e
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
if [ "$_v_loaded" -ne 1 ] || ! command -v on_repo_remove >/dev/null 2>&1; then
  printf '[✗] vscode hook: on_repo_remove unavailable\n' >&2
  exit 1
fi

on_repo_remove "$_root"
