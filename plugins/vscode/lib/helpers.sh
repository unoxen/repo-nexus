#!/bin/sh
# shellcheck shell=sh
# ==============================================================================
# plugins/vscode/lib/helpers.sh — Domain-aware VS Code workspace helpers
# ==============================================================================

if [ "${RNEX_VSCODE_HELPERS_SH_SOURCED:-0}" = "1" ]; then
  # shellcheck disable=SC2317
  return 0 2>/dev/null || exit 0
fi
RNEX_VSCODE_HELPERS_SH_SOURCED=1

VSCODE_PLUGIN_ID="vscode"
VSCODE_CONFIG_SECTION="codeWorkspace"
VSCODE_FOLDERS_KEY="folders"
VSCODE_WORKSPACE_EXT=".code-workspace"
VSCODE_DEFAULT_NAME="rnex"
VSCODE_DEFAULT_INCLUDE_READONLY="true"
VSCODE_MANAGED_STAMP_FILE=".managed_workspace"
VSCODE_DEFAULT_SETTINGS_JSON='{
  "search.exclude": {
    "**/node_modules": true,
    "**/.git": true,
    "**/.rnex": true
  }
}'

_vscode_log_err() {
  if command -v log_err >/dev/null 2>&1; then log_err "$1"; else printf '[✗] %s\n' "$1" >&2; fi
}

_vscode_log_ok() {
  if command -v log_ok >/dev/null 2>&1; then
    log_ok "$1"
  elif [ "${RNEX_QUIET:-0}" -eq 0 ] && [ "${_sync_quiet:-0}" -eq 0 ]; then
    printf '[✓] %s\n' "$1"
  fi
}

_vscode_log_warn() {
  if command -v log_warn >/dev/null 2>&1; then
    log_warn "$1" >&2
  elif [ "${RNEX_QUIET:-0}" -eq 0 ] && [ "${_sync_quiet:-0}" -eq 0 ]; then
    printf '[!] %s\n' "$1" >&2
  fi
}

_vscode_resolve_ws() {
  if [ -n "${1:-}" ]; then
    rnex_sdk_get_workspace_root "$1" 2>/dev/null || printf '%s' "$1"
  else
    rnex_sdk_get_workspace_root 2>/dev/null || true
  fi
}

_vscode_cksum() {
  cksum < "$1" 2>/dev/null | {
    read -r _vck_a _vck_b _ && [ -n "${_vck_a:-}" ] && [ -n "${_vck_b:-}" ] && printf '%s:%s' "$_vck_a" "$_vck_b"
  }
}

# Load, merge, and validate `plugins.vscode.codeWorkspace` configuration.
vscode_load_config() {
  _vlc_ws="$(_vscode_resolve_ws "${1:-}")"
  if [ -z "$_vlc_ws" ] || [ ! -d "$_vlc_ws" ]; then
    _vscode_log_err "vscode plugin: invalid or missing workspace root '${_vlc_ws}'."
    return 1
  fi

  _vlc_rc=0
  _vlc_plugin_en="$(rnex_sdk_plugin_get_config_scalar "$_vlc_ws" "$VSCODE_PLUGIN_ID" "enabled")" || _vlc_rc=$?
  if [ "$_vlc_rc" -eq 2 ]; then
    _vscode_log_err "Invalid plugins.${VSCODE_PLUGIN_ID}.enabled: expected boolean (true or false)."
    return 1
  elif [ "$_vlc_rc" -eq 0 ] && ! vscode_parse_bool "$_vlc_plugin_en" >/dev/null 2>&1; then
    _vscode_log_err "Invalid boolean for plugins.${VSCODE_PLUGIN_ID}.enabled: '${_vlc_plugin_en}' (expected true or false)."
    return 1
  fi

  _vlc_rc=0
  rnex_sdk_plugin_validate_config_map "$_vlc_ws" "$VSCODE_PLUGIN_ID" "$VSCODE_CONFIG_SECTION" || _vlc_rc=$?
  if [ "$_vlc_rc" -eq 2 ]; then
    _vscode_log_err "Invalid plugins.${VSCODE_PLUGIN_ID}.${VSCODE_CONFIG_SECTION}: expected mapping object (e.g. '${VSCODE_CONFIG_SECTION}: { name: \"rnex\" }')."
    return 1
  fi

  if rnex_sdk_plugin_has_config "$_vlc_ws" "$VSCODE_PLUGIN_ID" "$VSCODE_CONFIG_SECTION" "enabled"; then
    _vscode_log_err "Removed configuration key 'plugins.${VSCODE_PLUGIN_ID}.${VSCODE_CONFIG_SECTION}.enabled' — remove 'codeWorkspace.enabled' and control VS Code workspace generation at the 'plugins.${VSCODE_PLUGIN_ID}' level instead (e.g., 'plugins.${VSCODE_PLUGIN_ID}.enabled: false' or 'rnex plugin disable ${VSCODE_PLUGIN_ID}')."
    return 1
  fi

  _vlc_rc=0
  _vlc_raw_name="$(rnex_sdk_plugin_get_config_scalar "$_vlc_ws" "$VSCODE_PLUGIN_ID" "$VSCODE_CONFIG_SECTION" "name")" || _vlc_rc=$?
  if [ "$_vlc_rc" -eq 2 ]; then
    _vscode_log_err "Invalid plugins.${VSCODE_PLUGIN_ID}.${VSCODE_CONFIG_SECTION}.name: expected non-empty string."
    return 1
  elif [ "$_vlc_rc" -eq 0 ]; then
    _vlc_filename="$(vscode_normalize_workspace_filename "$_vlc_raw_name")" || {
      _vscode_log_err "Invalid plugins.${VSCODE_PLUGIN_ID}.${VSCODE_CONFIG_SECTION}.name '${_vlc_raw_name}': must be non-empty, match ^[A-Za-z0-9][A-Za-z0-9._-]*\$, and contain no path separators or '..'."
      return 1
    }
    _vlc_name="${_vlc_filename%"$VSCODE_WORKSPACE_EXT"}"
  else
    _vlc_name="$VSCODE_DEFAULT_NAME"
    _vlc_filename="${VSCODE_DEFAULT_NAME}${VSCODE_WORKSPACE_EXT}"
  fi

  _vlc_rc=0
  _vlc_raw_iro="$(rnex_sdk_plugin_get_config_scalar "$_vlc_ws" "$VSCODE_PLUGIN_ID" "$VSCODE_CONFIG_SECTION" "includeReadonlyRepos")" || _vlc_rc=$?
  if [ "$_vlc_rc" -eq 2 ]; then
    _vscode_log_err "Invalid plugins.${VSCODE_PLUGIN_ID}.${VSCODE_CONFIG_SECTION}.includeReadonlyRepos: expected boolean (true or false)."
    return 1
  elif [ "$_vlc_rc" -eq 0 ]; then
    _vlc_include_ro="$(vscode_parse_bool "$_vlc_raw_iro")" || {
      _vscode_log_err "Invalid boolean for plugins.${VSCODE_PLUGIN_ID}.${VSCODE_CONFIG_SECTION}.includeReadonlyRepos: '${_vlc_raw_iro}' (expected true or false)."
      return 1
    }
  else
    _vlc_include_ro="$VSCODE_DEFAULT_INCLUDE_READONLY"
  fi

  _vlc_rc=0
  _vlc_settings_json="$(rnex_sdk_plugin_get_config_json "$_vlc_ws" "$VSCODE_PLUGIN_ID" "$VSCODE_CONFIG_SECTION" "settings")" || _vlc_rc=$?
  if [ "$_vlc_rc" -eq 2 ]; then
    _vscode_log_err "Invalid YAML mapping in plugins.${VSCODE_PLUGIN_ID}.${VSCODE_CONFIG_SECTION}.settings."
    return 1
  elif [ "$_vlc_rc" -eq 1 ]; then
    _vlc_settings_json="$VSCODE_DEFAULT_SETTINGS_JSON"
  fi

  _vlc_has_custom_folders="false"
  if vscode_has_custom_folders "$_vlc_ws"; then
    _vlc_has_custom_folders="true"
    vscode_resolve_custom_folders "$_vlc_ws" "validate" >/dev/null || return 1
  fi

  VSCODE_CFG_WS_ROOT="$_vlc_ws"
  VSCODE_CFG_NAME="$_vlc_name"
  VSCODE_CFG_FILENAME="$_vlc_filename"
  VSCODE_CFG_INCLUDE_READONLY="$_vlc_include_ro"
  VSCODE_CFG_SETTINGS_JSON="$_vlc_settings_json"
  VSCODE_CFG_HAS_CUSTOM_FOLDERS="$_vlc_has_custom_folders"
  return 0
}

# Emit `<repo_name>\t<repo_rel_path>` for enabled, existing member repositories.
vscode_filter_workspace_repos() {
  _vfwr_ws="${1:-${VSCODE_CFG_WS_ROOT:-}}"
  _vfwr_inc_ro="${2:-${VSCODE_CFG_INCLUDE_READONLY:-$VSCODE_DEFAULT_INCLUDE_READONLY}}"
  _vfwr_inc_ro="$(vscode_parse_bool "$_vfwr_inc_ro")" || return 1
  [ -n "$_vfwr_ws" ] || return 1

  _vfwr_tab="$(printf '\t')"
  rnex_sdk_list_repos_metadata "$_vfwr_ws" | while IFS= read -r _vfwr_line || [ -n "$_vfwr_line" ]; do
    [ -n "$_vfwr_line" ] || continue
    _vfwr_name="${_vfwr_line%%"$_vfwr_tab"*}"
    _vfwr_rest="${_vfwr_line#*"$_vfwr_tab"}"
    _vfwr_en="${_vfwr_rest%%"$_vfwr_tab"*}"
    _vfwr_rest="${_vfwr_rest#*"$_vfwr_tab"}"
    _vfwr_ro="${_vfwr_rest%%"$_vfwr_tab"*}"
    _vfwr_path="${_vfwr_rest#*"$_vfwr_tab"}"

    [ "$_vfwr_en" = "true" ] || continue
    [ -n "$_vfwr_path" ] || continue
    case "$_vfwr_path" in
      /*) _vfwr_abs_path="$_vfwr_path" ;;
      *)  _vfwr_abs_path="$_vfwr_ws/$_vfwr_path" ;;
    esac
    [ -d "$_vfwr_abs_path" ] || continue
    if [ "$_vfwr_inc_ro" = "false" ] && [ "$_vfwr_ro" = "true" ]; then
      continue
    fi
    printf '%s\t%s\n' "$_vfwr_name" "$_vfwr_path"
  done
}

vscode_has_custom_folders() {
  _vhcf_ws="${1:-${VSCODE_CFG_WS_ROOT:-}}"
  [ -n "$_vhcf_ws" ] || return 1
  rnex_sdk_plugin_has_config "$_vhcf_ws" "$VSCODE_PLUGIN_ID" "$VSCODE_FOLDERS_KEY"
}

vscode_resolve_default_folders() {
  _vrdf_ws="${1:-${VSCODE_CFG_WS_ROOT:-}}"
  _vrdf_inc_ro="${2:-${VSCODE_CFG_INCLUDE_READONLY:-$VSCODE_DEFAULT_INCLUDE_READONLY}}"
  [ -n "$_vrdf_ws" ] || return 1

  _vrdf_root_label="${_vrdf_ws##*/}"
  [ -n "$_vrdf_root_label" ] || _vrdf_root_label="/"
  _vrdf_repos="$(vscode_filter_workspace_repos "$_vrdf_ws" "$_vrdf_inc_ro")" || return 1

  printf '%s\037%s\n' "${_vrdf_root_label} (Workspace Root)" "."
  if [ -n "$_vrdf_repos" ]; then
    _vrdf_tab="$(printf '\t')"
    printf '%s\n' "$_vrdf_repos" | while IFS= read -r _vrdf_row || [ -n "$_vrdf_row" ]; do
      [ -n "$_vrdf_row" ] || continue
      _vrdf_rname="${_vrdf_row%%"$_vrdf_tab"*}"
      _vrdf_rpath="${_vrdf_row#*"$_vrdf_tab"}"
      [ -n "$_vrdf_rpath" ] || continue
      printf '%s\037%s\n' "$_vrdf_rname" "$_vrdf_rpath"
    done
  fi
}

vscode_resolve_custom_folders() {
  _vrcf_ws="${1:-${VSCODE_CFG_WS_ROOT:-}}"
  _vrcf_mode="${2:-resolve}"
  [ -n "$_vrcf_ws" ] || return 1

  _vrcf_rc=0
  _vrcf_raw="$(rnex_sdk_plugin_get_config_seq_records "$_vrcf_ws" "$VSCODE_PLUGIN_ID" "path,name" "$VSCODE_FOLDERS_KEY")" || _vrcf_rc=$?
  if [ "$_vrcf_rc" -eq 2 ]; then
    _vscode_log_err "Invalid plugins.${VSCODE_PLUGIN_ID}.${VSCODE_FOLDERS_KEY}: expected a YAML list of path strings or { path, name } objects."
    return 1
  elif [ "$_vrcf_rc" -ne 0 ]; then
    return 1
  fi

  if [ -z "$_vrcf_raw" ]; then
    if [ "$_vrcf_mode" != "validate" ]; then
      _vscode_log_warn "vscode plugin: plugins.${VSCODE_PLUGIN_ID}.${VSCODE_FOLDERS_KEY} is empty; generating workspace with an empty folders list."
    fi
    return 0
  fi

  _vrcf_is_local=0
  if rnex_sdk_plugin_config_is_local "$_vrcf_ws" "$VSCODE_PLUGIN_ID" "$VSCODE_FOLDERS_KEY" 2>/dev/null; then
    _vrcf_is_local=1
  fi

  _vrcf_us="$(printf '\037')"
  printf '%s\n' "$_vrcf_raw" | {
    _vrcf_idx=0
    while IFS= read -r _vrcf_line || [ -n "$_vrcf_line" ]; do
      [ -n "$_vrcf_line" ] || continue
      _vrcf_idx=$((_vrcf_idx + 1))
      _vrcf_kind="${_vrcf_line%%"$_vrcf_us"*}"
      _vrcf_rest="${_vrcf_line#*"$_vrcf_us"}"
      _vrcf_path=""; _vrcf_name=""

      case "$_vrcf_kind" in
        S)
          _vrcf_path="$_vrcf_rest"
          if [ -z "$_vrcf_path" ]; then
            _vscode_log_err "Invalid plugins.${VSCODE_PLUGIN_ID}.${VSCODE_FOLDERS_KEY}[${_vrcf_idx}]: folder path must be a non-empty string."
            exit 1
          fi
          ;;
        M)
          _vrcf_has_path="${_vrcf_rest%%"$_vrcf_us"*}"; _vrcf_rest="${_vrcf_rest#*"$_vrcf_us"}"
          _vrcf_path="${_vrcf_rest%%"$_vrcf_us"*}";     _vrcf_rest="${_vrcf_rest#*"$_vrcf_us"}"
          _vrcf_has_name="${_vrcf_rest%%"$_vrcf_us"*}"; _vrcf_name="${_vrcf_rest#*"$_vrcf_us"}"
          if [ "$_vrcf_has_path" != "1" ]; then
            _vscode_log_err "Invalid plugins.${VSCODE_PLUGIN_ID}.${VSCODE_FOLDERS_KEY}[${_vrcf_idx}]: object entry is missing required 'path' field."
            exit 1
          fi
          if [ -z "$_vrcf_path" ]; then
            _vscode_log_err "Invalid plugins.${VSCODE_PLUGIN_ID}.${VSCODE_FOLDERS_KEY}[${_vrcf_idx}]: 'path' must be a non-empty string."
            exit 1
          fi
          [ "$_vrcf_has_name" = "1" ] || _vrcf_name=""
          ;;
        *)
          _vscode_log_err "Invalid plugins.${VSCODE_PLUGIN_ID}.${VSCODE_FOLDERS_KEY}[${_vrcf_idx}]: expected string or { path, name } object."
          exit 1
          ;;
      esac

      if [ "$_vrcf_is_local" -eq 0 ] && [ "$_vrcf_path" != "." ]; then
        if ! rnex_sdk_validate_rel_path "$_vrcf_ws" "$_vrcf_path"; then
          _vscode_log_err "Invalid plugins.${VSCODE_PLUGIN_ID}.${VSCODE_FOLDERS_KEY}[${_vrcf_idx}]: folder path '${_vrcf_path}' escapes workspace (use relative paths in shared config or declare in .local.rnex.yaml)."
          exit 1
        fi
      fi

      if [ "$_vrcf_mode" != "validate" ]; then
        case "$_vrcf_path" in
          /*) _vrcf_abs="$_vrcf_path" ;;
          *)  _vrcf_abs="$_vrcf_ws/$_vrcf_path" ;;
        esac
        if [ ! -e "$_vrcf_abs" ]; then
          _vscode_log_warn "vscode plugin: configured folder path '${_vrcf_path}' does not exist on disk."
        elif [ ! -d "$_vrcf_abs" ]; then
          _vscode_log_warn "vscode plugin: configured folder path '${_vrcf_path}' is not a directory."
        fi
        printf '%s\037%s\n' "$_vrcf_name" "$_vrcf_path"
      fi
    done
  } || return 1
}

vscode_render_workspace_json() {
  _vrwj_folders="$1"
  _vrwj_settings_json="$2"
  _vrwj_us="$(printf '\037')"

  printf '{\n'
  if [ -z "$_vrwj_folders" ]; then
    printf '  "folders": [],\n'
  else
    printf '  "folders": [\n'
    printf '%s\n' "$_vrwj_folders" | {
      _vrwj_first=1
      while IFS= read -r _vrwj_row || [ -n "$_vrwj_row" ]; do
        [ -n "$_vrwj_row" ] || continue
        _vrwj_fname="${_vrwj_row%%"$_vrwj_us"*}"
        _vrwj_fpath="${_vrwj_row#*"$_vrwj_us"}"
        [ -n "$_vrwj_fpath" ] || continue
        if [ "$_vrwj_first" -eq 1 ]; then _vrwj_first=0; else printf ',\n'; fi
        _vrwj_fp_esc="$(vscode_json_escape "$_vrwj_fpath")"
        printf '    {\n'
        if [ -n "$_vrwj_fname" ]; then
          _vrwj_fn_esc="$(vscode_json_escape "$_vrwj_fname")"
          printf '      "name": "%s",\n' "$_vrwj_fn_esc"
        fi
        printf '      "path": "%s"\n' "$_vrwj_fp_esc"
        printf '    }'
      done
    }
    printf '\n  ],\n'
  fi

  printf '%s\n' "$_vrwj_settings_json" | awk '
    NR == 1 { print "  \"settings\": " $0; next }
    { print "  " $0 }
  '
  printf '}\n'
}

_vscode_write_locked() {
  _vwl_ws="$1"; _vwl_fn="$2"; _vwl_content="$3"
  _vwl_dest="$_vwl_ws/$_vwl_fn"
  _vwl_scope="$_vwl_ws/.rnex/plugins/$VSCODE_PLUGIN_ID"
  _vwl_stamp="$_vwl_scope/$VSCODE_MANAGED_STAMP_FILE"
  _vwl_ckstamp="$_vwl_scope/.managed_workspace_cksum"

  if [ -L "$_vwl_dest" ]; then
    _vscode_log_err "vscode plugin: refusing to write through symlink at '${_vwl_dest}'."
    return 1
  fi
  if [ -e "$_vwl_dest" ] && [ ! -f "$_vwl_dest" ]; then
    _vscode_log_err "vscode plugin: refusing to overwrite non-regular file at '${_vwl_dest}'."
    return 1
  fi

  _vwl_prev_to_clean=""; _vwl_prev=""
  if [ -f "$_vwl_stamp" ]; then
    _vwl_prev="$(cat "$_vwl_stamp" 2>/dev/null || true)"
    if [ -n "$_vwl_prev" ] && [ "$_vwl_prev" != "$_vwl_fn" ]; then
      if _vwl_prev_safe="$(vscode_normalize_workspace_filename "$_vwl_prev" 2>/dev/null)"; then
        _vwl_prev_to_clean="$_vwl_ws/$_vwl_prev_safe"
      fi
    fi
  fi

  if [ -f "$_vwl_dest" ] && [ "${_RNEX_VSCODE_FORCE:-0}" != "1" ]; then
    _vwl_dest_ck="$(_vscode_cksum "$_vwl_dest")"
    _vwl_rec_ck=""
    [ -f "$_vwl_ckstamp" ] && _vwl_rec_ck="$(cat "$_vwl_ckstamp" 2>/dev/null || true)"
    if [ ! -f "$_vwl_stamp" ] || [ "$_vwl_prev" != "$_vwl_fn" ]; then
      _vscode_log_err "vscode plugin: refusing to overwrite unmanaged pre-existing '${_vwl_fn}'."
      return 1
    fi
    if [ -n "$_vwl_rec_ck" ] && [ "$_vwl_rec_ck" != "${_vwl_fn}|${_vwl_dest_ck}" ]; then
      _vscode_log_err "vscode plugin: refusing to overwrite externally modified '${_vwl_fn}'."
      return 1
    fi
  fi

  _vwl_tmp="$(rnex_sdk_mktemp_in "$_vwl_ws" ".rnex_vsc")" || return 1
  if ! printf '%s\n' "$_vwl_content" > "$_vwl_tmp"; then
    rm -f "$_vwl_tmp" 2>/dev/null || true
    return 1
  fi

  _vwl_existed=0
  [ -f "$_vwl_dest" ] && _vwl_existed=1
  if [ "$_vwl_existed" -eq 1 ] && cmp -s "$_vwl_tmp" "$_vwl_dest"; then
    rm -f "$_vwl_tmp"
  else
    if ! rnex_sdk_atomic_write "$_vwl_dest" "$_vwl_tmp"; then
      rm -f "$_vwl_tmp" 2>/dev/null || true
      return 1
    fi
    if [ "$_vwl_existed" -eq 1 ]; then
      _vscode_log_ok "Updated $_vwl_fn"
    else
      _vscode_log_ok "Created $_vwl_fn (VS Code multi-root workspace)"
    fi
  fi

  _vwl_stamp_tmp="$(rnex_sdk_mktemp_in "$_vwl_scope" ".rnex_vs_st")" || return 1
  _vwl_ck_tmp="$(rnex_sdk_mktemp_in "$_vwl_scope" ".rnex_vs_ck")" || { rm -f "$_vwl_stamp_tmp" 2>/dev/null || true; return 1; }
  if ! printf '%s\n' "$_vwl_fn" > "$_vwl_stamp_tmp" || \
     ! printf '%s|%s\n' "$_vwl_fn" "$(_vscode_cksum "$_vwl_dest")" > "$_vwl_ck_tmp" || \
     ! rnex_sdk_atomic_write "$_vwl_stamp" "$_vwl_stamp_tmp" || \
     ! rnex_sdk_atomic_write "$_vwl_ckstamp" "$_vwl_ck_tmp"; then
    rm -f "$_vwl_stamp_tmp" "$_vwl_ck_tmp" 2>/dev/null || true
    return 1
  fi
  if [ -n "$_vwl_prev_to_clean" ] && [ -f "$_vwl_prev_to_clean" ] && [ ! -L "$_vwl_prev_to_clean" ]; then
    rm -f "$_vwl_prev_to_clean" || return 1
  fi
  return 0
}

vscode_write_workspace_atomic() {
  _vwwa_ws="$1"; _vwwa_raw_fn="$2"; _vwwa_content="$3"
  [ -n "$_vwwa_ws" ] && [ -d "$_vwwa_ws" ] || {
    _vscode_log_err "vscode plugin: target workspace directory missing '${_vwwa_ws}'."
    return 1
  }
  _vwwa_fn="$(vscode_normalize_workspace_filename "$_vwwa_raw_fn")" || {
    _vscode_log_err "vscode plugin: unsafe target filename '${_vwwa_raw_fn}' rejected."
    return 1
  }
  mkdir -p "$_vwwa_ws/.rnex/plugins/$VSCODE_PLUGIN_ID" "$_vwwa_ws/.rnex/tmp" || return 1
  rnex_sdk_with_lock "$_vwwa_ws/.rnex/tmp/vscode.lock" 30 -- \
    _vscode_write_locked "$_vwwa_ws" "$_vwwa_fn" "$_vwwa_content" || return $?
  rnex_sdk_register_gitignore_entries "$_vwwa_ws" "$VSCODE_PLUGIN_ID" "$_vwwa_fn"
}

_vscode_cleanup_locked() {
  _vcl_ws="$1"
  _vcl_scope="$_vcl_ws/.rnex/plugins/$VSCODE_PLUGIN_ID"
  _vcl_stamp="$_vcl_scope/$VSCODE_MANAGED_STAMP_FILE"
  _vcl_ckstamp="$_vcl_scope/.managed_workspace_cksum"
  [ -f "$_vcl_stamp" ] || return 0

  _vcl_prev="$(cat "$_vcl_stamp" 2>/dev/null || true)"
  _vcl_rec_ck=""
  [ -f "$_vcl_ckstamp" ] && _vcl_rec_ck="$(cat "$_vcl_ckstamp" 2>/dev/null || true)"
  if [ -n "$_vcl_prev" ]; then
    if _vcl_prev_safe="$(vscode_normalize_workspace_filename "$_vcl_prev" 2>/dev/null)"; then
      if [ -f "$_vcl_ws/$_vcl_prev_safe" ] && [ ! -L "$_vcl_ws/$_vcl_prev_safe" ]; then
        _vcl_cur_ck="$(_vscode_cksum "$_vcl_ws/$_vcl_prev_safe")"
        if [ -n "$_vcl_rec_ck" ] && [ "$_vcl_rec_ck" != "${_vcl_prev_safe}|${_vcl_cur_ck}" ] && [ "${_RNEX_VSCODE_FORCE:-0}" != "1" ]; then
          _vscode_log_warn "vscode plugin: preserving externally modified '${_vcl_prev_safe}'"
        else
          rm -f "$_vcl_ws/$_vcl_prev_safe" || return 1
          _vscode_log_ok "Removed $_vcl_prev_safe"
        fi
      fi
    fi
  fi
  rm -f "$_vcl_stamp" "$_vcl_ckstamp"
}

vscode_cleanup_workspace() {
  _vcw_ws="$(_vscode_resolve_ws "${1:-}")"
  [ -n "$_vcw_ws" ] && [ -d "$_vcw_ws" ] || return 0

  if [ -f "$_vcw_ws/.rnex/plugins/$VSCODE_PLUGIN_ID/$VSCODE_MANAGED_STAMP_FILE" ]; then
    mkdir -p "$_vcw_ws/.rnex/tmp" || return 1
    rnex_sdk_with_lock "$_vcw_ws/.rnex/tmp/vscode.lock" 30 -- _vscode_cleanup_locked "$_vcw_ws" || return $?
  fi
  rnex_sdk_unregister_gitignore_entries "$_vcw_ws" "$VSCODE_PLUGIN_ID"
}

vscode_reconcile_workspace() {
  _vrw_ws="${1:-}"
  vscode_load_config "$_vrw_ws" || return 1
  if ! rnex_sdk_plugin_is_enabled "$VSCODE_CFG_WS_ROOT" "$VSCODE_PLUGIN_ID"; then
    vscode_cleanup_workspace "$VSCODE_CFG_WS_ROOT"
    return 0
  fi
  if vscode_has_custom_folders "$VSCODE_CFG_WS_ROOT"; then
    _vrw_folders="$(vscode_resolve_custom_folders "$VSCODE_CFG_WS_ROOT")" || return 1
  else
    _vrw_folders="$(vscode_resolve_default_folders "$VSCODE_CFG_WS_ROOT" "$VSCODE_CFG_INCLUDE_READONLY")" || return 1
  fi
  _vrw_json="$(vscode_render_workspace_json "$_vrw_folders" "$VSCODE_CFG_SETTINGS_JSON")" || return 1
  vscode_write_workspace_atomic "$VSCODE_CFG_WS_ROOT" "$VSCODE_CFG_FILENAME" "$_vrw_json"
}
