#!/bin/sh
# shellcheck shell=sh
# ============================================================================
# lib/commands/sync.sh — Workspace reconciliation and compilation
# ============================================================================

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

# Primary workspace reconciliation command:
# Reconciles .gitignore / .ignore routing, AGENTS.md / provider instruction files,
# core skills, AI instruction compilation, active plugins, Git hooks, and member
# repositories.
# Usage:
#   rnex sync [-y|--yes] [-q|--quiet] [--prune|--no-prune] [--force]
cmd_sync() {
  _old_sync_quiet="${_sync_quiet:-0}"
  _sync_auto_yes=0
  _sync_quiet=0
  _sync_no_prune="${_RNEX_NO_PRUNE:-0}"
  _sync_prune_force="${_RNEX_PRUNE_FORCE:-0}"

  while [ $# -gt 0 ]; do
    case "$1" in
      -y|--yes)     _sync_auto_yes=1 ;;
      -q|--quiet)   _sync_quiet=1 ;;
      --no-prune)   _sync_no_prune=1 ;;
      --prune)      _sync_no_prune=0 ;;
      --force)      _sync_prune_force=1 ;;
      -*)           die "Unknown option for sync: $1" ;;
      *)            die "Unexpected argument for sync: $1" ;;
    esac
    shift
  done

  export _sync_auto_yes

  require_workspace

  _cs_rc=0
  case "$-" in
    *e*) _cs_had_e=1 ;;
    *)   _cs_had_e=0 ;;
  esac
  set +e
  (
    set -e
    _RNEX_LOCK_OWNER=""
    _sync_lock=""
    _sync_cleanup() {
      if [ -n "${_sync_lock:-}" ] && command -v rnex_lock_release >/dev/null 2>&1; then
        rnex_lock_release "$_sync_lock"
      fi
    }
    trap '_sync_cleanup' EXIT
    trap '_sync_cleanup; exit 130' INT
    trap '_sync_cleanup; exit 143' TERM
    trap '_sync_cleanup; exit 129' HUP

    if [ "${_RNEX_SYNC_LOCK_HELD:-0}" != "1" ] && command -v rnex_lock_acquire >/dev/null 2>&1; then
      _sync_lock="$NEXUS_DIR/.rnex/tmp/sync.lock"
      rnex_lock_acquire "$_sync_lock" 30 || exit 1
      _RNEX_SYNC_LOCK_HELD=1
      export _RNEX_SYNC_LOCK_HELD
    fi

    # Step 0: Validate configuration schema, deprecated keys, and declared plugins (Fail-Fast)
    _sync_validation_failed=0
    if command -v validate_workspace_config >/dev/null 2>&1; then
      validate_workspace_config || _sync_validation_failed=1
    fi
    if command -v validate_configured_plugins >/dev/null 2>&1; then
      validate_configured_plugins || _sync_validation_failed=1
    fi
    if [ "$_sync_validation_failed" -ne 0 ]; then
      exit 1
    fi

    ensure_repos_dir

    [ "$_sync_quiet" -eq 0 ] && log_info "Reconciling Repo Nexus workspace at $NEXUS_DIR..."

    # --------------------------------------------------------------------------
    # Step 1: Reconcile plugins first so disabled plugins clean up and enabled
    #         plugins project their assets before AI instructions compilation
    # --------------------------------------------------------------------------
    sync_plugins || exit 1

    # --------------------------------------------------------------------------
    # Step 2: Reconcile routing, skills, AI instructions, Git hooks, and repos
    # --------------------------------------------------------------------------
    # 2.1. Ensure .gitignore ignores repos/, local configs; ensure .ignore has !repos/*
    reconcile_gitignore "$NEXUS_DIR" || exit 1

    # 2.2. Reconcile universal workspace instructions in AGENTS.md (permanent main context file)
    # and all existing permanent provider instructions files
    reconcile_ai_instructions_files "$NEXUS_DIR" || exit 1

    # 2.3. Generate auto-sync script (hardcoded harness)
    _write_auto_sync_script "$NEXUS_DIR" || exit 1

    # 2.4. Sync core agentic skills into .rnex/skills/ and write rnex-env.sh
    sync_skills || exit 1

    # 2.5. Compile .rnex/ai-instructions.md
    build_ai_instructions "$NEXUS_DIR" || exit 1

    # 2.6. Reconcile Git hooks
    if git -C "$NEXUS_DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
      hooks_sync_all "$NEXUS_DIR" || exit 1
      if [ "$_sync_quiet" -eq 0 ]; then
        _synced_hooks="$(yaml_get_git_hooks 2>/dev/null || true)"
        if [ -n "$_synced_hooks" ]; then
          log_ok "Synchronized Git hook wrappers in $(hooks_get_dir "$NEXUS_DIR" 2>/dev/null || echo ".git/hooks")"
        fi
      fi
    fi

    # 2.7. Reconcile member repos (<reposDir> unlisted pruning & missing clone checks)
    _prune_args=""
    [ "$_sync_no_prune" -eq 1 ] && _prune_args="--no-prune" || _prune_args="--prune"
    [ "$_sync_prune_force" -eq 1 ] && _prune_args="$_prune_args --force"
    # shellcheck disable=SC2086
    prune_unlisted_repos "$REPOS_DIR" $_prune_args || exit 1
    yaml_list_repos | while read -r _name; do
      [ -n "$_name" ] || continue
      if yaml_repo_enabled "$_name"; then
        _rdir="$(resolve_repo_path "$_name")"
        if [ ! -d "$_rdir" ]; then
          log_warn "Member repo '$_name' is missing on disk. Run: rnex clone"
        fi
      fi
    done

    # --------------------------------------------------------------------------
    # Step 3: Update sync stamp last, only after all reconciliation succeeds
    # --------------------------------------------------------------------------
    update_sync_stamp "$NEXUS_DIR" || exit 1

    if [ "$_sync_quiet" -eq 0 ]; then
      log_ok "Sync complete — workspace, plugins, skills, and member repositories reconciled"
    fi
  )
  _cs_rc=$?
  [ "$_cs_had_e" -eq 1 ] && set -e
  _sync_quiet="$_old_sync_quiet"
  return "$_cs_rc"
}
