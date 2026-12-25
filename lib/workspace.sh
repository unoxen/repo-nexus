#!/bin/sh
# shellcheck shell=sh
# ============================================================================
# File: lib/workspace.sh
# Architectural Layer: Core Workspace Management
# Single Responsibility: Workspace root discovery, configuration context
# initialization, sync stamp checksum verification, and auto-reconciliation.
# ============================================================================

RNEX_CONFIG_FILE="rnex.yaml"
RNEX_LOCAL_CONFIG_FILE=".local.rnex.yaml"

# ----------------------------------------------------------------------------
# find_workspace_dir
# Summary: Searches upwards from the current working directory to the
#          filesystem root for rnex.yaml or .rnex.yaml.
# @returns: Absolute path of workspace root on stdout, or returns 1 if absent.
# @pure (Read-only filesystem traversal)
# ----------------------------------------------------------------------------
find_workspace_dir() {
  _curr="$(pwd -P 2>/dev/null || pwd)"
  while [ -n "$_curr" ] && [ "$_curr" != "/" ]; do
    if [ -f "$_curr/$RNEX_CONFIG_FILE" ] || [ -f "$_curr/.rnex.yaml" ]; then
      printf '%s' "$_curr"
      return 0
    fi
    _curr="${_curr%/*}"
    [ -n "$_curr" ] || _curr="/"
  done
  if [ -f "/$RNEX_CONFIG_FILE" ] || [ -f "/.rnex.yaml" ]; then
    printf '/'
    return 0
  fi
  return 1
}

# ----------------------------------------------------------------------------
# get_config_sum
# Summary: Computes a combined POSIX cksum digest of rnex.yaml and
#          .local.rnex.yaml to detect configuration drift.
# @param $1: ws_dir - Optional workspace directory (defaults to NEXUS_DIR).
# @returns: Checksum string on stdout.
# @pure
# ----------------------------------------------------------------------------
get_config_sum() {
  _dir="${1:-${NEXUS_DIR:-.}}"
  _yaml="rnex.yaml"
  if [ -n "$CUSTOM_CONFIG" ]; then
    _yaml="${CUSTOM_CONFIG##*/}"
  elif [ -n "$WORKSPACE_YAML" ]; then
    _yaml="${WORKSPACE_YAML##*/}"
  elif [ ! -f "$_dir/rnex.yaml" ] && [ -f "$_dir/.rnex.yaml" ]; then
    _yaml=".rnex.yaml"
  fi
  ( cd "$_dir" 2>/dev/null && cksum "$_yaml" .local.rnex.yaml 2>/dev/null | cksum | awk '{print $1, $2}' )
}

# ----------------------------------------------------------------------------
# update_sync_stamp
# Summary: Updates .rnex/sync_stamp with the current configuration checksum
#          and ensures sync_stamp is listed in .rnex/.gitignore.
# @param $1: ws_dir - Optional workspace directory (defaults to NEXUS_DIR).
# @returns: 0 on success.
# @sideEffects: Writes .rnex/sync_stamp and .rnex/.gitignore.
# ----------------------------------------------------------------------------
update_sync_stamp() {
  _dir="${1:-${NEXUS_DIR:-.}}"
  mkdir -p "$_dir/.rnex"
  if [ ! -f "$_dir/.rnex/.gitignore" ]; then
    printf "sync_stamp\n" > "$_dir/.rnex/.gitignore"
  elif ! grep -q "^sync_stamp" "$_dir/.rnex/.gitignore" 2>/dev/null; then
    printf "sync_stamp\n" >> "$_dir/.rnex/.gitignore"
  fi
  _csum="$(get_config_sum "$_dir")"
  if command -v rnex_mktemp_in >/dev/null 2>&1; then
    _st_tmp="$(rnex_mktemp_in "$_dir/.rnex" ".sync_stamp")" && {
      printf '%s\n' "$_csum" > "$_st_tmp" && rnex_atomic_write_file "$_dir/.rnex/sync_stamp" "$_st_tmp"
      return $?
    }
  fi
  printf '%s\n' "$_csum" > "$_dir/.rnex/sync_stamp"
}

# ----------------------------------------------------------------------------
# try_find_workspace
# Summary: Non-fatally resolves the active workspace root directory from
#          NEXUS_DIR, CUSTOM_CONFIG, current directory, or parent traversal.
# @returns: Canonical workspace root path on stdout and 0 if found; 1 otherwise.
# @pure (Read-only filesystem inspection)
# ----------------------------------------------------------------------------
try_find_workspace() {
  _tfw_ws=""
  if [ -n "${CUSTOM_CONFIG:-}" ]; then
    _tfw_cfg="$(resolve_path "$CUSTOM_CONFIG" 2>/dev/null || true)"
    if [ -f "$_tfw_cfg" ]; then
      _tfw_cfg_dir="${_tfw_cfg%/*}"
      [ -n "$_tfw_cfg_dir" ] || _tfw_cfg_dir="/"
      _tfw_ws="$(cd -P -- "$_tfw_cfg_dir" 2>/dev/null && pwd -P)"
    fi
  elif [ -n "${NEXUS_DIR:-}" ]; then
    _tfw_ws="$NEXUS_DIR"
  elif [ -f "$RNEX_CONFIG_FILE" ] || [ -f ".rnex.yaml" ]; then
    _tfw_ws="$(pwd -P 2>/dev/null || pwd)"
  else
    _tfw_ws="$(find_workspace_dir 2>/dev/null || true)"
  fi
  [ -n "$_tfw_ws" ] || return 1
  _tfw_ws="$(cd "$_tfw_ws" 2>/dev/null && pwd -P)" || return 1
  if [ -n "${CUSTOM_CONFIG:-}" ]; then
    _tfw_cfg_check="$(resolve_path "$CUSTOM_CONFIG" 2>/dev/null || true)"
    [ -f "$_tfw_cfg_check" ] || return 1
  elif [ ! -f "$_tfw_ws/$RNEX_CONFIG_FILE" ] && [ ! -f "$_tfw_ws/.rnex.yaml" ]; then
    return 1
  fi
  printf '%s' "$_tfw_ws"
  return 0
}

# Write the standalone .rnex/bin/rnex-auto-sync.sh helper used by hooks and subshells
# to rapidly verify workspace stamp checksum and trigger rnex sync on config changes.
_write_auto_sync_script() {
  _dir="${1:-$NEXUS_DIR}"
  _bin_dir="$_dir/.rnex/bin"
  mkdir -p "$_bin_dir"
  _script="$_bin_dir/rnex-auto-sync.sh"
  _was_bin_esc=""
  if [ -n "${RNEX_BIN_PATH:-}" ]; then
    _was_bin_esc="$(printf '%s' "$RNEX_BIN_PATH" | sed "s/'/'\\\\''/g")"
  fi
  _was_tmp="$(rnex_mktemp_in "$_bin_dir" ".rnex_autosync")" || return 1
  cat > "$_was_tmp" <<EOF
#!/bin/sh
set -e
_ws="\$(cd "\$(dirname "\$0")/../.." 2>/dev/null && pwd -P)"
_cfg=""
if [ -f "\$_ws/rnex.yaml" ]; then
  _cfg="rnex.yaml"
elif [ -f "\$_ws/.rnex.yaml" ]; then
  _cfg=".rnex.yaml"
else
  exit 0
fi

_stamp="\$_ws/.rnex/sync_stamp"
[ -f "\$_stamp" ] || exit 0
_cur_sum="\$(cd "\$_ws" 2>/dev/null && cksum "\$_cfg" .local.rnex.yaml 2>/dev/null | cksum | awk '{print \$1, \$2}')"
_saved_sum="\$(cat "\$_stamp" 2>/dev/null || true)"
_rnex_installed_bin='${_was_bin_esc}'

if [ "\$_cur_sum" != "\$_saved_sum" ]; then
  if [ -n "\$_rnex_installed_bin" ] && [ -x "\$_rnex_installed_bin" ]; then
    "\$_rnex_installed_bin" --ignore-hooks --config "\$_ws/\$_cfg" sync --no-prune -y --quiet
  elif command -v rnex >/dev/null 2>&1; then
    (cd "\$_ws" && rnex --ignore-hooks sync --no-prune -y --quiet)
  fi
fi
EOF
  chmod +x "$_was_tmp"
  _was_rc=0
  rnex_atomic_write_file "$_script" "$_was_tmp" 0755 || _was_rc=$?
  rm -f "$_was_tmp"
  return "$_was_rc"
}

# ----------------------------------------------------------------------------
# check_auto_sync
# Summary: Compares the current configuration checksum against .rnex/sync_stamp
#          and triggers a silent, non-pruning reconciliation if stale.
#          Skips custom non-default --config files and uninitialized workspaces
#          (no .rnex/sync_stamp) so read-like commands never mutate untrusted
#          checkouts or prune member repos.
# @returns: 0 on success.
# @sideEffects: May invoke cmd_sync if configuration checksum changed.
# ----------------------------------------------------------------------------
check_auto_sync() {
  if [ -n "${CUSTOM_CONFIG:-}" ]; then
    _cas_cfg_base="${CUSTOM_CONFIG##*/}"
    case "$_cas_cfg_base" in
      "$RNEX_CONFIG_FILE"|".rnex.yaml") ;;
      *) return 0 ;;
    esac
  fi
  _ws="$(try_find_workspace 2>/dev/null || true)"
  [ -n "$_ws" ] || return 0
  _stamp="$_ws/.rnex/sync_stamp"
  # Only auto-reconcile workspaces already initialized/synced by the user
  [ -f "$_stamp" ] || return 0
  if [ "$(get_config_sum "$_ws")" != "$(cat "$_stamp" 2>/dev/null)" ]; then
    if ! command -v cmd_sync >/dev/null 2>&1 && [ -n "${RNEX_LIB_DIR:-}" ] && [ -f "$RNEX_LIB_DIR/commands/sync.sh" ]; then
      # shellcheck source=/dev/null
      . "$RNEX_LIB_DIR/commands/sync.sh"
    fi
    _prev_ignore="${RNEX_IGNORE_HOOKS:-0}"
    _prev_no_prune="${_RNEX_NO_PRUNE:-0}"
    RNEX_IGNORE_HOOKS=1
    _RNEX_NO_PRUNE=1
    export RNEX_IGNORE_HOOKS _RNEX_NO_PRUNE
    _cas_rc=0
    if cmd_sync -y --quiet; then
      if command -v run_internal_plugin_hooks >/dev/null 2>&1; then
        _sync_quiet=1 run_internal_plugin_hooks "after_sync"
      fi
    else
      _cas_rc=$?
    fi
    RNEX_IGNORE_HOOKS="$_prev_ignore"
    _RNEX_NO_PRUNE="$_prev_no_prune"
    export RNEX_IGNORE_HOOKS _RNEX_NO_PRUNE
    return "$_cas_rc"
  fi
}

auto_sync_if_needed() {
  check_auto_sync "$@"
}

# ----------------------------------------------------------------------------
# require_workspace
# Summary: Resolves and validates the active Repo Nexus workspace root and
#          exports NEXUS_DIR, RNEX_ROOT, WORKSPACE_YAML, and REPOS_DIR.
# @throws: Terminates with exit status 1 if no workspace configuration exists.
# @sideEffects: Exports workspace environment variables.
# ----------------------------------------------------------------------------
require_workspace() {
  if [ -n "$CUSTOM_CONFIG" ]; then
    _cfg_path="$(resolve_path "$CUSTOM_CONFIG")"
    if [ ! -f "$_cfg_path" ]; then
      die "Specified config file does not exist: $_cfg_path"
    fi
    NEXUS_DIR="$(cd -P "$(dirname "$_cfg_path")" 2>/dev/null && pwd -P)"
    RNEX_ROOT="$NEXUS_DIR"
    WORKSPACE_YAML="$_cfg_path"
    export NEXUS_DIR RNEX_ROOT WORKSPACE_YAML
    _init_local_yaml
    _load_repos_dir
    if [ "${_sync_quiet:-0}" -eq 0 ]; then
      log_info "Using workspace at ${_BOLD}$NEXUS_DIR${_NC} ${_DIM}(via config: $WORKSPACE_YAML)${_NC}"
    fi
    return 0
  fi

  _found_dir="$(find_workspace_dir || true)"
  if [ -z "$_found_dir" ]; then
    log_err "No '$RNEX_CONFIG_FILE' found in current directory ($PWD) or parent directories."
    log_dim "To initialize a new Repo Nexus workspace here, run:"
    log_dim "  rnex init"
    log_dim "Or specify a workspace config file directly:"
    log_dim "  rnex --config /path/to/$RNEX_CONFIG_FILE <command>"
    log_dim "Or change directory to an existing workspace:"
    log_dim "  cd /path/to/workspace"
    exit 1
  fi

  NEXUS_DIR="$_found_dir"
  RNEX_ROOT="$NEXUS_DIR"
  if [ -f "$NEXUS_DIR/$RNEX_CONFIG_FILE" ]; then
    WORKSPACE_YAML="$NEXUS_DIR/$RNEX_CONFIG_FILE"
  elif [ -f "$NEXUS_DIR/.rnex.yaml" ]; then
    WORKSPACE_YAML="$NEXUS_DIR/.rnex.yaml"
  else
    WORKSPACE_YAML="$NEXUS_DIR/$RNEX_CONFIG_FILE"
  fi
  export NEXUS_DIR RNEX_ROOT WORKSPACE_YAML
  _init_local_yaml
  _load_repos_dir

  if [ "${_sync_quiet:-0}" -eq 0 ]; then
    log_info "Using workspace at ${_BOLD}$NEXUS_DIR${_NC} ${_DIM}($(basename "$WORKSPACE_YAML") found)${_NC}"
  fi
  return 0
}

_init_local_yaml() {
  WORKSPACE_LOCAL_YAML="$NEXUS_DIR/$RNEX_LOCAL_CONFIG_FILE"
}

_load_repos_dir() {
  REPOS_DIR_REL="$(yaml_get_repos_dir)"
  REPOS_DIR="$(get_repos_root)"
  export REPOS_DIR_REL REPOS_DIR
}
