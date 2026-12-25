#!/bin/sh
# shellcheck shell=sh
# ============================================================================
# lib/commands/sync.sh — Workspace reconciliation and compilation
# ============================================================================

_cmd_sync_locked() {
  _RNEX_SYNC_LOCK_HELD=1
  export _RNEX_SYNC_LOCK_HELD

  _sync_validation_failed=0
  if command -v validate_workspace_config >/dev/null 2>&1; then
    validate_workspace_config || _sync_validation_failed=1
  fi
  if command -v validate_configured_plugins >/dev/null 2>&1; then
    validate_configured_plugins || _sync_validation_failed=1
  fi
  [ "$_sync_validation_failed" -eq 0 ] || return 1

  ensure_repos_dir

  [ "$_sync_quiet" -eq 0 ] && log_info "Reconciling Repo Nexus workspace at $NEXUS_DIR..."

  sync_plugins || return 1
  reconcile_gitignore "$NEXUS_DIR" || return 1
  reconcile_ai_instructions_files "$NEXUS_DIR" || return 1
  _write_auto_sync_script "$NEXUS_DIR" || return 1
  sync_skills || return 1
  build_ai_instructions "$NEXUS_DIR" || return 1

  if git -C "$NEXUS_DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    hooks_sync_all "$NEXUS_DIR" || return 1
    if [ "$_sync_quiet" -eq 0 ]; then
      _synced_hooks="$(yaml_get_git_hooks 2>/dev/null || true)"
      if [ -n "$_synced_hooks" ]; then
        log_ok "Synchronized Git hook wrappers in $(hooks_get_dir "$NEXUS_DIR" 2>/dev/null || echo ".git/hooks")"
      fi
    fi
  fi

  _prune_args=""
  [ "$_sync_no_prune" -eq 1 ] && _prune_args="--no-prune" || _prune_args="--prune"
  [ "$_sync_prune_force" -eq 1 ] && _prune_args="$_prune_args --force"
  # shellcheck disable=SC2086
  prune_unlisted_repos "$REPOS_DIR" $_prune_args || return 1

  yaml_list_repos | while read -r _name; do
    [ -n "$_name" ] || continue
    if yaml_repo_enabled "$_name"; then
      _rdir="$(resolve_repo_path "$_name")"
      [ -d "$_rdir" ] || log_warn "Member repo '$_name' is missing on disk. Run: rnex clone"
    fi
  done

  update_sync_stamp "$NEXUS_DIR" || return 1

  if [ "$_sync_quiet" -eq 0 ]; then
    log_ok "Sync complete — workspace, plugins, skills, and member repositories reconciled"
  fi
}

# Primary workspace reconciliation command.
# Usage: rnex sync [-y|--yes] [-q|--quiet] [--prune|--no-prune] [--force]
cmd_sync() {
  _old_sync_quiet="${_sync_quiet:-0}"
  _sync_auto_yes=0
  _sync_quiet=0
  _sync_no_prune="${_RNEX_NO_PRUNE:-0}"
  _sync_prune_force="${_RNEX_PRUNE_FORCE:-0}"

  while [ $# -gt 0 ]; do
    case "$1" in
      -y|--yes)   _sync_auto_yes=1 ;;
      -q|--quiet) _sync_quiet=1 ;;
      --no-prune) _sync_no_prune=1 ;;
      --prune)    _sync_no_prune=0 ;;
      --force)    _sync_prune_force=1 ;;
      -*)         die "Unknown option for sync: $1" ;;
      *)          die "Unexpected argument for sync: $1" ;;
    esac
    shift
  done

  export _sync_auto_yes

  require_workspace

  _cs_rc=0
  case "$-" in *e*) _cs_had_e=1 ;; *) _cs_had_e=0 ;; esac
  set +e
  if [ "${_RNEX_SYNC_LOCK_HELD:-0}" = "1" ] || ! command -v rnex_with_lock >/dev/null 2>&1; then
    ( set -e; _cmd_sync_locked )
    _cs_rc=$?
  else
    rnex_with_lock "$NEXUS_DIR/.rnex/tmp/sync.lock" 30 -- _cmd_sync_locked
    _cs_rc=$?
  fi
  [ "$_cs_had_e" -eq 1 ] && set -e
  _sync_quiet="$_old_sync_quiet"
  return "$_cs_rc"
}
