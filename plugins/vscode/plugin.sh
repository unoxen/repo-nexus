#!/bin/sh
# shellcheck shell=sh
# ==============================================================================
# File: plugins/vscode/plugin.sh
# Architectural Layer: Plugin Lifecycle Facade / Entrypoint Contract
# Design Pattern: Facade (GoF)
# Single Responsibility:
#   Bootstrap `lib/sdk.sh`, `plugins/vscode/lib/utils.sh`, and
#   `plugins/vscode/lib/helpers.sh` cleanly across CLI and standalone subshell
#   invocations, and expose canonical lifecycle hook entrypoints:
#     - `on_init`
#     - `on_sync`
#     - `on_clone`
#     - `on_repo_add`
#     - `on_repo_remove`
#     - `on_plugin_disable`
#     - `on_validate_config`
#
# Standards: Pure POSIX Shell (/bin/sh), zero external runtime dependencies.
# ==============================================================================

# ------------------------------------------------------------------------------
# _vscode_bootstrap_runtime
# Resolves workspace root, plugin directory, SDK contracts, pure utilities, and
# domain helpers idempotently for both CLI-dispatched and standalone runs.
# @param $1 ws_root (string, optional) - Explicit workspace root override.
# @returns 0 on success; 1 if SDK or plugin libraries cannot be located.
# @sideEffects Sources lib/sdk.sh, plugins/vscode/lib/utils.sh, and helpers.sh.
# ------------------------------------------------------------------------------
_vscode_bootstrap_runtime() {
  _vbr_ws="${1:-${RNEX_ROOT:-${NEXUS_DIR:-$PWD}}}"
  _vbr_pdir=""

  # Locate plugin directory: prefer trusted built-in RNEX_PLUGINS_DIR, then script-relative,
  # then scoped workspace copy (unless RNEX_IGNORE_HOOKS=1).
  _vbr_self_dir=""
  _vbr_parent_dir=""
  case "${0:-}" in
    */*)
      _vbr_self_dir="$(CDPATH='' cd -- "$(dirname -- "$0")" 2>/dev/null && pwd -P || true)"
      _vbr_parent_dir="$(CDPATH='' cd -- "$(dirname -- "$0")/.." 2>/dev/null && pwd -P || true)"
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
    case "$_vbr_cand" in
      *"/.rnex/"*) [ "${RNEX_IGNORE_HOOKS:-0}" = "1" ] && continue ;;
    esac
    if [ -f "$_vbr_cand/lib/helpers.sh" ] && [ -f "$_vbr_cand/lib/utils.sh" ]; then
      _vbr_pdir="$_vbr_cand"
      break
    fi
  done

  if [ -z "$_vbr_pdir" ]; then
    printf '[✗] vscode plugin: unable to locate plugin lib directory.\n' >&2
    return 1
  fi

  # Bootstrap lib/sdk.sh contract when not already loaded in the active shell
  if ! command -v rnex_sdk_list_repos_metadata >/dev/null 2>&1; then
    for _vbr_sdk in \
      "${RNEX_LIB_DIR:+$RNEX_LIB_DIR/sdk.sh}" \
      "$_vbr_pdir/../../lib/sdk.sh" \
      "$_vbr_pdir/../../../lib/sdk.sh" \
      "$_vbr_pdir/../../../../lib/sdk.sh" \
      "$_vbr_ws/lib/sdk.sh" \
      "$_vbr_ws/.rnex/bin/rnex-env.sh" \
      "$_vbr_ws/.rnex/rnex-env.sh"; do
      case "$_vbr_sdk" in
        *"/.rnex/"*) [ "${RNEX_IGNORE_HOOKS:-0}" = "1" ] && continue ;;
      esac
      if [ -n "$_vbr_sdk" ] && [ -f "$_vbr_sdk" ]; then
        # shellcheck source=/dev/null
        . "$_vbr_sdk"
        if command -v rnex_sdk_list_repos_metadata >/dev/null 2>&1; then
          break
        fi
      fi
    done
  fi

  if ! command -v rnex_sdk_list_repos_metadata >/dev/null 2>&1; then
    printf '[✗] vscode plugin: unable to load lib/sdk.sh contracts.\n' >&2
    return 1
  fi

  # Load pure utilities (zero domain dependencies) followed by domain helpers
  # shellcheck source=plugins/vscode/lib/utils.sh
  . "$_vbr_pdir/lib/utils.sh"
  # shellcheck source=plugins/vscode/lib/helpers.sh
  . "$_vbr_pdir/lib/helpers.sh"
  return 0
}

# ==============================================================================
# Lifecycle Entrypoints (on_init, on_sync, on_clone, on_repo_add,
# on_repo_remove, on_plugin_disable, on_validate_config)
# ==============================================================================

# Reconcile VS Code workspace after `rnex init`.
on_init() {
  _v_ws="${1:-${RNEX_ROOT:-${NEXUS_DIR:-$PWD}}}"
  _vscode_bootstrap_runtime "$_v_ws" || return 1
  vscode_reconcile_workspace "$_v_ws"
}

# Reconcile VS Code workspace after `rnex sync`.
on_sync() {
  _v_ws="${1:-${RNEX_ROOT:-${NEXUS_DIR:-$PWD}}}"
  _vscode_bootstrap_runtime "$_v_ws" || return 1
  vscode_reconcile_workspace "$_v_ws"
}

# Reconcile VS Code workspace after `rnex clone` / `rnex repo clone`.
on_clone() {
  _v_ws="${1:-${RNEX_ROOT:-${NEXUS_DIR:-$PWD}}}"
  _vscode_bootstrap_runtime "$_v_ws" || return 1
  vscode_reconcile_workspace "$_v_ws"
}

# Reconcile VS Code workspace after `rnex repo add`.
on_repo_add() {
  _v_ws="${1:-${RNEX_ROOT:-${NEXUS_DIR:-$PWD}}}"
  _vscode_bootstrap_runtime "$_v_ws" || return 1
  vscode_reconcile_workspace "$_v_ws"
}

# Reconcile VS Code workspace after `rnex repo remove`.
on_repo_remove() {
  _v_ws="${1:-${RNEX_ROOT:-${NEXUS_DIR:-$PWD}}}"
  _vscode_bootstrap_runtime "$_v_ws" || return 1
  vscode_reconcile_workspace "$_v_ws"
}

# Clean up plugin-managed `.code-workspace` file and `.gitignore` entry on disable.
on_plugin_disable() {
  _v_ws="${1:-${RNEX_ROOT:-${NEXUS_DIR:-$PWD}}}"
  _vscode_bootstrap_runtime "$_v_ws" || return 1
  vscode_cleanup_workspace "$_v_ws"
}

# Validate `plugins.vscode.codeWorkspace` configuration (Fail-Fast contract).
on_validate_config() {
  _v_ws="${1:-${RNEX_ROOT:-${NEXUS_DIR:-$PWD}}}"
  _vscode_bootstrap_runtime "$_v_ws" || return 1
  vscode_load_config "$_v_ws"
}
