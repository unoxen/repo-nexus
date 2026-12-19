#!/bin/sh
# shellcheck shell=sh
# ============================================================================
# lib/repos.sh — Physical repository path resolution and member repo .rnex isolation
# ============================================================================

# ---- Physical Repository Path Resolution ----------------------------------

# Extract a clean repository name from a path or Git URL:
# Handles HTTPS URLs, SSH URLs (including scp-like git@host:repo.git syntax),
# relative and absolute local paths, with or without trailing slashes or .git suffix.
# Examples:
#   https://github.com/org/repo.git -> repo
#   git@github.com:org/repo.git     -> repo
#   git@github.com:repo.git         -> repo
#   /path/to/my-repo/               -> my-repo
#   ./relative/repo                 -> repo
repo_name_from_path() {
  _rn_raw="$(strip_trailing_slashes "$1")"
  # Extract the last component after the last / or : delimiter
  _rn_base="${_rn_raw##*[/:]}"
  # Strip trailing .git suffix if present
  _rn_base="${_rn_base%.git}"
  printf '%s' "$_rn_base"
}

# Check whether a directory is a valid Git repository working tree (supports both
# standard .git directories and linked git worktrees / submodules with a .git file).
# @param $1 Directory path.
# @returns 0 if a Git working tree; 1 otherwise.
# @pure
is_git_repo_dir() {
  _igrd_dir="${1:-}"
  [ -n "$_igrd_dir" ] && [ -d "$_igrd_dir" ] || return 1
  if [ -d "$_igrd_dir/.git" ]; then
    return 0
  fi
  if [ -f "$_igrd_dir/.git" ]; then
    git -C "$_igrd_dir" rev-parse --is-inside-work-tree >/dev/null 2>&1
    return $?
  fi
  return 1
}

# Check whether a cloned Git repository has uncommitted changes, untracked files,
# stashes, or commits not pushed to any remote. Fails closed (returns 0 = unsafe)
# if the path is missing, not a Git repo, or any git inspection command fails.
# @param $1 Cloned repository directory path.
# @returns 0 if dirty/unpushed/unsafe; 1 if confirmed clean and fully pushed.
# @pure
is_repo_dirty_or_unpushed() {
  _irdu_dir="${1:-}"
  [ -n "$_irdu_dir" ] && [ -d "$_irdu_dir" ] || return 0
  is_git_repo_dir "$_irdu_dir" || return 0

  _irdu_status="$(git -C "$_irdu_dir" status --porcelain 2>/dev/null)" || return 0
  [ -z "$_irdu_status" ] || return 0

  _irdu_stash="$(git -C "$_irdu_dir" stash list 2>/dev/null)" || return 0
  [ -z "$_irdu_stash" ] || return 0

  if git -C "$_irdu_dir" rev-parse --verify HEAD >/dev/null 2>&1; then
    _irdu_unpushed="$(git -C "$_irdu_dir" log --branches HEAD --not --remotes --oneline 2>/dev/null)" || return 0
    [ -z "$_irdu_unpushed" ] || return 0
  fi

  return 1
}

# Resolve the active Git branch name (or short commit SHA if detached) for a cloned repository.
# @param $1 Cloned repository directory path.
# @returns Branch name or short SHA on stdout (empty if unreadable).
# @pure
get_repo_active_branch() {
  _grab_dir="$1"
  is_git_repo_dir "$_grab_dir" || return 0
  git -C "$_grab_dir" symbolic-ref --short HEAD 2>/dev/null || git -C "$_grab_dir" rev-parse --short HEAD 2>/dev/null || true
}

# Clone a member repository into its destination directory, honoring an optional target branch.
# @param $1 Repository logical name.
# @param $2 Git clone URL or local path.
# @param $3 Destination directory path.
# @param $4 Optional target branch name.
# @returns 0 on successful clone; non-zero on git clone failure.
# @sideEffects Clones git repository into $3 and logs progress.
git_clone_member_repo() {
  _gcm_name="$1"; _gcm_url="$2"; _gcm_dest="$3"; _gcm_branch="${4:-}"
  _gcm_safe_url="$(sanitize_url_credentials "$_gcm_url")"
  case "$_gcm_url" in
    ''|-*|ext::*|*"
"*)
      log_err "Unsafe Git URL rejected for '$_gcm_name': $_gcm_safe_url"
      return 1
      ;;
  esac
  case "$_gcm_branch" in
    -*|*"
"*)
      log_err "Unsafe Git branch name rejected for '$_gcm_name': $_gcm_branch"
      return 1
      ;;
  esac
  if [ -n "$_gcm_branch" ]; then
    log_info "Cloning $_gcm_name (branch: $_gcm_branch) from $_gcm_safe_url into $_gcm_dest..."
    git clone --branch "$_gcm_branch" -- "$_gcm_url" "$_gcm_dest"
  else
    log_info "Cloning $_gcm_name from $_gcm_safe_url into $_gcm_dest..."
    git clone -- "$_gcm_url" "$_gcm_dest"
  fi
}

# Validate a member repository logical name against path traversal and option injection.
# Rejects empty values, '.', '..', '/', '\', '..' substrings, leading '-', or newlines.
# @param $1 Repository name.
# @returns 0 if valid; 1 otherwise.
# @pure
validate_repo_name() {
  _vrn_name="${1:-}"
  if command -v rnex_validate_safe_identifier >/dev/null 2>&1; then
    rnex_validate_safe_identifier "$_vrn_name"
    return $?
  fi
  case "$_vrn_name" in
    ''|.|..|*..*|-*|*[!a-zA-Z0-9._-]*)
      return 1
      ;;
  esac
  return 0
}

# Verify that a resolved repository target path stays strictly inside the canonical
# workspace root (blocks '../' traversal, absolute external paths, and symlink escapes).
# For symlinks themselves, verifies the symlink's parent directory is within the workspace
# so deleting a workspace-local symlink is permitted without following it outside.
# @param $1 Candidate repository directory path.
# @param $2 Optional workspace root directory (defaults to NEXUS_DIR/RNEX_ROOT).
# @returns 0 if safely contained strictly inside workspace root; 1 otherwise.
# @pure (Read-only filesystem inspection)
validate_repo_target_path() {
  _vrt_raw="${1:-}"
  _vrt_ws="${2:-${NEXUS_DIR:-${RNEX_ROOT:-.}}}"
  _vrt_allow_leaf_sym="${3:-0}"
  [ -n "$_vrt_raw" ] || return 1

  # Reject any '..' path segments up front
  case "/$_vrt_raw/" in
    */../*) return 1 ;;
  esac

  _vrt_ws_canon="$(cd -P -- "$_vrt_ws" 2>/dev/null && pwd -P)" || return 1
  _vrt_clean="$(strip_trailing_slashes "$_vrt_raw")"
  [ -n "$_vrt_clean" ] || return 1

  # Leaf symlink handling: allowed ONLY when caller explicitly passes allow_leaf_symlink=1
  # (e.g. deletion paths cmd_repo_remove / prune_unlisted_repos). All other callers reject symlinks.
  if [ -L "$_vrt_clean" ]; then
    [ "$_vrt_allow_leaf_sym" -eq 1 ] || return 1
    _vrt_parent="$(dirname -- "$_vrt_clean")"
    _vrt_base="$(basename -- "$_vrt_clean")"
    _vrt_parent_canon="$(cd -P -- "$_vrt_parent" 2>/dev/null && pwd -P)" || return 1
    _vrt_resolved="$_vrt_parent_canon/$_vrt_base"
  else
    # Walk up until we find an existing ancestor directory and canonicalize it
    _vrt_probe="$_vrt_clean"
    _vrt_tail=""
    while [ ! -d "$_vrt_probe" ]; do
      [ ! -L "$_vrt_probe" ] || return 1
      _vrt_b="$(basename -- "$_vrt_probe")"
      _vrt_p="$(dirname -- "$_vrt_probe")"
      [ "$_vrt_p" != "$_vrt_probe" ] || return 1
      _vrt_tail="${_vrt_b}${_vrt_tail:+/$_vrt_tail}"
      _vrt_probe="$_vrt_p"
    done
    _vrt_anc_canon="$(cd -P -- "$_vrt_probe" 2>/dev/null && pwd -P)" || return 1
    _vrt_resolved="${_vrt_anc_canon}${_vrt_tail:+/$_vrt_tail}"
  fi

  case "$_vrt_resolved" in
    "$_vrt_ws_canon"/?*) return 0 ;;
    *) return 1 ;;
  esac
}

# Resolve the absolute filesystem path for a member repository.
# If a custom "path:" is declared in configuration, it is resolved relative to NEXUS_DIR
# (or kept absolute if it starts with /). Otherwise, defaults to "$REPOS_DIR/<name>".
resolve_repo_path() {
  get_repo_path "$1"
}

# Canonical predicate determining whether a member repository is enabled in merged
# workspace configuration (.local.rnex.yaml > rnex.yaml; defaults to true).
# @param $1 Repository logical name.
# @returns 0 if enabled, 1 if disabled.
# @pure
repo_is_enabled() {
  [ -n "${1:-}" ] || return 1
  yaml_repo_enabled "$1"
}

# Canonical predicate determining whether a member repository is configured in
# read-only access mode (.local.rnex.yaml > rnex.yaml; defaults to false).
# Normalizes schema variations (`readonly: true`, `mode: readonly|read-only|reference`,
# `access: readonly|read-only`) behind a single contract.
# @param $1 Repository logical name.
# @returns 0 if read-only, 1 if read-write.
# @pure
repo_is_readonly() {
  _rir_name="${1:-}"
  [ -n "$_rir_name" ] || return 1

  _rir_ro="$(yaml_get "$_rir_name" "readonly" 2>/dev/null || true)"
  if [ -n "$_rir_ro" ]; then
    is_truthy "$_rir_ro"
    return $?
  fi

  for _rir_fld in mode access; do
    _rir_val="$(yaml_get "$_rir_name" "$_rir_fld" 2>/dev/null || true)"
    if [ -n "$_rir_val" ]; then
      _rir_lc="$(printf '%s' "$_rir_val" | tr '[:upper:]' '[:lower:]')"
      case "$_rir_lc" in
        readonly|read-only|ro|reference) return 0 ;;
        readwrite|read-write|rw|default|writable) return 1 ;;
      esac
    fi
  done

  return 1
}

# Resolve the normalized workspace-relative (or explicit custom) folder path for
# a member repository, honoring `repos.<name>.path` and `reposDir`.
# @param $1 Repository logical name.
# @returns Normalized folder path on stdout (e.g. "repos/backend").
# @pure
repo_get_workspace_rel_path() {
  _rgwp_name="${1:-}"
  [ -n "$_rgwp_name" ] || return 1
  _rgwp_custom="$(yaml_get "$_rgwp_name" "path" 2>/dev/null || true)"
  if [ -n "$_rgwp_custom" ]; then
    clean_rel_subpath "$_rgwp_custom"
    return 0
  fi
  _rgwp_rdir="$(yaml_get_repos_dir 2>/dev/null || printf 'repos')"
  [ -n "$_rgwp_rdir" ] || _rgwp_rdir="repos"
  _rgwp_rdir="$(clean_rel_subpath "$_rgwp_rdir")"
  printf '%s/%s' "$_rgwp_rdir" "$_rgwp_name"
}

# Ensure the repositories root folder exists on disk (creates directory if missing).
ensure_repos_dir() {
  [ -n "$REPOS_DIR" ] || REPOS_DIR="$(get_repos_root)"
  mkdir -p "$REPOS_DIR"
  [ -f "$REPOS_DIR/.gitkeep" ] || touch "$REPOS_DIR/.gitkeep"
}

# Pure POSIX check whether a directory contains zero entries (including dotfiles).
_rnex_dir_is_empty() {
  _rdie_dir="$1"
  [ -d "$_rdie_dir" ] || return 1
  for _rdie_entry in "$_rdie_dir"/* "$_rdie_dir"/.[!.]* "$_rdie_dir"/..?*; do
    if [ -e "$_rdie_entry" ] || [ -L "$_rdie_entry" ]; then
      return 1
    fi
  done
  return 0
}

# Reconcile the repositories root directory (<reposDir>) by detecting and
# safely pruning unlisted or deleted repository directories.
#
# Safety Invariants:
#   - Skipped completely when _RNEX_NO_PRUNE=1 or --no-prune is set (e.g. auto-sync).
#   - Preserves .gitkeep and all dotfiles/hidden directories.
#   - Refuses to delete dirty/unpushed/stashed git repos, non-empty non-git dirs,
#     or regular files unless --force (or _RNEX_PRUNE_FORCE=1) is explicitly passed.
#   - Unlinks stray symlinks without traversing their targets.
#   - Strictly validates target paths to prevent accidental deletion of
#     workspace root, root directory '/', or empty variable expansions.
#
# @param $@  Optional repos_dir path and flags: [--prune] [--no-prune] [--force]
# @returns 0 on successful reconciliation
prune_unlisted_repos() {
  _pur_rd=""
  _pur_no_prune="${_RNEX_NO_PRUNE:-0}"
  _pur_force="${_RNEX_PRUNE_FORCE:-0}"
  while [ $# -gt 0 ]; do
    case "$1" in
      --no-prune) _pur_no_prune=1 ;;
      --prune)    _pur_no_prune=0 ;;
      --force)    _pur_force=1 ;;
      *)
        if [ -z "$_pur_rd" ]; then
          _pur_rd="$1"
        fi
        ;;
    esac
    shift
  done

  [ "$_pur_no_prune" -eq 0 ] || return 0

  [ -n "$_pur_rd" ] || _pur_rd="${REPOS_DIR:-}"
  [ -n "$_pur_rd" ] || _pur_rd="$(get_repos_root)"
  _pur_rd="$(strip_trailing_slashes "$_pur_rd")"
  [ -d "$_pur_rd" ] || return 0
  _pur_rd_canon="$(cd -P -- "$_pur_rd" 2>/dev/null && pwd -P)" || return 0

  # Abort pruning if repository listing fails so transient errors never delete active repos
  _pur_repo_names="$(yaml_list_repos)" || return 1

  # Collect canonical resolved filesystem paths for all currently listed repositories
  _pur_listed_paths=""
  while IFS= read -r _pur_name || [ -n "$_pur_name" ]; do
    [ -n "$_pur_name" ] || continue
    _pur_rp="$(strip_trailing_slashes "$(resolve_repo_path "$_pur_name")")"
    if [ -d "$_pur_rp" ] && [ ! -L "$_pur_rp" ]; then
      _pur_rp="$(cd -P -- "$_pur_rp" 2>/dev/null && pwd -P || printf '%s' "$_pur_rp")"
    else
      _pur_rp="$(resolve_path "$_pur_rp" 2>/dev/null || printf '%s' "$_pur_rp")"
    fi
    _pur_rp="$(strip_trailing_slashes "$_pur_rp")"
    _pur_listed_paths="${_pur_listed_paths}${_pur_listed_paths:+
}${_pur_rp}"
  done <<EOF_PUR_NAMES
$_pur_repo_names
EOF_PUR_NAMES

  _pur_ws_root="$(strip_trailing_slashes "${NEXUS_DIR:-${RNEX_ROOT:-.}}")"

  # Inspect every non-hidden entry in the repos directory
  for _pur_entry in "$_pur_rd_canon"/*; do
    [ -e "$_pur_entry" ] || [ -L "$_pur_entry" ] || continue
    _pur_base="$(basename -- "$_pur_entry")"
    case "$_pur_base" in
      .*|"*") continue ;;
    esac

    _pur_clean_entry="$(strip_trailing_slashes "$_pur_entry")"

    # Keep entry if it matches a registered repo path OR is an ancestor of a nested repo path
    _pur_keep=0
    if [ -n "$_pur_listed_paths" ]; then
      while IFS= read -r _pur_lp || [ -n "$_pur_lp" ]; do
        [ -n "$_pur_lp" ] || continue
        case "$_pur_lp" in
          "$_pur_clean_entry"|"$_pur_clean_entry"/*)
            _pur_keep=1
            break
            ;;
        esac
      done <<EOF_PUR_LISTED
$_pur_listed_paths
EOF_PUR_LISTED
    fi
    [ "$_pur_keep" -eq 0 ] || continue

    # Security check: guard against accidental deletion outside workspace or of root/repos dir
    if [ -n "$_pur_clean_entry" ] && \
       [ "$_pur_clean_entry" != "/" ] && \
       [ "$_pur_clean_entry" != "$_pur_ws_root" ] && \
       [ "$_pur_clean_entry" != "$_pur_rd_canon" ] && \
       validate_repo_target_path "$_pur_clean_entry" "$_pur_ws_root" 1; then
      if [ -L "$_pur_clean_entry" ]; then
        rm -f -- "${_pur_clean_entry:?}"
        log_ok "Removed unlisted symlink '$_pur_base' from $(basename -- "$_pur_rd_canon")"
      elif is_git_repo_dir "$_pur_clean_entry"; then
        if [ "$_pur_force" -eq 0 ] && is_repo_dirty_or_unpushed "$_pur_clean_entry"; then
          log_warn "Preserving unlisted repository '$_pur_base' (has uncommitted changes, stashes, or unpushed commits; commit/push or pass --force)"
          continue
        fi
        rm -rf "${_pur_clean_entry:?}"
        log_ok "Removed deleted repo directory '$_pur_base' from $(basename -- "$_pur_rd_canon")"
      elif [ -d "$_pur_clean_entry" ]; then
        if [ "$_pur_force" -eq 0 ] && ! _rnex_dir_is_empty "$_pur_clean_entry"; then
          log_warn "Preserving unlisted non-empty directory '$_pur_base' in $(basename -- "$_pur_rd_canon") (remove manually or pass --force)"
          continue
        fi
        rm -rf "${_pur_clean_entry:?}"
        log_ok "Removed deleted repo directory '$_pur_base' from $(basename -- "$_pur_rd_canon")"
      else
        if [ "$_pur_force" -eq 0 ]; then
          log_warn "Preserving unlisted file '$_pur_base' in $(basename -- "$_pur_rd_canon") (remove manually or pass --force)"
          continue
        fi
        rm -f -- "${_pur_clean_entry:?}"
        log_ok "Removed unlisted file '$_pur_base' from $(basename -- "$_pur_rd_canon")"
      fi
    fi
  done
  return 0
}
