#!/bin/sh
# shellcheck shell=sh
# =============================================================================
# plugins/llm-wiki/lib/cli_common.sh — Shared CLI bootstrap & locking helper
# =============================================================================

if [ "${RNEX_LLM_WIKI_CLI_COMMON_SH_SOURCED:-0}" = "1" ]; then
  # shellcheck disable=SC2317
  return 0 2>/dev/null || exit 0
fi
RNEX_LLM_WIKI_CLI_COMMON_SH_SOURCED=1

_wiki_resolve_plugin_root() {
  _wpr_cmd="$1"
  _wpr_dir=""
  case "$_wpr_cmd" in
    */*) _wpr_dir="$(CDPATH='' cd -- "${_wpr_cmd%/*}/.." 2>/dev/null && pwd -P || true)" ;;
  esac
  if [ -z "$_wpr_dir" ] || [ ! -d "$_wpr_dir/lib" ]; then
    _wpr_ws="${RNEX_WORKSPACE_ROOT:-${RNEX_ROOT:-$PWD}}"
    for _wpr_cand in "${RNEX_PLUGINS_DIR:+$RNEX_PLUGINS_DIR/llm-wiki}" "$_wpr_ws/plugins/llm-wiki" "$_wpr_ws/.rnex/plugins/llm-wiki"; do
      [ -n "$_wpr_cand" ] && [ -d "$_wpr_cand/lib" ] && { _wpr_dir="$_wpr_cand"; break; }
    done
  fi
  case "$_wpr_dir" in
    */.rnex/plugins/llm-wiki)
      if [ -n "${RNEX_PLUGINS_DIR:-}" ] && [ -d "${RNEX_PLUGINS_DIR}/llm-wiki/lib" ]; then
        _wpr_dir="${RNEX_PLUGINS_DIR}/llm-wiki"
      fi
      ;;
  esac
  printf '%s' "$_wpr_dir"
}

_wiki_cli_bootstrap() {
  _wcb_cmd="$1"
  _wcb_with_lint="${2:-0}"
  PLUGIN_ROOT="$(_wiki_resolve_plugin_root "$_wcb_cmd")"
  [ -n "$PLUGIN_ROOT" ] && [ -d "$PLUGIN_ROOT/lib" ] || {
    printf 'Error [llm-wiki]: unable to locate plugin lib directory.\n' >&2
    return 1
  }

  _wcb_ws="${RNEX_WORKSPACE_ROOT:-${RNEX_ROOT:-$PWD}}"
  if ! command -v rnex_sdk_plugin_get_config_scalar >/dev/null 2>&1; then
    for _wcb_sdk in "${RNEX_LIB_DIR:+$RNEX_LIB_DIR/sdk.sh}" "$_wcb_ws/lib/sdk.sh" "$_wcb_ws/.rnex/bin/rnex-env.sh" "$_wcb_ws/.rnex/rnex-env.sh"; do
      case "$_wcb_sdk" in *"/.rnex/"*) [ "${RNEX_IGNORE_HOOKS:-0}" = "1" ] && continue ;; esac
      # shellcheck source=/dev/null
      [ -n "$_wcb_sdk" ] && [ -f "$_wcb_sdk" ] && { . "$_wcb_sdk"; command -v rnex_sdk_plugin_get_config_scalar >/dev/null 2>&1 && break; }
    done
  fi

  # shellcheck source=plugins/llm-wiki/lib/utils.sh
  . "${PLUGIN_ROOT}/lib/utils.sh"
  # shellcheck source=plugins/llm-wiki/lib/config.sh
  . "${PLUGIN_ROOT}/lib/config.sh"
  # shellcheck source=plugins/llm-wiki/lib/source_helpers.sh
  . "${PLUGIN_ROOT}/lib/source_helpers.sh"
  # shellcheck source=plugins/llm-wiki/lib/btree_helpers.sh
  . "${PLUGIN_ROOT}/lib/btree_helpers.sh"
  if [ "$_wcb_with_lint" -eq 1 ]; then
    # shellcheck source=plugins/llm-wiki/lib/lint_helpers.sh
    . "${PLUGIN_ROOT}/lib/lint_helpers.sh"
  fi
}

_wiki_run_locked() {
  _wrl_fn="$1"
  shift
  mkdir -p "${RNEX_WORKSPACE_ROOT}/.rnex/tmp" || return 1
  _wrl_lock="${RNEX_WORKSPACE_ROOT}/.rnex/tmp/llm-wiki.lock"
  if command -v rnex_sdk_with_lock >/dev/null 2>&1; then
    rnex_sdk_with_lock "$_wrl_lock" 30 -- "$_wrl_fn" "$@"
  elif command -v rnex_with_lock >/dev/null 2>&1; then
    rnex_with_lock "$_wrl_lock" 30 -- "$_wrl_fn" "$@"
  else
    "$_wrl_fn" "$@"
  fi
}
