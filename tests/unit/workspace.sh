#!/bin/sh
# shellcheck shell=sh
# ============================================================================
# tests/unit/workspace.sh — Isolated unit tests for lib/workspace.sh
# ============================================================================
set -e

DIR="$(CDPATH='' cd -- "${0%/*}/../.." 2>/dev/null && pwd -P)"
[ -f "$DIR/lib/workspace.sh" ] || DIR="$(CDPATH='' cd -- "$PWD" && pwd -P)"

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

# Local stubs isolating workspace.sh from core/yaml/sync
log_warn() { printf '[!] %s\n' "$1" >&2; }
die() { printf '[✗] %s\n' "$1" >&2; exit 1; }
rnex_mktemp_in() { mktemp "${1%/}/${2:-.tmp}.XXXXXX"; }
rnex_atomic_write_file() { mv "$2" "$1"; }
resolve_path() { printf '%s' "$1"; }
cmd_sync() { printf 'SYNC:%s\n' "$*" > "$_T_TMP/sync_called"; return "${STUB_SYNC_RC:-0}"; }

# shellcheck source=lib/workspace.sh
. "$DIR/lib/workspace.sh"

run_test "workspace: upward discovery and CUSTOM_CONFIG resolution"
_ws="$_T_TMP/root"; mkdir -p "$_ws/sub/deep"
printf 'repos: {}\n' > "$_ws/rnex.yaml"
[ "$(cd "$_ws/sub/deep" && find_workspace_dir)" = "$_ws" ] || { fail "Upward workspace discovery failed"; exit 1; }
printf 'repos: {}\n' > "$_T_TMP/ext.yaml"
_ext_found="$(CUSTOM_CONFIG="$_T_TMP/ext.yaml" try_find_workspace "$_T_TMP")"
[ "$_ext_found" = "$_T_TMP" ] || { fail "CUSTOM_CONFIG workspace resolution failed: $_ext_found"; exit 1; }
if (cd "$_T_TMP" && CUSTOM_CONFIG="" try_find_workspace >/dev/null 2>&1); then fail "Unrelated dir should fail discovery"; exit 1; fi
pass

run_test "workspace: sync stamp drift detection, auto-sync wrapper, and error propagation"
export NEXUS_DIR="$_ws" WORKSPACE_YAML="$_ws/rnex.yaml" WORKSPACE_LOCAL_YAML="$_ws/.local.rnex.yaml"
update_sync_stamp "$_ws"
[ -f "$_ws/.rnex/sync_stamp" ] || { fail "sync_stamp not created"; exit 1; }
rm -f "$_T_TMP/sync_called"
check_auto_sync "$_ws"
[ ! -f "$_T_TMP/sync_called" ] || { fail "check_auto_sync ran despite matching stamp"; exit 1; }

printf 'repos:\n  app: {}\n' > "$_ws/rnex.yaml"
check_auto_sync "$_ws"
grep -q "SYNC:-y --quiet" "$_T_TMP/sync_called" || { fail "check_auto_sync failed to trigger sync on drift"; exit 1; }

if (STUB_SYNC_RC=1 check_auto_sync "$_ws" 2>/dev/null); then
  fail "check_auto_sync must propagate sync failure"; exit 1
fi

_write_auto_sync_script "$_ws"
if [ ! -x "$_ws/.rnex/bin/rnex-auto-sync.sh" ] || ! grep -q "rnex.yaml" "$_ws/.rnex/bin/rnex-auto-sync.sh"; then
  fail "_write_auto_sync_script failed"; exit 1
fi
pass

_t_finish
