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
    _curr="$(dirname "$_curr")"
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
    _yaml="$(basename -- "$CUSTOM_CONFIG")"
  elif [ -n "$WORKSPACE_YAML" ]; then
    _yaml="$(basename -- "$WORKSPACE_YAML")"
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
      _tfw_ws="$(cd -P -- "$(dirname -- "$_tfw_cfg")" 2>/dev/null && pwd -P)"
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

# ----------------------------------------------------------------------------
# rnex_has_symlink_component
# Summary: Walks every path segment of a relative path under <root> and
#          returns 0 if ANY existing segment (intermediate dir or leaf) is a
#          symlink, or if the relative path is empty/absolute/contains '..'.
#          Returns 1 when the path is clean (contains no symlink components).
# @param $1: root - Base directory path.
# @param $2: rel_path - Relative path beneath <root>.
# @returns: 0 if a symlink or unsafe path is detected; 1 if clean.
# @pure (Read-only filesystem inspection)
# ----------------------------------------------------------------------------
rnex_has_symlink_component() {
  _rhsc_root="${1:-}"
  _rhsc_rel="${2:-}"
  [ -n "$_rhsc_root" ] && [ -d "$_rhsc_root" ] || return 0
  [ -n "$_rhsc_rel" ] || return 0
  case "$_rhsc_rel" in
    /*) return 0 ;;
  esac
  case "/$_rhsc_rel/" in
    */../*) return 0 ;;
  esac

  _rhsc_clean="$(clean_rel_subpath "$_rhsc_rel")"
  [ -n "$_rhsc_clean" ] || return 0

  _rhsc_cur="$(strip_trailing_slashes "$_rhsc_root")"
  _rhsc_rem="$_rhsc_clean"
  while [ -n "$_rhsc_rem" ]; do
    case "$_rhsc_rem" in
      */*)
        _rhsc_seg="${_rhsc_rem%%/*}"
        _rhsc_rem="${_rhsc_rem#*/}"
        ;;
      *)
        _rhsc_seg="$_rhsc_rem"
        _rhsc_rem=""
        ;;
    esac
    [ -n "$_rhsc_seg" ] && [ "$_rhsc_seg" != "." ] || continue
    [ "$_rhsc_seg" != ".." ] || return 0
    if [ "$_rhsc_cur" = "/" ]; then
      _rhsc_cur="/$_rhsc_seg"
    else
      _rhsc_cur="$_rhsc_cur/$_rhsc_seg"
    fi
    if [ -L "$_rhsc_cur" ]; then
      return 0
    fi
  done
  return 1
}

# ----------------------------------------------------------------------------
# rnex_is_path_within_root
# Summary: Verifies that <candidate> (relative to <root> or absolute) resolves
#          canonically within <root>, rejecting '..' segments and symlinks
#          that escape <root> (including symlinks to non-existent external files).
# @param $1: candidate - Path to validate.
# @param $2: root - Canonical containment root directory.
# @param $3: allow_equal - Optional "1" to permit candidate == root (default 0).
# @returns: 0 if contained within <root>; 1 otherwise.
# @pure (Read-only filesystem inspection)
# ----------------------------------------------------------------------------
rnex_is_path_within_root() {
  _riw_cand="${1:-}"
  _riw_root="${2:-}"
  _riw_allow_eq="${3:-0}"
  [ -n "$_riw_cand" ] && [ -n "$_riw_root" ] || return 1

  case "/$_riw_cand/" in
    */../*) return 1 ;;
  esac

  _riw_root_canon="$(cd -P -- "$_riw_root" 2>/dev/null && pwd -P)" || return 1
  case "$_riw_cand" in
    /*) _riw_abs="$_riw_cand" ;;
    *)
      if [ "$_riw_root_canon" = "/" ]; then
        _riw_abs="/$_riw_cand"
      else
        _riw_abs="$_riw_root_canon/$_riw_cand"
      fi
      ;;
  esac
  _riw_abs="$(strip_trailing_slashes "$_riw_abs")"
  [ -n "$_riw_abs" ] || return 1

  # Walk up to longest existing directory ancestor; fail closed on non-dir symlinks
  _riw_probe="$_riw_abs"
  _riw_tail=""
  while [ ! -d "$_riw_probe" ]; do
    [ ! -L "$_riw_probe" ] || return 1
    _riw_b="$(basename -- "$_riw_probe")"
    _riw_p="$(dirname -- "$_riw_probe")"
    [ "$_riw_p" != "$_riw_probe" ] || return 1
    if [ "$_riw_b" != "." ]; then
      _riw_tail="${_riw_b}${_riw_tail:+/$_riw_tail}"
    fi
    _riw_probe="$_riw_p"
  done
  _riw_anc_canon="$(cd -P -- "$_riw_probe" 2>/dev/null && pwd -P)" || return 1
  if [ "$_riw_anc_canon" = "/" ]; then
    _riw_resolved="/${_riw_tail}"
  else
    _riw_resolved="${_riw_anc_canon}${_riw_tail:+/$_riw_tail}"
  fi
  _riw_resolved="$(strip_trailing_slashes "$_riw_resolved")"

  if [ "$_riw_allow_eq" -eq 1 ] && [ "$_riw_resolved" = "$_riw_root_canon" ]; then
    return 0
  fi
  if [ "$_riw_root_canon" = "/" ]; then
    case "$_riw_resolved" in
      /?*) return 0 ;;
      *)   return 1 ;;
    esac
  fi
  case "$_riw_resolved" in
    "$_riw_root_canon"/?*) return 0 ;;
    *) return 1 ;;
  esac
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
    _cas_cfg_base="$(basename -- "$CUSTOM_CONFIG")"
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
