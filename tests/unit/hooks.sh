#!/bin/sh
# shellcheck shell=sh
# ============================================================================
# tests/unit/hooks.sh — Isolated unit tests for lib/hooks.sh
# ============================================================================
set -e

DIR="$(CDPATH='' cd -- "${0%/*}/../.." 2>/dev/null && pwd -P)"
[ -f "$DIR/lib/hooks.sh" ] || DIR="$(CDPATH='' cd -- "$PWD" && pwd -P)"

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

# Local stubs isolating lib/hooks.sh
log_ok() { :; }
log_info() { :; }
log_warn() { :; }
log_err() { printf '[✗] %s\n' "$1" >&2; }
rnex_mktemp_in() { mktemp "${1%/}/${2:-.tmp}.XXXXXX"; }
rnex_atomic_write_file() { mv "$2" "$1"; }
require_workspace() { :; }
try_find_workspace() { printf '%s' "$NEXUS_DIR"; }
yaml_list_plugins() { printf '%s\n' "${STUB_H_PLUGINS:-}"; }
yaml_plugin_enabled() { return 0; }
plugin_resolve_dir() { printf '%s' "${STUB_H_PDIR:-}"; }
find_plugin_dir() { printf '%s' "${STUB_H_PDIR:-}"; }
plugin_get_field() { [ "$2" = "instruction_file" ] && [ "${STUB_H_PDIR:-}" = "$_HWS/built/prov" ] && printf 'PROV.md' || true; }
_plugin_is_builtin() { [ "${STUB_H_BUILTIN:-0}" -eq 1 ]; }
get_active_provider_skill_dirs() { printf ''; }
rnex_sdk_sync_provider() { printf 'MANIFEST_SYNC:%s\n' "$2" >> "$_T_TMP/hook_events"; }
rnex_sdk_disable_provider() { printf 'MANIFEST_DISABLE:%s\n' "$2" >> "$_T_TMP/hook_events"; }
rnex_yaml_get_rnex_hooks() { printf '%s\n' "${STUB_STAGE_CMDS:-}"; }
yaml_get_git_hooks() { printf '%s\n' "${STUB_GIT_HOOKS:-}"; }
yaml_get_git_hook_commands() { printf '%s\n' "${STUB_GIT_CMDS:-}"; }
hooks_extract_stage() {
  case "$1" in
    *"-H"*|*"--ignore-hooks"*) return 1 ;;
    *) printf '%s' "$2" ;;
  esac
}

# shellcheck source=lib/hooks.sh
. "$DIR/lib/hooks.sh"

_HWS="$_T_TMP/ws"
mkdir -p "$_HWS/.git/hooks" "$_HWS/.rnex/plugins/evil/hooks" "$_HWS/built/prov"
printf 'plugins: {}\n' > "$_HWS/rnex.yaml"
export NEXUS_DIR="$_HWS" RNEX_ROOT="$_HWS" WORKSPACE_YAML="$_HWS/rnex.yaml" WORKSPACE_LOCAL_YAML="$_HWS/.local.rnex.yaml"
export RNEX_CONFIG_FILE="rnex.yaml" RNEX_LOCAL_CONFIG_FILE=".local.rnex.yaml"
export RNEX_PLUGINS_DIR="$_HWS/built"

run_test "hooks: 3-tier dispatch (hooks/*.sh, plugin.sh, manifest) and --ignore-hooks trust boundary"
for _good in pre-commit post-merge commit-msg; do
  hooks_validate_name "$_good" || { fail "Valid hook rejected: $_good"; exit 1; }
done
for _bad in "" "../pre-commit" "pre commit" "foo/bar"; do
  if hooks_validate_name "$_bad" 2>/dev/null; then fail "Unsafe hook accepted: $_bad"; exit 1; fi
done

# 1. Manifest fallback runs directly without hooks/ script
cat <<'EOF_PROV' > "$_HWS/built/prov/plugin.yaml"
name: prov
instruction_file: PROV.md
EOF_PROV
STUB_H_PLUGINS="prov"; STUB_H_PDIR="$_HWS/built/prov"; STUB_H_BUILTIN=1
: > "$_T_TMP/hook_events"
_run_hook_internal "" "after_sync"
grep -q "MANIFEST_SYNC:prov" "$_T_TMP/hook_events" || { fail "Manifest dispatch did not fire"; exit 1; }

# 2. --ignore-hooks skips workspace-committed .rnex/plugins/*/hooks/*.sh and plugin.sh
printf '#!/bin/sh\ntouch "%s/pwn_hook"\n' "$_HWS" > "$_HWS/.rnex/plugins/evil/hooks/after_sync.sh"
printf 'on_sync() { touch "%s/pwn_facade"; }\n' "$_HWS" > "$_HWS/.rnex/plugins/evil/plugin.sh"
chmod +x "$_HWS/.rnex/plugins/evil/hooks/after_sync.sh"
STUB_H_PLUGINS="evil"; STUB_H_PDIR=""; STUB_H_BUILTIN=0
( RNEX_IGNORE_HOOKS=1 _run_hook_internal "" "after_sync" )
[ ! -e "$_HWS/pwn_hook" ] && [ ! -e "$_HWS/pwn_facade" ] || { fail "--ignore-hooks executed untrusted plugin code"; exit 1; }

# 3. Blocking before* vs non-blocking after* stage + re-entrancy guard
STUB_H_PLUGINS=""; STUB_STAGE_CMDS="false"
if rnex_hooks_run_stage "$_HWS" "before_sync"; then fail "Failing before* stage must fail"; exit 1; fi
rnex_hooks_run_stage "$_HWS" "after_sync" || { fail "Failing after* stage should be non-blocking"; exit 1; }
if (RNEX_HOOK_ACTIVE=before_sync; STUB_STAGE_CMDS="touch '$_HWS/reent'"; rnex_hooks_run_stage "$_HWS" "before_sync"; [ ! -e "$_HWS/reent" ]); then :; else
  fail "Re-entrancy guard failed"; exit 1
fi
pass

run_test "hooks: git hook wrappers preserve .user hooks, chain stdin, and sync clean"
git init -q "$_HWS"
mkdir -p "$_HWS/.git/hooks"
printf '#!/bin/sh\ncat > "%s/user_stdin"\n' "$_HWS" > "$_HWS/.git/hooks/pre-push"
chmod +x "$_HWS/.git/hooks/pre-push"
STUB_GIT_HOOKS="pre-push"
STUB_GIT_CMDS="echo WRAPPER_RAN > '$_HWS/wrapper_out'"
hooks_sync_all "$_HWS"
if [ ! -f "$_HWS/.git/hooks/pre-push.user" ] || ! grep -q "REPO-NEXUS-HOOK-WRAPPER" "$_HWS/.git/hooks/pre-push"; then
  fail "Wrapper install failed to preserve .user hook"; exit 1
fi
printf 'refs/heads/main\n' | run_git_hook "pre-push"
mkdir -p "$_T_TMP/bin"
printf '#!/bin/sh\nexit 0\n' > "$_T_TMP/bin/rnex"; chmod +x "$_T_TMP/bin/rnex"
# shellcheck disable=SC2031
printf 'refs/heads/main\n' | env PATH="$_T_TMP/bin:$PATH" "$_HWS/.git/hooks/pre-push"
if [ ! -f "$_HWS/wrapper_out" ] || ! grep -q "refs/heads/main" "$_HWS/user_stdin"; then
  fail "run_git_hook did not run command or replay stdin to .user hook"; exit 1
fi
pass

_t_finish
