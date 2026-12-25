#!/bin/sh
# shellcheck shell=sh
# ==============================================================================
# plugins/vscode/plugin.sh — VS Code Plugin Lifecycle Facade
# ==============================================================================

_vscode_bootstrap_runtime() {
  _vbr_ws="${1:-${RNEX_ROOT:-${NEXUS_DIR:-$PWD}}}"
  _vbr_pdir=""
  _vbr_self_dir=""
  _vbr_parent_dir=""
  case "${0:-}" in
    */*)
      _vbr_self_dir="$(CDPATH='' cd -- "${0%/*}" 2>/dev/null && pwd -P || true)"
      _vbr_parent_dir="$(CDPATH='' cd -- "${0%/*}/.." 2>/dev/null && pwd -P || true)"
      ;;
  esac

  for _vbr_cand in \
    "${RNEX_PLUGINS_DIR:+$RNEX_PLUGINS_DIR/vscode}" \
    "$_vbr_self_dir" \
    "$_vbr_parent_dir" \
    "${RNEX_PLUGIN_DIR:-}" \
    "$_vbr_ws/.rnex/plugins/vscode" \
    "$_vbr_ws/plugins/vscode"; do
    [ -n "$_vbr_cand" ] || continue
    case "$_vbr_cand" in *"/.rnex/"*) [ "${RNEX_IGNORE_HOOKS:-0}" = "1" ] && continue ;; esac
    if [ -f "$_vbr_cand/lib/helpers.sh" ] && [ -f "$_vbr_cand/lib/utils.sh" ]; then
      _vbr_pdir="$_vbr_cand"
      break
    fi
  done
  [ -n "$_vbr_pdir" ] || { printf '[✗] vscode plugin: unable to locate plugin lib directory.\n' >&2; return 1; }

  if ! command -v rnex_sdk_list_repos_metadata >/dev/null 2>&1; then
    for _vbr_sdk in \
      "${RNEX_LIB_DIR:+$RNEX_LIB_DIR/sdk.sh}" \
      "$_vbr_pdir/../../lib/sdk.sh" \
      "$_vbr_pdir/../../../lib/sdk.sh" \
      "$_vbr_pdir/../../../../lib/sdk.sh" \
      "$_vbr_ws/lib/sdk.sh" \
      "$_vbr_ws/.rnex/bin/rnex-env.sh" \
      "$_vbr_ws/.rnex/rnex-env.sh"; do
      case "$_vbr_sdk" in *"/.rnex/"*) [ "${RNEX_IGNORE_HOOKS:-0}" = "1" ] && continue ;; esac
      if [ -n "$_vbr_sdk" ] && [ -f "$_vbr_sdk" ]; then
        # shellcheck source=/dev/null
        . "$_vbr_sdk"
        command -v rnex_sdk_list_repos_metadata >/dev/null 2>&1 && break
      fi
    done
  fi
  command -v rnex_sdk_list_repos_metadata >/dev/null 2>&1 || {
    printf '[✗] vscode plugin: unable to load lib/sdk.sh contracts.\n' >&2; return 1
  }

  # shellcheck source=plugins/vscode/lib/utils.sh
  . "$_vbr_pdir/lib/utils.sh"
  # shellcheck source=plugins/vscode/lib/helpers.sh
  . "$_vbr_pdir/lib/helpers.sh"
}

_vscode_run_hook() {
  _vrh_fn="$1"
  _vrh_ws="${2:-${RNEX_ROOT:-${NEXUS_DIR:-$PWD}}}"
  _vscode_bootstrap_runtime "$_vrh_ws" || return 1
  "$_vrh_fn" "$_vrh_ws"
}

on_init()            { _vscode_run_hook vscode_reconcile_workspace "${1:-}"; }
on_sync()            { _vscode_run_hook vscode_reconcile_workspace "${1:-}"; }
on_clone()           { _vscode_run_hook vscode_reconcile_workspace "${1:-}"; }
on_repo_add()        { _vscode_run_hook vscode_reconcile_workspace "${1:-}"; }
on_repo_remove()     { _vscode_run_hook vscode_reconcile_workspace "${1:-}"; }
on_plugin_disable()  { _vscode_run_hook vscode_cleanup_workspace "${1:-}"; }
on_validate_config() { _vscode_run_hook vscode_load_config "${1:-}"; }
