#!/bin/sh
# shellcheck shell=sh
# ==============================================================================
# File: plugins/vscode/lib/helpers.sh
# Architectural Layer: Domain-Aware Composable Helpers (helpers/)
# Single Responsibility:
#   Orchestrate VS Code multi-root `.code-workspace` configuration resolution,
#   physically present enabled/read-only repository filtering, RFC 8259 JSON
#   rendering, atomic file persistence via `.rnex/plugins/vscode/`, and managed
#   `.gitignore` reconciliation strictly through `lib/sdk.sh` contracts.
#
# Design Patterns & Principles:
#   - Dependency Inversion Principle (DIP): Never parses `rnex.yaml` or
#     `.local.rnex.yaml` directly; consumes all configuration, repository
#     metadata, and `.gitignore` registration exclusively via `lib/sdk.sh`.
#   - Single Responsibility Principle (SRP): Distinct helpers for config
#     loading, repository filtering, pure JSON rendering, atomic file write,
#     and managed artifact cleanup.
#   - Fail-Fast Principle: Rejects invalid workspace names, invalid booleans,
#     and malformed settings YAML before performing any filesystem writes.
#   - Strict Encapsulation: Temporary staging files and managed workspace state
#     stamps reside strictly under `.rnex/plugins/vscode/`.
#
# Extension Points:
#   Additional VS Code workspace sections (e.g., `extensions`, `launch`) can be
#   extended inside `vscode_load_config` and `vscode_render_workspace_json`
#   without modifying lifecycle hook entrypoints.
#
# Standards: Pure POSIX Shell (/bin/sh), OWASP Top 10 A01/A03/A04.
# ==============================================================================

# Guard against redundant multiple inclusion
if [ "${RNEX_VSCODE_HELPERS_SH_SOURCED:-0}" = "1" ]; then
  # shellcheck disable=SC2317
  return 0 2>/dev/null || exit 0
fi
RNEX_VSCODE_HELPERS_SH_SOURCED=1

# ------------------------------------------------------------------------------
# Plugin Configuration Contract Defaults (Zero Hardcoding Inside Logic)
# ------------------------------------------------------------------------------
VSCODE_PLUGIN_ID="vscode"
VSCODE_CONFIG_SECTION="codeWorkspace"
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

# ------------------------------------------------------------------------------
# Internal Helper: _vscode_log_err / _vscode_log_ok
# Delegates to core/SDK logging when available, with minimal POSIX fallbacks.
# ------------------------------------------------------------------------------
_vscode_log_err() {
  if command -v log_err >/dev/null 2>&1; then
    log_err "$1"
  else
    printf '[✗] %s\n' "$1" >&2
  fi
}

_vscode_log_ok() {
  if command -v log_ok >/dev/null 2>&1; then
    log_ok "$1"
  elif [ "${RNEX_QUIET:-0}" -eq 0 ] && [ "${_sync_quiet:-0}" -eq 0 ]; then
    printf '[✓] %s\n' "$1"
  fi
}

# ==============================================================================
# vscode_load_config
# ==============================================================================
# Loads, merges (`.local.rnex.yaml` > `rnex.yaml` > defaults), and strictly
# validates the `plugins.vscode.codeWorkspace` configuration contract via
# `lib/sdk.sh` without parsing YAML files directly.
#
# Defaults:
#   - `codeWorkspace.name`:                 `"rnex"` (-> `rnex.code-workspace`)
#   - `codeWorkspace.includeReadonlyRepos`: `"true"`
#   - `codeWorkspace.settings`:             `search.exclude` defaults
#
# Populates read-only runtime contract variables on success:
#   - `VSCODE_CFG_WS_ROOT`
#   - `VSCODE_CFG_NAME`             (validated base name, e.g. `"rnex"`)
#   - `VSCODE_CFG_FILENAME`         (validated filename, e.g. `"rnex.code-workspace"`)
#   - `VSCODE_CFG_INCLUDE_READONLY` (`"true"` | `"false"`)
#   - `VSCODE_CFG_SETTINGS_JSON`    (validated RFC 8259 JSON object)
#
# @param $1 ws_root (string, optional) - Workspace root path (defaults to SDK root).
# @returns 0 on valid configuration; 1 on schema, boolean, name, or YAML error.
# @throws Emits descriptive error to stderr and returns 1 (Fail-Fast).
# @sideEffects Sets VSCODE_CFG_* configuration contract variables in current shell.
# ==============================================================================
vscode_load_config() {
  # 1. Resolve and verify canonical workspace root via SDK contract
  _vlc_ws="${1:-}"
  if [ -z "$_vlc_ws" ]; then
    _vlc_ws="$(rnex_sdk_get_workspace_root 2>/dev/null || true)"
  else
    _vlc_ws="$(rnex_sdk_get_workspace_root "$_vlc_ws" 2>/dev/null || printf '%s' "$_vlc_ws")"
  fi
  if [ -z "$_vlc_ws" ] || [ ! -d "$_vlc_ws" ]; then
    _vscode_log_err "vscode plugin: invalid or missing workspace root '${_vlc_ws}'."
    return 1
  fi

  # 2. Validate explicit plugins.vscode.enabled scalar if declared (Fail-Fast)
  _vlc_rc=0
  _vlc_plugin_en="$(rnex_sdk_plugin_get_config_scalar "$_vlc_ws" "$VSCODE_PLUGIN_ID" "enabled")" || _vlc_rc=$?
  if [ "$_vlc_rc" -eq 2 ]; then
    _vscode_log_err "Invalid plugins.${VSCODE_PLUGIN_ID}.enabled: expected boolean (true or false)."
    return 1
  elif [ "$_vlc_rc" -eq 0 ]; then
    if ! vscode_parse_bool "$_vlc_plugin_en" >/dev/null 2>&1; then
      _vscode_log_err "Invalid boolean for plugins.${VSCODE_PLUGIN_ID}.enabled: '${_vlc_plugin_en}' (expected true or false)."
      return 1
    fi
  fi

  # 3. Validate plugins.vscode.codeWorkspace container is a YAML mapping when present
  _vlc_rc=0
  rnex_sdk_plugin_validate_config_map "$_vlc_ws" "$VSCODE_PLUGIN_ID" "$VSCODE_CONFIG_SECTION" || _vlc_rc=$?
  if [ "$_vlc_rc" -eq 2 ]; then
    _vscode_log_err "Invalid plugins.${VSCODE_PLUGIN_ID}.${VSCODE_CONFIG_SECTION}: expected mapping object (e.g. '${VSCODE_CONFIG_SECTION}: { name: \"rnex\" }')."
    return 1
  fi

  # 4. Reject removed plugins.vscode.codeWorkspace.enabled key (Fail-Fast migration check)
  if rnex_sdk_plugin_has_config "$_vlc_ws" "$VSCODE_PLUGIN_ID" "$VSCODE_CONFIG_SECTION" "enabled"; then
    _vscode_log_err "Removed configuration key 'plugins.${VSCODE_PLUGIN_ID}.${VSCODE_CONFIG_SECTION}.enabled' — remove 'codeWorkspace.enabled' and control VS Code workspace generation at the 'plugins.${VSCODE_PLUGIN_ID}' level instead (e.g., 'plugins.${VSCODE_PLUGIN_ID}.enabled: false' or 'rnex plugin disable ${VSCODE_PLUGIN_ID}')."
    return 1
  fi

  # 5. Resolve & validate codeWorkspace.name (default: "rnex" -> "rnex.code-workspace")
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

  # 6. Resolve & validate codeWorkspace.includeReadonlyRepos (default: true)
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

  # 7. Resolve & validate codeWorkspace.settings JSON (atomic replacement; default search.exclude)
  _vlc_rc=0
  _vlc_settings_json="$(rnex_sdk_plugin_get_config_json "$_vlc_ws" "$VSCODE_PLUGIN_ID" "$VSCODE_CONFIG_SECTION" "settings")" || _vlc_rc=$?
  if [ "$_vlc_rc" -eq 2 ]; then
    _vscode_log_err "Invalid YAML mapping in plugins.${VSCODE_PLUGIN_ID}.${VSCODE_CONFIG_SECTION}.settings."
    return 1
  elif [ "$_vlc_rc" -eq 1 ]; then
    _vlc_settings_json="$VSCODE_DEFAULT_SETTINGS_JSON"
  fi

  # 8. Publish immutable runtime configuration contract variables
  VSCODE_CFG_WS_ROOT="$_vlc_ws"
  VSCODE_CFG_NAME="$_vlc_name"
  VSCODE_CFG_FILENAME="$_vlc_filename"
  VSCODE_CFG_INCLUDE_READONLY="$_vlc_include_ro"
  VSCODE_CFG_SETTINGS_JSON="$_vlc_settings_json"
  return 0
}

# ==============================================================================
# vscode_filter_workspace_repos
# ==============================================================================
# Iterates member repository metadata supplied by `lib/sdk.sh`
# (`rnex_sdk_list_repos_metadata`) and enforces the Repository Inclusion Truth
# Table:
#   - Exclude any repository where `enabled != true`.
#   - Exclude any repository whose resolved directory does not physically exist on disk.
#   - Exclude any read-only repository when `includeReadonlyRepos == false`.
#   - Include enabled, physically existing read-write repositories always, and
#     enabled, physically existing read-only repositories when
#     `includeReadonlyRepos == true`.
#
# Emits tab-delimited `<repo_name>\t<repo_rel_path>` lines to stdout so repo
# names containing spaces or quotes remain completely intact.
#
# @param $1 ws_root              (string) - Workspace root directory.
# @param $2 include_readonly     (string) - Normalized `"true"` or `"false"`.
# @returns Tab-delimited `<repo_name>\t<repo_rel_path>` lines on stdout.
# @throws Returns 1 if `include_readonly` is not a valid boolean.
# @pure Read-only filtering over SDK metadata.
# ==============================================================================
vscode_filter_workspace_repos() {
  _vfwr_ws="${1:-${VSCODE_CFG_WS_ROOT:-}}"
  _vfwr_inc_ro="${2:-${VSCODE_CFG_INCLUDE_READONLY:-$VSCODE_DEFAULT_INCLUDE_READONLY}}"

  _vfwr_inc_ro="$(vscode_parse_bool "$_vfwr_inc_ro")" || return 1
  [ -n "$_vfwr_ws" ] || return 1

  _vfwr_tab="$(printf '\t')"
  rnex_sdk_list_repos_metadata "$_vfwr_ws" | while IFS= read -r _vfwr_line || [ -n "$_vfwr_line" ]; do
    [ -n "$_vfwr_line" ] || continue

    # Split 4-column TSV record: <name>\t<enabled>\t<readonly>\t<rel_path>
    _vfwr_name="${_vfwr_line%%"$_vfwr_tab"*}"
    _vfwr_rest="${_vfwr_line#*"$_vfwr_tab"}"
    _vfwr_en="${_vfwr_rest%%"$_vfwr_tab"*}"
    _vfwr_rest="${_vfwr_rest#*"$_vfwr_tab"}"
    _vfwr_ro="${_vfwr_rest%%"$_vfwr_tab"*}"
    _vfwr_path="${_vfwr_rest#*"$_vfwr_tab"}"

    # Rule 1: Disabled repositories are never included
    [ "$_vfwr_en" = "true" ] || continue

    # Rule 2: Repository directory must physically exist on disk
    [ -n "$_vfwr_path" ] || continue
    case "$_vfwr_path" in
      /*) _vfwr_abs_path="$_vfwr_path" ;;
      *)  _vfwr_abs_path="$_vfwr_ws/$_vfwr_path" ;;
    esac
    [ -d "$_vfwr_abs_path" ] || continue

    # Rule 3: Exclude read-only repositories when includeReadonlyRepos is false
    if [ "$_vfwr_inc_ro" = "false" ] && [ "$_vfwr_ro" = "true" ]; then
      continue
    fi

    printf '%s\t%s\n' "$_vfwr_name" "$_vfwr_path"
  done
}

# ==============================================================================
# vscode_render_workspace_json
# ==============================================================================
# Deterministically builds a strict RFC 8259 `.code-workspace` JSON document
# (`"folders"` + `"settings"`) from a workspace root label, a tab-delimited
# filtered repository list, and a validated `"settings"` JSON object.
# Uses `vscode_json_escape` on every folder name and path (OWASP A03).
#
# @param $1 root_label       (string) - Display name for workspace root folder.
# @param $2 filtered_repos   (string) - Newline-separated `<name>\t<path>` rows (may be empty).
# @param $3 settings_json    (string) - Pre-validated JSON object for `"settings"`.
# @returns Complete formatted JSON document on stdout.
# @pure Strictly pure builder with zero filesystem I/O or global state reads.
# ==============================================================================
vscode_render_workspace_json() {
  _vrwj_root_label="$1"
  _vrwj_repos_tsv="$2"
  _vrwj_settings_json="$3"

  _vrwj_root_esc="$(vscode_json_escape "$_vrwj_root_label")"
  _vrwj_tab="$(printf '\t')"

  printf '{\n'
  printf '  "folders": [\n'
  printf '    {\n'
  printf '      "name": "%s (Workspace Root)",\n' "$_vrwj_root_esc"
  printf '      "path": "."\n'
  printf '    }'

  if [ -n "$_vrwj_repos_tsv" ]; then
    printf '%s\n' "$_vrwj_repos_tsv" | while IFS= read -r _vrwj_row || [ -n "$_vrwj_row" ]; do
      [ -n "$_vrwj_row" ] || continue
      _vrwj_rname="${_vrwj_row%%"$_vrwj_tab"*}"
      _vrwj_rpath="${_vrwj_row#*"$_vrwj_tab"}"
      [ -n "$_vrwj_rname" ] || continue
      _vrwj_rn_esc="$(vscode_json_escape "$_vrwj_rname")"
      _vrwj_rp_esc="$(vscode_json_escape "$_vrwj_rpath")"
      printf ',\n'
      printf '    {\n'
      printf '      "name": "%s",\n' "$_vrwj_rn_esc"
      printf '      "path": "%s"\n' "$_vrwj_rp_esc"
      printf '    }'
    done
  fi

  printf '\n  ],\n'
  # Indent the serialized settings object by 2 spaces under top-level "settings"
  printf '%s\n' "$_vrwj_settings_json" | awk '
    NR == 1 { print "  \"settings\": " $0; next }
    { print "  " $0 }
  '
  printf '}\n'
}

# ==============================================================================
# vscode_write_workspace_atomic
# ==============================================================================
# Persists rendered `.code-workspace` JSON atomically by staging into a temp
# file strictly inside `<ws_root>/.rnex/plugins/vscode/` and moving it into
# `<ws_root>/<filename>` only when content differs (`cmp -s`).
#
# Also maintains `.rnex/plugins/vscode/.managed_workspace` so renaming
# `codeWorkspace.name` cleans up the previously generated workspace file and
# updates `.gitignore` registration via `rnex_sdk_register_gitignore_entries`.
#
# @param $1 ws_root          (string) - Canonical workspace root directory.
# @param $2 target_filename  (string) - Validated `<name>.code-workspace` filename.
# @param $3 json_content     (string) - Rendered RFC 8259 JSON content.
# @returns 0 on success; 1 on validation, symlink guard, or I/O failure.
# @throws Emits error to stderr and returns 1 without corrupting target file.
# @sideEffects Writes `<ws_root>/<target_filename>`, state stamp, and `.gitignore`.
# ==============================================================================
vscode_write_workspace_atomic() {
  _vwwa_ws="$1"
  _vwwa_raw_fn="$2"
  _vwwa_content="$3"

  # Defense-in-depth OWASP A01/A03 validation before any filesystem write
  [ -n "$_vwwa_ws" ] && [ -d "$_vwwa_ws" ] || {
    _vscode_log_err "vscode plugin: target workspace directory missing '${_vwwa_ws}'."
    return 1
  }
  _vwwa_fn="$(vscode_normalize_workspace_filename "$_vwwa_raw_fn")" || {
    _vscode_log_err "vscode plugin: unsafe target filename '${_vwwa_raw_fn}' rejected."
    return 1
  }

  _vwwa_dest="$_vwwa_ws/$_vwwa_fn"
  _vwwa_scope="$_vwwa_ws/.rnex/plugins/$VSCODE_PLUGIN_ID"
  mkdir -p "$_vwwa_scope" "$_vwwa_ws/.rnex/tmp" || return 1

  _vwwa_lock="$_vwwa_ws/.rnex/tmp/vscode.lock"
  _vwwa_rc=0
  (
    _RNEX_LOCK_OWNER=""
    _vwwa_tmp=""
    _vwwa_stamp_tmp=""
    _vwwa_cleanup() {
      [ -n "${_vwwa_tmp:-}" ] && rm -f "$_vwwa_tmp" 2>/dev/null || true
      [ -n "${_vwwa_stamp_tmp:-}" ] && rm -f "$_vwwa_stamp_tmp" 2>/dev/null || true
      if command -v rnex_lock_release >/dev/null 2>&1; then
        rnex_lock_release "$_vwwa_lock"
      fi
    }
    trap '_vwwa_cleanup' EXIT
    trap '_vwwa_cleanup; exit 130' INT
    trap '_vwwa_cleanup; exit 143' TERM
    trap '_vwwa_cleanup; exit 129' HUP

    if command -v rnex_lock_acquire >/dev/null 2>&1; then
      rnex_lock_acquire "$_vwwa_lock" 30 || exit 1
    fi

    # OWASP A01 Symlink & Non-Regular Guard inside vscode.lock: never follow a symlink or clobber a directory at destination
    if [ -L "$_vwwa_dest" ]; then
      _vscode_log_err "vscode plugin: refusing to write through symlink at '${_vwwa_dest}'."
      exit 1
    fi
    if [ -e "$_vwwa_dest" ] && [ ! -f "$_vwwa_dest" ]; then
      _vscode_log_err "vscode plugin: refusing to overwrite non-regular file at '${_vwwa_dest}'."
      exit 1
    fi

    _vwwa_stamp="$_vwwa_scope/$VSCODE_MANAGED_STAMP_FILE"
    _vwwa_prev_to_clean=""
    if [ -f "$_vwwa_stamp" ]; then
      _vwwa_prev="$(cat "$_vwwa_stamp" 2>/dev/null || true)"
      if [ -n "$_vwwa_prev" ] && [ "$_vwwa_prev" != "$_vwwa_fn" ]; then
        if _vwwa_prev_safe="$(vscode_normalize_workspace_filename "$_vwwa_prev" 2>/dev/null)"; then
          _vwwa_prev_to_clean="$_vwwa_ws/$_vwwa_prev_safe"
        fi
      fi
    fi

    # Write rendered JSON to a unique temp staging file strictly inside .rnex/plugins/vscode/
    _vwwa_tmp="$(mktemp "$_vwwa_scope/.tmp.code-workspace.XXXXXX")" || exit 1
    printf '%s\n' "$_vwwa_content" > "$_vwwa_tmp" || exit 1

    _vwwa_existed=0
    [ -f "$_vwwa_dest" ] && _vwwa_existed=1

    if [ "$_vwwa_existed" -eq 1 ]; then
      if cmp -s "$_vwwa_tmp" "$_vwwa_dest"; then
        rm -f "$_vwwa_tmp"
        _vwwa_tmp=""
      else
        mv "$_vwwa_tmp" "$_vwwa_dest" || exit 1
        _vwwa_tmp=""
        _vscode_log_ok "Updated $_vwwa_fn"
      fi
    else
      mv "$_vwwa_tmp" "$_vwwa_dest" || exit 1
      _vwwa_tmp=""
      _vscode_log_ok "Created $_vwwa_fn (VS Code multi-root workspace)"
    fi

    # Update managed state stamp atomically, THEN clean up previously managed file on rename
    _vwwa_stamp_tmp="$(mktemp "$_vwwa_scope/.tmp.managed_workspace.XXXXXX")" || exit 1
    printf '%s\n' "$_vwwa_fn" > "$_vwwa_stamp_tmp" || exit 1
    mv "$_vwwa_stamp_tmp" "$_vwwa_stamp" || exit 1
    _vwwa_stamp_tmp=""
    if [ -n "$_vwwa_prev_to_clean" ] && [ -f "$_vwwa_prev_to_clean" ] && [ ! -L "$_vwwa_prev_to_clean" ]; then
      rm -f "$_vwwa_prev_to_clean"
    fi
  ) || _vwwa_rc=$?

  [ "$_vwwa_rc" -eq 0 ] || return "$_vwwa_rc"
  rnex_sdk_register_gitignore_entries "$_vwwa_ws" "$VSCODE_PLUGIN_ID" "$_vwwa_fn"
  return 0
}

# ==============================================================================
# vscode_cleanup_workspace
# ==============================================================================
# Cleans up the plugin-managed `.code-workspace` file recorded in
# `.rnex/plugins/vscode/.managed_workspace` and unregisters the plugin's
# managed `.gitignore` entries via `lib/sdk.sh`.
#
# @param $1 ws_root (string, optional) - Workspace root directory.
# @returns 0 on success.
# @sideEffects Removes managed `.code-workspace` file, stamp, and `.gitignore` entry.
# ==============================================================================
vscode_cleanup_workspace() {
  _vcw_ws="${1:-}"
  if [ -z "$_vcw_ws" ]; then
    _vcw_ws="$(rnex_sdk_get_workspace_root 2>/dev/null || true)"
  else
    _vcw_ws="$(rnex_sdk_get_workspace_root "$_vcw_ws" 2>/dev/null || printf '%s' "$_vcw_ws")"
  fi
  [ -n "$_vcw_ws" ] && [ -d "$_vcw_ws" ] || return 0

  _vcw_scope="$_vcw_ws/.rnex/plugins/$VSCODE_PLUGIN_ID"
  _vcw_stamp="$_vcw_scope/$VSCODE_MANAGED_STAMP_FILE"

  if [ -f "$_vcw_stamp" ]; then
    mkdir -p "$_vcw_ws/.rnex/tmp" 2>/dev/null || true
    _vcw_lock="$_vcw_ws/.rnex/tmp/vscode.lock"
    (
      _RNEX_LOCK_OWNER=""
      _vcw_cleanup() {
        if command -v rnex_lock_release >/dev/null 2>&1; then
          rnex_lock_release "$_vcw_lock"
        fi
      }
      trap '_vcw_cleanup' EXIT
      trap '_vcw_cleanup; exit 130' INT
      trap '_vcw_cleanup; exit 143' TERM
      trap '_vcw_cleanup; exit 129' HUP

      if command -v rnex_lock_acquire >/dev/null 2>&1; then
        rnex_lock_acquire "$_vcw_lock" 30 || exit 1
      fi

      if [ -f "$_vcw_stamp" ]; then
        _vcw_prev="$(cat "$_vcw_stamp" 2>/dev/null || true)"
        if [ -n "$_vcw_prev" ]; then
          if _vcw_prev_safe="$(vscode_normalize_workspace_filename "$_vcw_prev" 2>/dev/null)"; then
            if [ -f "$_vcw_ws/$_vcw_prev_safe" ] && [ ! -L "$_vcw_ws/$_vcw_prev_safe" ]; then
              rm -f "$_vcw_ws/$_vcw_prev_safe"
              _vscode_log_ok "Removed $_vcw_prev_safe"
            fi
          fi
        fi
        rm -f "$_vcw_stamp"
      fi
    ) || true
  fi

  rnex_sdk_unregister_gitignore_entries "$_vcw_ws" "$VSCODE_PLUGIN_ID" || true
  return 0
}

# ==============================================================================
# vscode_reconcile_workspace
# ==============================================================================
# End-to-end Template Method orchestrator invoked by VS Code plugin lifecycle
# hooks (`on_init`, `on_sync`, `on_clone`, `on_repo_add`, `on_repo_remove`).
#
# Steps:
#   1. Load and validate `plugins.vscode.codeWorkspace` config (Fail-Fast).
#   2. If the `vscode` plugin is disabled, clean up managed state.
#   3. Filter enabled, physically existing member repos respecting `includeReadonlyRepos`.
#   4. Render deterministic RFC 8259 JSON workspace document.
#   5. Atomically persist `<name>.code-workspace` and update `.gitignore`.
#
# @param $1 ws_root (string, optional) - Workspace root directory.
# @returns 0 on success; 1 on config validation or atomic write failure.
# @sideEffects Updates `<name>.code-workspace`, `.rnex/plugins/vscode/`, and `.gitignore`.
# ==============================================================================
vscode_reconcile_workspace() {
  _vrw_ws="${1:-}"

  # Step 1: Fail-Fast configuration loading & schema validation
  vscode_load_config "$_vrw_ws" || return 1

  # Step 2: Respect plugin enablement
  if ! rnex_sdk_plugin_is_enabled "$VSCODE_CFG_WS_ROOT" "$VSCODE_PLUGIN_ID"; then
    vscode_cleanup_workspace "$VSCODE_CFG_WS_ROOT"
    return 0
  fi

  # Step 3: Filter member repositories according to enabled & includeReadonlyRepos rules
  _vrw_repos="$(vscode_filter_workspace_repos "$VSCODE_CFG_WS_ROOT" "$VSCODE_CFG_INCLUDE_READONLY")" || return 1

  # Step 4: Deterministically render RFC 8259 JSON document
  _vrw_root_label="$(basename "$VSCODE_CFG_WS_ROOT")"
  _vrw_json="$(vscode_render_workspace_json "$_vrw_root_label" "$_vrw_repos" "$VSCODE_CFG_SETTINGS_JSON")" || return 1

  # Step 5: Atomically stage under .rnex/plugins/vscode/ and move to workspace root
  vscode_write_workspace_atomic "$VSCODE_CFG_WS_ROOT" "$VSCODE_CFG_FILENAME" "$_vrw_json"
}
