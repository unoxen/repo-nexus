#!/bin/sh
# shellcheck shell=sh
# ============================================================================
# tests/unit/repos.sh — Isolated unit tests for lib/repos.sh
# ============================================================================
set -e

DIR="$(CDPATH='' cd -- "${0%/*}/../.." 2>/dev/null && pwd -P)"
[ -f "$DIR/lib/repos.sh" ] || DIR="$(CDPATH='' cd -- "$PWD" && pwd -P)"

_T_TOT=0; _T_PASS=0; _T_FAIL=0
_T_TMP="$(cd -P -- "$(mktemp -d)" && pwd -P)"
_t_cleanup() { rm -rf "${_T_TMP:?}"; }
trap '_t_cleanup' EXIT INT TERM
run_test() { _T_TOT=$((_T_TOT + 1)); printf '==> Test %d: %s\n' "$_T_TOT" "$1"; }
pass() { _T_PASS=$((_T_PASS + 1)); printf '  [✓] Passed\n'; }
fail() { _T_FAIL=$((_T_FAIL + 1)); printf '  [✗] FAILED: %s\n' "$1" >&2; }
_t_finish() {
  [ -n "${TEST_METRICS_FILE:-}" ] && printf '%d %d %d\n' "$_T_TOT" "$_T_PASS" "$_T_FAIL" > "$TEST_METRICS_FILE"
  printf '\n====================================\n'
  if [ "$_T_FAIL" -eq 0 ] && [ "$_T_TOT" -gt 0 ]; then
    printf '  All %d Automated Tests Passed! ✓\n====================================\n' "$_T_TOT"; return 0
  fi
  printf '  %d/%d Passed, %d FAILED\n====================================\n' "$_T_PASS" "$_T_TOT" "$_T_FAIL"; return 1
}

# Local stubs isolating repos.sh from yaml/core
yaml_get_repos_dir() { printf 'repos'; }
yaml_list_repos() { printf '%s\n' "${STUB_REPOS:-}"; }
yaml_get() { [ "$1" = "custom" ] && [ "$2" = "path" ] && printf 'packages/custom' || true; }
yaml_repo_readonly() { [ "$1" = "ro-repo" ]; }
yaml_repo_enabled() { [ "$1" != "disabled-repo" ]; }
log_ok() { :; }
log_warn() { :; }
log_info() { :; }
log_err() { printf '[✗] %s\n' "$1" >&2; }
die() { printf '[✗] %s\n' "$1" >&2; exit 1; }
is_enabled_val() { [ "${1:-}" != "false" ]; }
strip_trailing_slashes() { _sts="${1:-}"; while [ "${_sts%/}" != "$_sts" ]; do _sts="${_sts%/}"; done; printf '%s' "$_sts"; }
clean_rel_subpath() { _crs="${1:-}"; while [ "${_crs#./}" != "$_crs" ]; do _crs="${_crs#./}"; done; strip_trailing_slashes "$_crs"; }
rnex_is_path_within_root() {
  case "$1" in "${2%/}"/*) return 0 ;; *) return 1 ;; esac
}

# shellcheck source=lib/repos.sh
. "$DIR/lib/repos.sh"

_RWS="$_T_TMP/ws"
mkdir -p "$_RWS/repos"
export NEXUS_DIR="$_RWS"

run_test "repos: name inference, validation, readonly predicate, and target containment"
[ "$(repo_name_from_path "https://example.invalid/org/svc.git")" = "svc" ] || { fail "URL inference failed"; exit 1; }
[ "$(repo_name_from_path "git@github.com:org/lib.git")" = "lib" ] || { fail "SCP inference failed"; exit 1; }
validate_repo_name "good_repo-1.0" || { fail "Valid repo name rejected"; exit 1; }
for _bad in "" "-lead" "../up" "a/b" "foo..bar"; do
  if validate_repo_name "$_bad" 2>/dev/null; then fail "Bad repo name accepted: $_bad"; exit 1; fi
done
repo_is_readonly "ro-repo" || { fail "repo_is_readonly failed"; exit 1; }
if repo_is_readonly "rw-repo"; then fail "rw-repo marked readonly"; exit 1; fi
[ "$(repo_get_workspace_rel_path "custom")" = "packages/custom" ] || { fail "Custom rel path failed"; exit 1; }
[ "$(resolve_repo_path "app")" = "$_RWS/repos/app" ] || { fail "resolve_repo_path failed"; exit 1; }
validate_repo_target_path "$_RWS/repos/app" "$_RWS" || { fail "Contained path rejected"; exit 1; }
if validate_repo_target_path "/tmp/outside/app" "$_RWS"; then fail "Outside path accepted"; exit 1; fi
pass

run_test "repos: git repo detection (regular + worktree) and safe unlisted repo pruning"
_seed="$_T_TMP/seed"
git init -q "$_seed"
git -C "$_seed" config user.email "t@example.com"
git -C "$_seed" config user.name "T"
printf 'x\n' > "$_seed/f.txt"
git -C "$_seed" add f.txt && git -C "$_seed" commit -q -m init

git clone -q "$_seed" "$_RWS/repos/kept"
STUB_REPOS="kept"
is_git_repo_dir "$_RWS/repos/kept" || { fail "Standard git dir not detected"; exit 1; }
[ -n "$(get_repo_active_branch "$_RWS/repos/kept")" ] || { fail "Branch detection failed"; exit 1; }

git -C "$_RWS/repos/kept" worktree add -q "$_RWS/repos/wt" -b wt-branch
is_git_repo_dir "$_RWS/repos/wt" || { fail "Worktree git dir not detected"; exit 1; }

# Unlisted clean repo gets pruned; unlisted dirty repo is preserved without --force
git clone -q "$_seed" "$_RWS/repos/unlisted-clean"
git clone -q "$_seed" "$_RWS/repos/unlisted-dirty"
printf 'dirty\n' > "$_RWS/repos/unlisted-dirty/u.txt"
prune_unlisted_repos "$_RWS/repos" --prune
[ ! -d "$_RWS/repos/unlisted-clean" ] || { fail "Clean unlisted repo not pruned"; exit 1; }
[ -d "$_RWS/repos/unlisted-dirty" ] || { fail "Dirty unlisted repo was dangerously deleted"; exit 1; }
pass

_t_finish
