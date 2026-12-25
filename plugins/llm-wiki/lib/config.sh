#!/bin/sh
# shellcheck shell=sh
# =============================================================================
# plugins/llm-wiki/lib/config.sh — Wiki Configuration Contract (Fail-Fast)
# =============================================================================

if [ "${RNEX_LLM_WIKI_CONFIG_SH_SOURCED:-0}" = "1" ]; then
  # shellcheck disable=SC2317
  return 0 2>/dev/null || exit 0
fi
RNEX_LLM_WIKI_CONFIG_SH_SOURCED=1

if ! command -v compute_upward_rel_prefix >/dev/null 2>&1; then
  _cfg_script_dir="$(CDPATH='' cd -- "${0%/*}" 2>/dev/null && pwd -P || printf '%s' "${0%/*}")"
  # shellcheck source=plugins/llm-wiki/lib/utils.sh
  [ -f "$_cfg_script_dir/utils.sh" ] && . "$_cfg_script_dir/utils.sh"
fi

if ! command -v rnex_sdk_plugin_get_config_scalar >/dev/null 2>&1; then
  for _wcfg_sdk in \
    "${RNEX_LIB_DIR:+$RNEX_LIB_DIR/sdk.sh}" \
    "${RNEX_WORKSPACE_ROOT:+$RNEX_WORKSPACE_ROOT/lib/sdk.sh}" \
    "${RNEX_ROOT:+$RNEX_ROOT/lib/sdk.sh}" \
    "${RNEX_WORKSPACE_ROOT:+$RNEX_WORKSPACE_ROOT/.rnex/bin/rnex-env.sh}" \
    "${RNEX_ROOT:+$RNEX_ROOT/.rnex/bin/rnex-env.sh}"; do
    case "$_wcfg_sdk" in *"/.rnex/"*) [ "${RNEX_IGNORE_HOOKS:-0}" = "1" ] && continue ;; esac
    if [ -n "$_wcfg_sdk" ] && [ -f "$_wcfg_sdk" ]; then
      # shellcheck source=/dev/null
      . "$_wcfg_sdk" 2>/dev/null || true
      command -v rnex_sdk_plugin_get_config_scalar >/dev/null 2>&1 && break
    fi
  done
fi

# Resolve <env_override> > plugins.llm-wiki.<yaml_key> > <default>.
_wiki_cfg_opt() {
  _wco_env="$1"; _wco_key="$2"; _wco_def="$3"
  if [ -n "$_wco_env" ]; then
    printf '%s' "$_wco_env"
    return 0
  fi
  _wco_val=""
  if command -v rnex_sdk_plugin_get_config_scalar >/dev/null 2>&1; then
    _wco_val="$(rnex_sdk_plugin_get_config_scalar "$RNEX_WORKSPACE_ROOT" "llm-wiki" "$_wco_key" 2>/dev/null || true)"
  elif command -v yaml_plugin_get >/dev/null 2>&1; then
    _wco_val="$(yaml_plugin_get "llm-wiki" "$_wco_key" 2>/dev/null || true)"
  fi
  printf '%s' "${_wco_val:-$_wco_def}"
}

_wiki_check_safe_leaf_name() {
  case "${2:-}" in
    ''|.|..|*..*|*/*|*\\*)
      printf 'Error [security]: Unsafe %s "%s" rejected (OWASP A03).\n' "$1" "${2:-}" >&2
      return 1
      ;;
  esac
}

load_wiki_config_contract() {
  _ws_root="${1:-${RNEX_WORKSPACE_ROOT:-$(pwd)}}"
  if [ -z "$_ws_root" ] || [ ! -d "$_ws_root" ]; then
    printf 'Error [config]: Invalid workspace_root supplied to load_wiki_config_contract.\n' >&2
    return 1
  fi
  case "$_ws_root" in
    *".."*)
      printf 'Error [config]: Invalid workspace root path traversal detected (OWASP A03).\n' >&2
      return 1
      ;;
  esac
  RNEX_WORKSPACE_ROOT="${_ws_root%/}"

  if [ -z "${RNEX_CFG_REPOS_DIR:-}" ]; then
    _cfg_rdir=""
    if command -v rnex_sdk_get_repos_dir >/dev/null 2>&1; then
      _cfg_rdir="$(rnex_sdk_get_repos_dir "$RNEX_WORKSPACE_ROOT" 2>/dev/null || true)"
    elif command -v yaml_get_repos_dir >/dev/null 2>&1; then
      _cfg_rdir="$(yaml_get_repos_dir 2>/dev/null || true)"
    fi
    _cfg_rdir="${_cfg_rdir#./}"; _cfg_rdir="${_cfg_rdir%/}"
    RNEX_CFG_REPOS_DIR="${_cfg_rdir:-repos}"
  fi

  _wiki_rel="$(_wiki_cfg_opt "${RNEX_CFG_WIKI_DIR:-}" "wikiDir" ".rnex/wiki")"
  while :; do
    case "$_wiki_rel" in
      ./*) _wiki_rel="${_wiki_rel#./}" ;;
      */)  _wiki_rel="${_wiki_rel%/}" ;;
      *)   break ;;
    esac
  done

  case "$_wiki_rel" in
    ''|.|*..*|/*|*\\*|*"
"*)
      printf 'Error [security]: Unsafe wikiDir path "%s" rejected (OWASP A03).\n' "$_wiki_rel" >&2
      return 1
      ;;
  esac

  if command -v rnex_sdk_validate_rel_path >/dev/null 2>&1; then
    if ! rnex_sdk_validate_rel_path "$RNEX_WORKSPACE_ROOT" "$_wiki_rel"; then
      printf 'Error [security]: Unsafe or symlinked wikiDir "%s" rejected (OWASP A03).\n' "$_wiki_rel" >&2
      return 1
    fi
  fi

  case "$_wiki_rel" in
    .git|.git/*|.rnex|.rnex/plugins|.rnex/plugins/*|.rnex/tmp|.rnex/tmp/*|.rnex/hooks|.rnex/hooks/*)
      printf 'Error [security]: wikiDir "%s" overlaps reserved internal directory (B8).\n' "$_wiki_rel" >&2
      return 1
      ;;
    "$RNEX_CFG_REPOS_DIR"|"$RNEX_CFG_REPOS_DIR"/*)
      printf 'Error [security]: wikiDir "%s" overlaps reposDir "%s" (B8).\n' "$_wiki_rel" "$RNEX_CFG_REPOS_DIR" >&2
      return 1
      ;;
  esac
  case "$RNEX_CFG_REPOS_DIR" in
    "$_wiki_rel"/*)
      printf 'Error [security]: wikiDir "%s" contains reposDir "%s" (B8).\n' "$_wiki_rel" "$RNEX_CFG_REPOS_DIR" >&2
      return 1
      ;;
  esac

  if command -v rnex_sdk_list_repos_metadata >/dev/null 2>&1; then
    _cfg_meta="$(rnex_sdk_list_repos_metadata "$RNEX_WORKSPACE_ROOT" 2>/dev/null || true)"
    if [ -n "$_cfg_meta" ]; then
      _wiki_rel_check_err=0
      _wcfg_tab="$(printf '\t')"
      while IFS= read -r _cr_row || [ -n "$_cr_row" ]; do
        [ -n "$_cr_row" ] || continue
        _cr_p="${_cr_row##*"$_wcfg_tab"}"
        while [ "${_cr_p#./}" != "$_cr_p" ]; do _cr_p="${_cr_p#./}"; done
        _cr_p="${_cr_p%/}"
        [ -n "$_cr_p" ] || continue
        case "$_wiki_rel" in "$_cr_p"|"$_cr_p"/*) _wiki_rel_check_err=1; break ;; esac
        case "$_cr_p" in "$_wiki_rel"/*) _wiki_rel_check_err=1; break ;; esac
      done <<EOF_WIKI_CR
$_cfg_meta
EOF_WIKI_CR
      if [ "$_wiki_rel_check_err" -eq 1 ]; then
        printf 'Error [security]: wikiDir "%s" overlaps member repository path (B8).\n' "$_wiki_rel" >&2
        return 1
      fi
    fi
  fi

  RNEX_WIKI_REL_DIR="$_wiki_rel"
  RNEX_WIKI_ROOT="${RNEX_WORKSPACE_ROOT}/${_wiki_rel}"

  _idx_name="$(_wiki_cfg_opt "${RNEX_CFG_INDEX_FILE:-}" "indexFile" "index.md")"
  _wiki_check_safe_leaf_name "indexFile" "$_idx_name" || return 1
  RNEX_WIKI_INDEX_FILE="${RNEX_WIKI_ROOT}/${_idx_name}"

  _log_name="$(_wiki_cfg_opt "${RNEX_CFG_LOG_FILE:-}" "logFile" "log.md")"
  _wiki_check_safe_leaf_name "logFile" "$_log_name" || return 1
  if [ "$_log_name" = "$_idx_name" ]; then
    printf 'Error [config]: indexFile and logFile must not be identical ("%s").\n' "$_idx_name" >&2
    return 1
  fi
  RNEX_WIKI_LOG_FILE="${RNEX_WIKI_ROOT}/${_log_name}"

  RNEX_WIKI_UP_PREFIX="$(compute_upward_rel_prefix "$RNEX_WIKI_REL_DIR")"

  RNEX_WIKI_BTREE_MAX_ROOT_LINES="$(_wiki_cfg_opt "${RNEX_CFG_BTREE_ROOT_MAX_LINES:-}" "btreeRootMaxLines" "80")"
  RNEX_WIKI_BTREE_SHARD_MAX_ENTRIES="$(_wiki_cfg_opt "${RNEX_CFG_BTREE_SHARD_MAX_ENTRIES:-}" "btreeShardMaxEntries" "100")"
  RNEX_WIKI_LOG_MAX_RECORDS="$(_wiki_cfg_opt "${RNEX_CFG_LOG_MAX_RECORDS:-}" "logMaxRecords" "1000")"
  RNEX_WIKI_RECORD_SUMMARY_MAX_LENGTH="$(_wiki_cfg_opt "${RNEX_CFG_RECORD_SUMMARY_MAX_LENGTH:-}" "recordSummaryMaxLength" "100")"

  for _num_val in "$RNEX_WIKI_BTREE_MAX_ROOT_LINES" "$RNEX_WIKI_BTREE_SHARD_MAX_ENTRIES" "$RNEX_WIKI_LOG_MAX_RECORDS" "$RNEX_WIKI_RECORD_SUMMARY_MAX_LENGTH"; do
    case "$_num_val" in
      ''|*[!0-9]*|0*)
        printf 'Error [config]: Numeric threshold "%s" must be a positive integer.\n' "$_num_val" >&2
        return 1
        ;;
    esac
  done

  RNEX_WIKI_RELATIVE_LINKS="$(_wiki_cfg_opt "${RNEX_CFG_RELATIVE_LINKS:-}" "relativeLinks" "rewrite")"
  case "$RNEX_WIKI_RELATIVE_LINKS" in
    strip|delete|unlink) RNEX_WIKI_RELATIVE_LINKS="strip" ;;
    *)                   RNEX_WIKI_RELATIVE_LINKS="rewrite" ;;
  esac

  export RNEX_WORKSPACE_ROOT RNEX_CFG_REPOS_DIR RNEX_WIKI_REL_DIR RNEX_WIKI_ROOT \
         RNEX_WIKI_INDEX_FILE RNEX_WIKI_LOG_FILE RNEX_WIKI_UP_PREFIX \
         RNEX_WIKI_BTREE_MAX_ROOT_LINES RNEX_WIKI_BTREE_SHARD_MAX_ENTRIES \
         RNEX_WIKI_RELATIVE_LINKS RNEX_WIKI_LOG_MAX_RECORDS \
         RNEX_WIKI_RECORD_SUMMARY_MAX_LENGTH
}

is_repo_enabled() {
  _r_name="$1"
  [ -n "$_r_name" ] || return 1
  if command -v rnex_sdk_repo_is_enabled >/dev/null 2>&1; then
    rnex_sdk_repo_is_enabled "$RNEX_WORKSPACE_ROOT" "$_r_name" 2>/dev/null
    return $?
  fi
  if command -v yaml_repo_enabled >/dev/null 2>&1; then
    yaml_repo_enabled "$_r_name" 2>/dev/null
    return $?
  fi
  return 0
}
