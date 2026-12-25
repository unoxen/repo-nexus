#!/bin/sh
# shellcheck shell=sh
# ============================================================================
# lib/sdk/contracts.sh — Scoped plugin config, repo metadata, and gitignore SDK
# ============================================================================

_sdk_resolve_ws_config_files() {
  _sdk_ws="${1:-${RNEX_ROOT:-${NEXUS_DIR:-$PWD}}}"
  if command -v resolve_path >/dev/null 2>&1; then
    _sdk_ws="$(resolve_path "$_sdk_ws" 2>/dev/null || printf '%s' "$_sdk_ws")"
  elif [ -d "$_sdk_ws" ]; then
    _sdk_ws="$(cd "$_sdk_ws" 2>/dev/null && pwd -P)"
  fi

  if [ -n "${NEXUS_DIR:-}" ] && [ "$_sdk_ws" = "$NEXUS_DIR" ] && [ -n "${WORKSPACE_YAML:-}" ]; then
    _sdk_wy="$WORKSPACE_YAML"
    _sdk_wly="${WORKSPACE_LOCAL_YAML:-$_sdk_ws/${RNEX_LOCAL_CONFIG_FILE:-.local.rnex.yaml}}"
  else
    _sdk_wy="$_sdk_ws/${RNEX_CONFIG_FILE:-rnex.yaml}"
    [ -f "$_sdk_wy" ] || [ ! -f "$_sdk_ws/.rnex.yaml" ] || _sdk_wy="$_sdk_ws/.rnex.yaml"
    _sdk_wly="$_sdk_ws/${RNEX_LOCAL_CONFIG_FILE:-.local.rnex.yaml}"
  fi
}

_sdk_in_ws_ctx() {
  _siw_ws="$1"; _siw_fn="$2"; shift 2
  (
    _sdk_resolve_ws_config_files "$_siw_ws"
    NEXUS_DIR="$_sdk_ws"
    RNEX_ROOT="$_sdk_ws"
    WORKSPACE_YAML="$_sdk_wy"
    WORKSPACE_LOCAL_YAML="$_sdk_wly"
    "$_siw_fn" "$@"
  )
}

rnex_sdk_get_workspace_root() {
  (
    _sdk_resolve_ws_config_files "${1:-}"
    [ -n "$_sdk_ws" ] || exit 1
    printf '%s' "$_sdk_ws"
  )
}

_sdk_ctx_repos_dir() {
  if command -v yaml_get_repos_dir >/dev/null 2>&1; then
    yaml_get_repos_dir
  else
    printf '%s' "${REPOS_DIR_REL:-repos}"
  fi
}

rnex_sdk_get_repos_dir() {
  _sdk_in_ws_ctx "${1:-}" _sdk_ctx_repos_dir
}

rnex_sdk_plugin_is_enabled() {
  [ $# -ge 2 ] && [ -n "$2" ] || return 1
  _sdk_in_ws_ctx "$1" provider_plugin_enabled "$2"
}

rnex_sdk_plugin_has_config() {
  [ $# -ge 3 ] || return 1
  (
    _sdk_resolve_ws_config_files "$1"
    _sp_plugin="$2"; shift 2
    { [ -f "$_sdk_wly" ] && rnex_yaml_has_path "$_sdk_wly" "plugins" "$_sp_plugin" "$@"; } || \
    { [ -f "$_sdk_wy" ]  && rnex_yaml_has_path "$_sdk_wy"  "plugins" "$_sp_plugin" "$@"; }
  )
}

rnex_sdk_plugin_config_is_local() {
  [ $# -ge 3 ] || return 1
  (
    _sdk_resolve_ws_config_files "$1"
    _sp_plugin="$2"; shift 2
    [ -f "$_sdk_wly" ] && rnex_yaml_has_path "$_sdk_wly" "plugins" "$_sp_plugin" "$@"
  )
}

rnex_sdk_plugin_validate_config_map() {
  [ $# -ge 3 ] || return 1
  (
    set +e
    _sdk_resolve_ws_config_files "$1"
    _sp_plugin="$2"; shift 2
    _any_found=0
    for _f in "$_sdk_wly" "$_sdk_wy"; do
      [ -f "$_f" ] || continue
      rnex_yaml_is_path_mapping "$_f" "plugins" "$_sp_plugin" "$@"
      _rc=$?
      [ "$_rc" -eq 2 ] && exit 2
      [ "$_rc" -eq 0 ] && _any_found=1
    done
    [ "$_any_found" -eq 1 ] && exit 0
    exit 1
  )
}

rnex_sdk_plugin_get_config_scalar() {
  [ $# -ge 3 ] || return 1
  (
    set +e
    _sdk_resolve_ws_config_files "$1"
    _sp_plugin="$2"; shift 2
    for _f in "$_sdk_wly" "$_sdk_wy"; do
      [ -f "$_f" ] || continue
      if rnex_yaml_has_path "$_f" "plugins" "$_sp_plugin" "$@"; then
        rnex_yaml_get_path_scalar "$_f" "plugins" "$_sp_plugin" "$@"
        exit $?
      fi
    done
    exit 1
  )
}

rnex_sdk_plugin_get_config_json() {
  [ $# -ge 3 ] || return 1
  (
    set +e
    _sdk_resolve_ws_config_files "$1"
    _sp_plugin="$2"; shift 2
    for _f in "$_sdk_wly" "$_sdk_wy"; do
      [ -f "$_f" ] || continue
      if rnex_yaml_has_path "$_f" "plugins" "$_sp_plugin" "$@"; then
        rnex_yaml_is_path_mapping "$_f" "plugins" "$_sp_plugin" "$@" || exit 2
        _blk="$(rnex_yaml_extract_path_block "$_f" "plugins" "$_sp_plugin" "$@")" || exit 2
        _json="$(printf '%s\n' "$_blk" | rnex_yaml_block_to_json 2>/dev/null)" || exit 2
        [ "$_json" = "null" ] && _json="{}"
        case "$_json" in
          "{"*) printf '%s\n' "$_json"; exit 0 ;;
          *) exit 2 ;;
        esac
      fi
    done
    exit 1
  )
}

rnex_sdk_plugin_get_config_seq_records() {
  [ $# -ge 4 ] || return 1
  (
    set +e
    _sdk_resolve_ws_config_files "$1"
    _sp_plugin="$2"; _sp_fields="$3"; shift 3
    for _f in "$_sdk_wly" "$_sdk_wy"; do
      [ -f "$_f" ] || continue
      if rnex_yaml_has_path "$_f" "plugins" "$_sp_plugin" "$@"; then
        rnex_yaml_is_path_sequence "$_f" "plugins" "$_sp_plugin" "$@" || exit 2
        _blk="$(rnex_yaml_extract_path_block "$_f" "plugins" "$_sp_plugin" "$@")" || exit 2
        _old_ifs="$IFS"; set -f; IFS=','
        # shellcheck disable=SC2086
        set -- $_sp_fields
        IFS="$_old_ifs"; set +f
        _recs="$(printf '%s\n' "$_blk" | rnex_yaml_seq_block_to_records "$@" 2>/dev/null)" || exit 2
        [ -n "$_recs" ] && printf '%s\n' "$_recs"
        exit 0
      fi
    done
    exit 1
  )
}

rnex_sdk_list_repos()       { _sdk_in_ws_ctx "${1:-}" yaml_list_repos; }
rnex_sdk_repo_is_enabled()  { [ $# -ge 2 ] && [ -n "$2" ] || return 1; _sdk_in_ws_ctx "$1" repo_is_enabled "$2"; }
rnex_sdk_repo_is_readonly() { [ $# -ge 2 ] && [ -n "$2" ] || return 1; _sdk_in_ws_ctx "$1" repo_is_readonly "$2"; }
rnex_sdk_repo_get_path()    { [ $# -ge 2 ] && [ -n "$2" ] || return 1; _sdk_in_ws_ctx "$1" repo_get_workspace_rel_path "$2"; }

_sdk_ctx_list_repos_metadata() {
  yaml_list_repos | while IFS= read -r _slrm_name || [ -n "$_slrm_name" ]; do
    [ -n "$_slrm_name" ] || continue
    _slrm_en="false"; repo_is_enabled "$_slrm_name" && _slrm_en="true"
    _slrm_ro="false"; repo_is_readonly "$_slrm_name" && _slrm_ro="true"
    printf '%s\t%s\t%s\t%s\n' "$_slrm_name" "$_slrm_en" "$_slrm_ro" "$(repo_get_workspace_rel_path "$_slrm_name")"
  done
}

rnex_sdk_list_repos_metadata() {
  _sdk_in_ws_ctx "${1:-}" _sdk_ctx_list_repos_metadata
}

_sdk_register_gitignore_unlocked() {
  _srge_ws="$1"; _srge_plugin="$2"; shift 2
  _sdk_resolve_ws_config_files "$_srge_ws"
  _srge_pdir="$_sdk_ws/.rnex/plugins/$_srge_plugin"
  _srge_file="$_srge_pdir/.gitignore_entries"
  _srge_rc=0

  if [ $# -eq 0 ]; then
    rm -f "$_srge_file"
  else
    mkdir -p "$_srge_pdir" || return 1
    _srge_tmp="$(rnex_sdk_mktemp_in "$_srge_pdir" ".tmp.gitignore_entries")" || return 1
    _srge_dedup="${_srge_tmp}.dedup"
    : > "$_srge_tmp"
    for _srge_item in "$@"; do
      [ -n "$_srge_item" ] && printf '%s\n' "$_srge_item" >> "$_srge_tmp"
    done
    if awk '!seen[$0]++' "$_srge_tmp" > "$_srge_dedup" && mv "$_srge_dedup" "$_srge_tmp"; then
      if [ -f "$_srge_file" ] && cmp -s "$_srge_tmp" "$_srge_file"; then
        rm -f "$_srge_tmp"
      elif ! rnex_sdk_atomic_write "$_srge_file" "$_srge_tmp"; then
        rm -f "$_srge_tmp"
        _srge_rc=1
      fi
    else
      rm -f "$_srge_tmp" "$_srge_dedup"
      _srge_rc=1
    fi
  fi

  if [ "$_srge_rc" -eq 0 ]; then
    if ! command -v reconcile_gitignore >/dev/null 2>&1 && [ -n "${RNEX_LIB_DIR:-}" ] && [ -f "$RNEX_LIB_DIR/ai.sh" ]; then
      # shellcheck source=/dev/null
      . "$RNEX_LIB_DIR/ai.sh" 2>/dev/null || true
    fi
    if command -v reconcile_gitignore >/dev/null 2>&1; then
      NEXUS_DIR="$_sdk_ws" WORKSPACE_YAML="$_sdk_wy" WORKSPACE_LOCAL_YAML="$_sdk_wly" \
        _RNEX_GITIGNORE_LOCK_HELD=1 _sync_quiet=1 reconcile_gitignore "$_sdk_ws" || _srge_rc=$?
    fi
  fi
  return "$_srge_rc"
}

rnex_sdk_register_gitignore_entries() {
  [ $# -ge 2 ] || return 1
  _srge_ws="$1"; _srge_plugin="$2"; shift 2
  case "$_srge_plugin" in *[!a-zA-Z0-9._-]*|""|.|..) return 1 ;; esac
  (
    _sdk_resolve_ws_config_files "$_srge_ws"
    [ -d "$_sdk_ws" ] || exit 1
    _srge_lock="$_sdk_ws/.rnex/tmp/gitignore.lock"
    mkdir -p "$_sdk_ws/.rnex/tmp" || exit 1
    rnex_sdk_with_lock "$_srge_lock" 30 -- _sdk_register_gitignore_unlocked "$_sdk_ws" "$_srge_plugin" "$@"
  )
}

rnex_sdk_unregister_gitignore_entries() {
  [ $# -ge 2 ] || return 1
  rnex_sdk_register_gitignore_entries "$1" "$2"
}
