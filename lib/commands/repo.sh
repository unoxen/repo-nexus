#!/bin/sh
# shellcheck shell=sh
# ============================================================================
# lib/commands/repo.sh — Member repository management commands
# ============================================================================

_repo_export_first_name() {
  for _arg in "$@"; do
    case "$_arg" in
      -*) ;;
      *) export RNEX_REPO_NAME="$_arg"; return 0 ;;
    esac
  done
}

_repo_dispatch_hooked() {
  _rdh_stage="$1"; _rdh_fn="$2"; shift 2
  run_hook "before_${_rdh_stage}" "$@" || return $?
  "$_rdh_fn" "$@"
  _rdh_rc=$?
  if [ "$_rdh_rc" -eq 0 ]; then
    run_hook "after_${_rdh_stage}" "$@"
    run_internal_plugin_hooks "after_sync" "$@"
  fi
  return "$_rdh_rc"
}

# Main dispatcher for 'rnex repo <subcommand>' operations.
cmd_repo() {
  [ $# -gt 0 ] || die "Usage: rnex repo <add|remove|set|clone|status|exec|list> [arguments...]"
  _subcmd="$1"
  shift
  case "$_subcmd" in
    add)
      _repo_add_cloned=0
      run_hook "before_repo_add" "$@" || return $?
      cmd_repo_add "$@"
      _rc=$?
      if [ "$_rc" -eq 0 ]; then
        run_hook "after_repo_add" "$@"
        [ "${_repo_add_cloned:-0}" -eq 1 ] && run_hook "after_clone" "$@"
        run_internal_plugin_hooks "after_sync" "$@"
      fi
      return "$_rc"
      ;;
    remove|rm)
      _repo_export_first_name "$@"
      _repo_dispatch_hooked "repo_remove" cmd_repo_remove "$@"
      ;;
    set)
      _repo_export_first_name "$@"
      _repo_dispatch_hooked "repo_set" cmd_repo_set "$@"
      ;;
    clone)
      [ $# -gt 0 ] && export RNEX_REPO_NAME="$1"
      _repo_dispatch_hooked "clone" cmd_repo_clone "$@"
      ;;
    status)         cmd_repo_status "$@" ;;
    exec)
      run_hook "before_exec" "$@" || return $?
      _rc=0
      cmd_repo_exec "$@" || _rc=$?
      run_hook "after_exec" "$@"
      return "$_rc"
      ;;
    list|ls)        cmd_list "$@" ;;
    help|-h|--help) cmd_repo_help ;;
    *)              die "Unknown repo subcommand: $_subcmd (try 'rnex repo help')" ;;
  esac
}

cmd_repo_help() {
  cat <<EOF
Usage: rnex repo <subcommand> [arguments...]

Subcommands:
  add <url> [--name <name>] [--branch <branch>] [--local] [--disabled] [--readonly]
                      Add and optionally clone a member repository
  remove <name> [--purge] [-y|--yes] [--force]
                      Remove a repository from configuration and delete its directory from disk
  set <name> [--enable|--disable] [--readonly|--readwrite] [--global|--local]
                      Update repository configuration flags (default: --local)
  clone <name>        Clone a single member repository
  status <name>       Show detailed status and git status for a repository
  exec <name> <cmd...>
                      Execute a shell command inside repos/<name>
  list                List all member repositories with clone state and branch

EOF
}

_refresh_workspace_repo_views() {
  build_ai_instructions "$NEXUS_DIR"
  update_sync_stamp "$NEXUS_DIR"
}

_repo_write_fields() {
  _rwf_setter="$1"; _rwf_name="$2"; _rwf_url="$3"
  _rwf_branch="$4"; _rwf_ro="$5"; _rwf_en="$6"
  "$_rwf_setter" "$_rwf_name" "url" "$_rwf_url"
  [ -n "$_rwf_branch" ] && "$_rwf_setter" "$_rwf_name" "branch" "$_rwf_branch"
  [ "$_rwf_ro" = "true" ] && "$_rwf_setter" "$_rwf_name" "readonly" "true"
  [ "$_rwf_en" = "false" ] && "$_rwf_setter" "$_rwf_name" "enabled" "false"
  return 0
}

_repo_clone_one() {
  _rco_name="$1"; _rco_url="$2"; _rco_dest="$3"; _rco_branch="${4:-}"
  if [ -e "$_rco_dest/.git" ]; then
    log_ok "Repo '$_rco_name' is already present at $_rco_dest"
    return 0
  elif [ -e "$_rco_dest" ] || [ -L "$_rco_dest" ]; then
    return 2
  fi
  if git_clone_member_repo "$_rco_name" "$_rco_url" "$_rco_dest" "$_rco_branch"; then
    log_ok "Successfully cloned '$_rco_name'"
    return 0
  fi
  return 1
}

_repo_run_in_dir() {
  _rrid_name="$1"; _rrid_dir="$2"; _rrid_branch="$3"; shift 3
  # shellcheck disable=SC2030
  (
    RNEX_REPO_NAME="$_rrid_name"
    RNEX_REPO_PATH="$_rrid_dir"
    RNEX_REPO_BRANCH="$_rrid_branch"
    export RNEX_REPO_NAME RNEX_REPO_PATH RNEX_REPO_BRANCH
    cd "$_rrid_dir" || exit 1
    if [ $# -eq 1 ]; then
      eval "$1"
    else
      "$@"
    fi
  )
}

cmd_repo_add() {
  require_workspace
  _pos1="" _pos2="" _name_opt="" _branch=""
  _enabled="true" _readonly="false" _is_local=0

  while [ $# -gt 0 ]; do
    case "$1" in
      --local)    _is_local=1 ;;
      --disabled) _enabled="false" ;;
      --readonly) _readonly="true" ;;
      -n|--name)
        shift; [ $# -gt 0 ] || die "Option --name requires an argument"; _name_opt="$1" ;;
      --name=*)   _name_opt="${1#*=}" ;;
      -b|--branch)
        shift; [ $# -gt 0 ] || die "Option --branch requires an argument"; _branch="$1" ;;
      --branch=*) _branch="${1#*=}" ;;
      -*)         die "Unknown option: $1" ;;
      *)
        if [ -z "$_pos1" ]; then _pos1="$1"
        elif [ -z "$_pos2" ]; then _pos2="$1"
        else die "Unexpected argument: $1"; fi
        ;;
    esac
    shift
  done

  if [ -n "$_name_opt" ]; then
    _name="$_name_opt"; _url="$_pos1"
  elif [ -n "$_pos2" ]; then
    _name="$_pos1"; _url="$_pos2"
  elif [ -n "$_pos1" ]; then
    _url="$_pos1"; _name="$(repo_name_from_path "$_url")"
  else
    die "Usage: rnex repo add <url> [--name <name>] [--branch <branch>] [--local] [--disabled] [--readonly]"
  fi

  [ -n "$_name" ] || die "Could not determine repository name from '$_url'"
  [ -n "$_url" ] || die "Usage: rnex repo add <url> [--name <name>] [--branch <branch>] [--local] [--disabled] [--readonly]"
  validate_repo_name "$_name" || die "Invalid repository name '$_name' (path traversal, separators, and leading '-' are disallowed)"
  # shellcheck disable=SC2031
  export RNEX_REPO_NAME="$_name"

  ensure_repos_dir
  _target_dir="$(resolve_repo_path "$_name")"
  validate_repo_target_path "$_target_dir" "$NEXUS_DIR" || die "Refusing to target repository path outside workspace: $_target_dir"
  [ ! -L "$_target_dir" ] || die "Refusing to clone into symbolic link target: $_target_dir"

  _team_listed=0
  if [ "$_is_local" -eq 0 ] && _yaml_list_repos_from_file "$WORKSPACE_YAML" | grep -Fxq -- "$_name" 2>/dev/null; then
    _team_listed=1
    _existing_url="$(_yaml_get_from_file "$WORKSPACE_YAML" "$_name" "url")"
    [ -n "$_existing_url" ] || _existing_url="$(_yaml_get_from_file "$WORKSPACE_YAML" "$_name" "path")"
    [ -z "$_existing_url" ] || die "Repo '$_name' is already registered in ${WORKSPACE_YAML##*/}"
  fi

  _repo_add_cloned=0
  if [ "$_enabled" = "true" ] && [ ! -d "$_target_dir" ]; then
    run_hook "before_clone" "$_name" || return $?
    if ! git_clone_member_repo "$_name" "$_url" "$_target_dir" "$_branch"; then
      _safe_url="$(sanitize_url_credentials "$_url")"
      die "Failed to clone repository from $_safe_url${_branch:+ (branch: $_branch)}"
    fi
    _repo_add_cloned=1
  fi

  if [ "$_is_local" -eq 1 ]; then
    _repo_write_fields yaml_set_local "$_name" "$_url" "$_branch" "$_readonly" "$_enabled"
    _refresh_workspace_repo_views
    printf '\n'
    log_ok "Registered repo '${_name}' in ${WORKSPACE_LOCAL_YAML##*/}"
    return 0
  fi

  if [ "$_team_listed" -eq 1 ]; then
    _repo_write_fields yaml_set "$_name" "$_url" "$_branch" "$_readonly" "$_enabled"
    _refresh_workspace_repo_views
    printf '\n'
    log_ok "Updated repo '${_name}' in ${WORKSPACE_YAML##*/}"
    return 0
  fi

  yaml_add_repo "$_name" "$_url" "$_enabled" "$_readonly" "$_branch"
  _refresh_workspace_repo_views
  printf '\n'
  log_ok "Registered and added repo '${_name}'"
}

cmd_repo_remove() {
  require_workspace
  _name="" _force=0
  while [ $# -gt 0 ]; do
    case "$1" in
      -p|--purge|-y|--yes) ;;
      -f|--force) _force=1 ;;
      -*)         die "Unknown option: $1" ;;
      *)
        [ -z "$_name" ] || die "Unexpected argument: $1"
        _name="$1"
        ;;
    esac
    shift
  done

  [ -n "$_name" ] || die "Usage: rnex repo remove <name> [--purge] [-y|--yes] [--force]"
  validate_repo_name "$_name" || die "Invalid repository name '$_name' (path traversal, separators, and leading '-' are disallowed)"
  yaml_has_repo "$_name" || die "Repo '$_name' is not registered"

  _target_dir="$(resolve_repo_path "$_name")"
  _ws_root="$(strip_trailing_slashes "${NEXUS_DIR:-${RNEX_ROOT:-.}}")"
  _clean_target="$(strip_trailing_slashes "$_target_dir")"
  validate_repo_target_path "$_clean_target" "$_ws_root" 1 || die "Refusing to remove repository path outside workspace: $_clean_target"

  if [ "$_force" -eq 0 ] && [ ! -L "$_clean_target" ] && is_git_repo_dir "$_clean_target"; then
    if is_repo_dirty_or_unpushed "$_clean_target"; then
      die "Refusing to remove repository '$_name' with uncommitted changes, stashes, or unpushed commits (commit/push or pass --force)"
    fi
  fi

  yaml_remove_repo "$_name"

  if [ -n "$_clean_target" ] && [ "$_clean_target" != "/" ] && [ "$_clean_target" != "$_ws_root" ]; then
    if [ -L "$_clean_target" ]; then
      rm -f -- "${_clean_target:?}"
      log_ok "Removed repo '$_name' symlink ($_clean_target)"
    elif [ -d "$_clean_target" ]; then
      rm -rf "${_clean_target:?}"
      log_ok "Removed and deleted repo '$_name' ($_clean_target)"
    else
      log_ok "Removed repo '$_name'"
    fi
  else
    log_ok "Removed repo '$_name'"
  fi
  _refresh_workspace_repo_views
}

cmd_repo_set() {
  require_workspace
  _name="" _enable_val="" _ro_val="" _target="local"

  while [ $# -gt 0 ]; do
    case "$1" in
      --global)                      _target="global" ;;
      --local)                       _target="local" ;;
      --enable|--enable=true|--enable=1)       _enable_val="true" ;;
      --disable|--enable=false|--enable=0)     _enable_val="false" ;;
      --readonly|--readonly=true|--readonly=1) _ro_val="true" ;;
      --readwrite|--no-readonly|--readonly=false|--readonly=0) _ro_val="false" ;;
      -*)                            die "Unknown option: $1" ;;
      *)
        [ -z "$_name" ] || die "Unexpected argument: $1"
        _name="$1"
        ;;
    esac
    shift
  done

  [ -n "$_name" ] || die "Usage: rnex repo set <name> [--enable|--disable] [--readonly|--readwrite] [--global|--local]"
  validate_repo_name "$_name" || die "Invalid repository name '$_name' (path traversal, separators, and leading '-' are disallowed)"
  yaml_has_repo "$_name" || die "Repo '$_name' is not registered"
  [ -n "$_enable_val" ] || [ -n "$_ro_val" ] || die "Specify at least one setting to change (--enable/--disable, --readonly/--readwrite)"

  if [ "$_target" = "local" ]; then
    _setter="yaml_set_local"
    _where="locally in ${WORKSPACE_LOCAL_YAML##*/}"
  else
    _setter="yaml_set"
    _where="in ${WORKSPACE_YAML##*/}"
  fi

  if [ -n "$_enable_val" ]; then
    "$_setter" "$_name" "enabled" "$_enable_val"
    if [ "$_enable_val" = "true" ]; then
      log_ok "Enabled repo '$_name' $_where"
    else
      log_ok "Disabled repo '$_name' $_where"
    fi
  fi
  if [ -n "$_ro_val" ]; then
    "$_setter" "$_name" "readonly" "$_ro_val"
    if [ "$_ro_val" = "true" ]; then
      log_ok "Marked repo '$_name' as read-only $_where"
    else
      log_ok "Disabled read-only mode for '$_name' $_where"
    fi
  fi

  _refresh_workspace_repo_views
}

cmd_repo_clone() {
  require_workspace
  if command -v yaml_check_deprecated_manifest_keys >/dev/null 2>&1; then
    yaml_check_deprecated_manifest_keys || return 1
  fi
  [ $# -gt 0 ] || die "Usage: rnex repo clone <name>"
  _name="$1"
  validate_repo_name "$_name" || die "Invalid repository name '$_name' (path traversal, separators, and leading '-' are disallowed)"
  yaml_has_repo "$_name" || die "Repo '$_name' is not registered in configuration"

  _url="$(yaml_get "$_name" "url")"
  [ -n "$_url" ] || die "Repo '$_name' has no Git URL declared in configuration"

  ensure_repos_dir
  _dest="$(resolve_repo_path "$_name")"
  validate_repo_target_path "$_dest" "$NEXUS_DIR" || die "Refusing to clone repository into path outside workspace: $_dest"
  _branch="$(yaml_get_repo_branch "$_name")"
  _rco_rc=0
  _repo_clone_one "$_name" "$_url" "$_dest" "$_branch" || _rco_rc=$?
  case "$_rco_rc" in
    0)
      [ -d "$_dest/.git" ] || [ -f "$_dest/.git" ] && update_sync_stamp "$NEXUS_DIR"
      return 0
      ;;
    2) die "Destination $_dest already exists but is not a Git repo" ;;
    *) die "Failed to clone '$_name' from $(sanitize_url_credentials "$_url")" ;;
  esac
}

cmd_repo_status() {
  require_workspace
  [ $# -gt 0 ] || die "Usage: rnex repo status <name>"
  _name="$1"
  validate_repo_name "$_name" || die "Invalid repository name '$_name' (path traversal, separators, and leading '-' are disallowed)"
  yaml_has_repo "$_name" || die "Repo '$_name' is not registered"

  _url="$(yaml_get "$_name" "url")"
  _dest="$(resolve_repo_path "$_name")"
  validate_repo_target_path "$_dest" "$NEXUS_DIR" || die "Refusing to inspect repository path outside workspace: $_dest"
  _en="enabled"; yaml_repo_enabled "$_name" || _en="disabled"
  _ro="false"; yaml_repo_readonly "$_name" && _ro="true"
  _branch="$(yaml_get_repo_branch "$_name")"

  printf '\n%bRepository: %s%b\n' "$_B" "$_name" "$_NC"
  _safe_url="${_url:-(none)}"
  [ -n "$_url" ] && _safe_url="$(sanitize_url_credentials "$_url")"
  printf '  URL:      %s\n' "$_safe_url"
  printf '  Path:     %s\n' "$_dest"
  printf '  State:    %s\n' "$_en"
  printf '  Readonly: %s\n' "$_ro"
  [ -n "$_branch" ] && printf '  Target Branch: %s\n' "$_branch"

  if is_git_repo_dir "$_dest"; then
    _curr_b="$(get_repo_active_branch "$_dest")"
    printf '  Active Branch: %s\n' "${_curr_b:-(detached)}"
    printf '\n%bGit Status:%b\n' "$_DIM" "$_NC"
    (cd "$_dest" && git status -s)
  else
    printf '  Cloned:   no (directory missing)\n'
  fi
  printf '\n'
}

cmd_repo_exec() {
  require_workspace
  [ $# -ge 2 ] || die "Usage: rnex repo exec <name> <command...>"
  _name="$1"; shift
  [ "${1:-}" = "--" ] && shift
  [ $# -gt 0 ] || die "Usage: rnex repo exec <name> <command...>"
  validate_repo_name "$_name" || die "Invalid repository name '$_name' (path traversal, separators, and leading '-' are disallowed)"
  yaml_has_repo "$_name" || die "Repo '$_name' is not registered"

  _repo_dir="$(resolve_repo_path "$_name")"
  validate_repo_target_path "$_repo_dir" "$NEXUS_DIR" || die "Refusing to execute command outside workspace: $_repo_dir"
  [ -d "$_repo_dir" ] || die "Repo '$_name' is not cloned yet at $_repo_dir"

  _b="$(get_repo_active_branch "$_repo_dir")"
  printf '%b[%s]%b %s\n' "$_B" "$_name" "$_NC" "$*"
  printf '%s\n' "----------------------------------------"
  _repo_run_in_dir "$_name" "$_repo_dir" "$_b" "$@"
}

cmd_clone() {
  require_workspace
  if command -v yaml_check_deprecated_manifest_keys >/dev/null 2>&1; then
    yaml_check_deprecated_manifest_keys || return 1
  fi
  ensure_repos_dir

  _all_repos="$(yaml_list_repos)"
  [ -n "$_all_repos" ] || { log_warn "No repositories declared in configuration"; return 0; }

  printf '\n%bCloning workspace repositories into %s%b\n\n' "$_B" "$REPOS_DIR" "$_NC"

  _clone_rc=0
  while IFS= read -r _name || [ -n "$_name" ]; do
    [ -n "$_name" ] || continue
    if ! yaml_repo_enabled "$_name"; then
      log_dim "[○] Skipping disabled repo: $_name"
      continue
    fi
    _url="$(yaml_get "$_name" "url")"
    if [ -z "$_url" ]; then
      log_warn "Repo '$_name' has no Git URL declared in configuration"
      continue
    fi
    if ! validate_repo_name "$_name"; then
      log_err "Invalid repository name '$_name' (path traversal, separators, and leading '-' are disallowed)"
      _clone_rc=1; continue
    fi
    _dest="$(resolve_repo_path "$_name")"
    if ! validate_repo_target_path "$_dest" "$NEXUS_DIR"; then
      log_err "Refusing to clone '$_name' into path outside workspace: $_dest"
      _clone_rc=1; continue
    fi
    _branch="$(yaml_get_repo_branch "$_name")"
    _rco_rc=0
    _repo_clone_one "$_name" "$_url" "$_dest" "$_branch" || _rco_rc=$?
    case "$_rco_rc" in
      0) ;;
      2) log_warn "Destination $_dest already exists but is not a Git repo" ;;
      *) log_err "Failed to clone '$_name' from $(sanitize_url_credentials "$_url")"; _clone_rc=1 ;;
    esac
  done <<EOF_CLONE_REPOS
$_all_repos
EOF_CLONE_REPOS
  [ "$_clone_rc" -eq 0 ] || return "$_clone_rc"
  update_sync_stamp "$NEXUS_DIR"
  printf '\n'
}

cmd_exec() {
  require_workspace
  [ "${1:-}" = "--" ] && shift
  [ $# -gt 0 ] || die "Usage: rnex exec <command...>"

  _cmd="$*"
  _all_repos="$(yaml_list_repos)"
  [ -n "$_all_repos" ] || { log_warn "No repositories declared in configuration"; return 0; }

  _has_failure=0
  _last_rc=0
  while IFS= read -r _name || [ -n "$_name" ]; do
    [ -n "$_name" ] || continue
    yaml_repo_enabled "$_name" || continue

    if ! validate_repo_name "$_name"; then
      log_err "Invalid repository name '$_name' — skipping"
      _has_failure=1; _last_rc=1; continue
    fi
    _repo_dir="$(resolve_repo_path "$_name")"
    if ! validate_repo_target_path "$_repo_dir" "$NEXUS_DIR"; then
      log_err "Refusing to execute command outside workspace for '$_name': $_repo_dir"
      _has_failure=1; _last_rc=1; continue
    fi
    if [ ! -d "$_repo_dir" ]; then
      log_warn "Repo '$_name' is not cloned yet — skipping (run 'rnex clone' or 'rnex repo clone $_name')"
      continue
    fi

    printf '\n%b[%s]%b %s\n' "$_B" "$_name" "$_NC" "$_cmd"
    printf '%s\n' "----------------------------------------"
    _b="$(get_repo_active_branch "$_repo_dir")"
    if _repo_run_in_dir "$_name" "$_repo_dir" "$_b" "$@"; then
      printf '%b[✓] %s succeeded%b\n' "$_G" "$_name" "$_NC"
    else
      _rc=$?; [ "$_rc" -ne 0 ] || _rc=1
      _has_failure=1; _last_rc=$_rc
      printf '%b[✗] %s failed (exit %s)%b\n' "$_R" "$_name" "$_rc" "$_NC"
    fi
  done <<EOF_EXEC_REPOS
$_all_repos
EOF_EXEC_REPOS
  printf '\n'
  [ "$_has_failure" -eq 0 ] || return "$_last_rc"
  return 0
}

cmd_list() {
  require_workspace
  printf '\n%b%-18s %-10s %-8s %-14s %-10s %s%b\n' "$_B" "NAME" "STATE" "CLONED" "BRANCH" "READONLY" "URL" "$_NC"
  printf '%-18s %-10s %-8s %-14s %-10s %s\n' "----" "-----" "------" "------" "--------" "---"
  yaml_list_repos | while read -r _name; do
    [ -n "$_name" ] || continue
    _url="$(yaml_get "$_name" "url")"
    [ -n "$_url" ] || _url="$(yaml_get "$_name" "path")"

    if yaml_repo_enabled "$_name"; then _state="${_G}enabled${_NC}"; else _state="${_DIM}disabled${_NC}"; fi

    _rdir="$(resolve_repo_path "$_name")"
    _cloned="${_R}missing${_NC}"
    _branch="-"
    if is_git_repo_dir "$_rdir"; then
      _cloned="${_G}cloned${_NC}"
      _b="$(get_repo_active_branch "$_rdir")"
      [ -n "$_b" ] && _branch="$_b"
    fi

    _ro="false"
    yaml_repo_readonly "$_name" && _ro="${_Y}true${_NC}"

    _safe_url="(none)"
    [ -n "$_url" ] && _safe_url="$(sanitize_url_credentials "$_url")"
    printf '%-18s %-19b %-17b %-14s %-19b %s\n' \
      "$_name" "$_state" "$_cloned" "$_branch" "$_ro" "$_safe_url"
  done
  printf '\n'
}
