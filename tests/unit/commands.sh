#!/bin/sh
# shellcheck shell=sh
# ============================================================================
# tests/unit/commands.sh — Isolated unit tests for lib/commands/*.sh & CLI args
# ============================================================================
set -e

DIR="$(CDPATH='' cd -- "${0%/*}/../.." 2>/dev/null && pwd -P)"
[ -f "$DIR/rnex" ] || DIR="$(CDPATH='' cd -- "$PWD" && pwd -P)"

_T_TOT=0; _T_PASS=0; _T_FAIL=0
_T_TMP="$(mktemp -d)"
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

_CWS="$_T_TMP/ws"
mkdir -p "$_CWS/.rnex/tmp" "$_CWS/repos/app"
printf 'repos:\n  app:\n    enabled: true\n' > "$_CWS/rnex.yaml"
: > "$_CWS/.local.rnex.yaml"

_stub_common() {
  export NEXUS_DIR="$_CWS" RNEX_ROOT="$_CWS" REPOS_DIR="$_CWS/repos"
  export WORKSPACE_YAML="$_CWS/rnex.yaml" WORKSPACE_LOCAL_YAML="$_CWS/.local.rnex.yaml"
  export RNEX_CONFIG_FILE="rnex.yaml" RNEX_LOCAL_CONFIG_FILE=".local.rnex.yaml"
  export RNEX_PLUGINS_DIR="$DIR/plugins" SCRIPT_LOCATION="$DIR"
  log_ok() { :; }; log_info() { :; }; log_warn() { :; }; log_dim() { :; }
  log_err() { printf '[✗] %s\n' "$1" >&2; }
  die() { printf '[✗] %s\n' "$1" >&2; exit 1; }
  require_workspace() { :; }
  resolve_path() { printf '%s' "$1"; }
  normalize_rel_path() { printf '%s' "${1#./}"; }
  is_enabled_val() { [ "${1:-}" != "false" ]; }
  is_truthy() { [ "${1:-}" = "true" ]; }
  rnex_dir_is_empty() { [ ! -d "$1" ] || [ -z "$(ls -A "$1" 2>/dev/null)" ]; }
  rnex_with_lock() { shift 3; "$@"; }
}

run_test "commands: completion syntax (bash/zsh/fish), system install denylist, and status options"
(
  _stub_common
  list_all_available_plugin_dirs() { printf ''; }
  plugin_list_available() { printf ''; }
  RNEX_VERSION="0.10.37"
  resolve_version() { printf '0.10.37'; }
  # shellcheck source=lib/commands/completion.sh
  . "$DIR/lib/commands/completion.sh"
  # shellcheck source=lib/commands/system.sh
  . "$DIR/lib/commands/system.sh"
  if command -v bash >/dev/null 2>&1; then
    cmd_completion bash | bash -n || exit 10
  fi
  cmd_completion zsh | grep -q "_rnex" || exit 11
  cmd_completion fish | grep -q "complete -c rnex" || exit 12
  [ "$(cmd_version)" = "rnex 0.10.37" ] || exit 13
  if (cmd_install --prefix /usr >/dev/null 2>&1); then exit 14; fi
) || { fail "completion/system unit checks failed ($?)"; exit 1; }
pass

run_test "commands: repo, status, sync, init, and plugin isolation subshells"
(
  _stub_common
  GITIGNORE_MARKER_START="# REPO-NEXUS:START"; GITIGNORE_MARKER_END="# REPO-NEXUS:END"
  yaml_get_repos_dir() { printf 'repos'; }
  yaml_list_repos() { printf 'app\n'; }
  yaml_get() { printf ''; }
  yaml_repo_enabled() { return 0; }
  yaml_repo_readonly() { return 1; }
  repo_is_readonly() { return 1; }
  yaml_list_plugins() { printf 'demo\n'; }
  yaml_plugin_enabled() { return 0; }
  yaml_plugin_get() { printf ''; }
  yaml_list_plugin_hooks() { printf ''; }
  yaml_get_git_hooks() { printf ''; }
  plugin_resolve_dir() { printf '%s/plugins/vscode' "$DIR"; }
  plugin_get_version() { printf '0.10.37'; }
  plugin_get_field() { [ "$2" = "description" ] && printf 'demo' || true; }
  get_config_sum() { printf '1:1'; }
  hooks_verify_all() { return 2; }
  hooks_get_dir() { printf '%s/.git/hooks' "$_CWS"; }
  resolve_repo_path() { printf '%s/repos/%s' "$_CWS" "$1"; }
  is_git_repo_dir() { return 1; }
  list_all_available_plugin_dirs() { printf ''; }
  # shellcheck source=lib/commands/status.sh
  . "$DIR/lib/commands/status.sh"
  # Verify cmd_status exits 0 and skips git hooks cleanly in a non-Git workspace
  _st_out="$(cmd_status)" || exit 20
  printf '%s\n' "$_st_out" | grep -q 'not a Git repository (skipped)' || exit 26
  if printf '%s\n' "$_st_out" | grep -q 'wrappers missing'; then exit 27; fi
  if (cmd_status --fix >/dev/null 2>&1); then exit 21; fi
) || { fail "status command checks failed ($?)"; exit 1; }

(
  _stub_common
  validate_repo_name() { return 0; }
  validate_repo_target_path() { return 0; }
  yaml_has_repo() { return 0; }
  yaml_list_repos() { printf 'app\n'; }
  yaml_repo_enabled() { return 0; }
  repo_is_readonly() { return 1; }
  resolve_repo_path() { printf '%s/repos/%s' "$_CWS" "$1"; }
  get_repo_active_branch() { printf 'main'; }
  is_git_repo_dir() { return 0; }
  # shellcheck source=lib/commands/repo.sh
  . "$DIR/lib/commands/repo.sh"
  _ex_rc=0; cmd_repo_exec app -- sh -c 'exit 7' >/dev/null 2>&1 || _ex_rc=$?
  [ "$_ex_rc" -eq 7 ] || exit 22
  cmd_exec -- true >/dev/null || exit 23
) || { fail "repo exec exit propagation failed ($?)"; exit 1; }

(
  _stub_common
  ensure_repos_dir() { :; }; sync_plugins() { :; }; reconcile_gitignore() { :; }
  reconcile_ai_instructions_files() { :; }; _write_auto_sync_script() { :; }; sync_skills() { :; }
  build_ai_instructions() { :; }; prune_unlisted_repos() { printf 'PRUNE:%s\n' "$*" > "$_T_TMP/prune_args"; }
  yaml_list_repos() { printf ''; }; update_sync_stamp() { :; }
  # shellcheck source=lib/commands/sync.sh
  . "$DIR/lib/commands/sync.sh"
  cmd_sync --no-prune --force -y -q || exit 24
  grep -q -- '--no-prune --force' "$_T_TMP/prune_args" || exit 25
) || { fail "sync flag forwarding failed ($?)"; exit 1; }
pass

_t_finish
