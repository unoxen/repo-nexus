#!/bin/sh
# shellcheck shell=sh
# ============================================================================
# plugins/cursor/tests/test_plugin.sh — Self-contained unit tests for cursor
# ============================================================================
set -e

PDIR="$(CDPATH='' cd -- "${0%/*}/.." 2>/dev/null && pwd -P)"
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

_field() {
  awk -v k="$1" '$0 ~ ("^" k ":[ \t]*") { sub("^" k ":[ \t]*", ""); gsub(/^["'\'']|["'\'']$/, ""); print; exit }' "$PDIR/plugin.yaml"
}

run_test "cursor: manifest schema, instruction asset, and no deprecated keys"
[ "$(_field name)" = "cursor" ] || { fail "name mismatch"; exit 1; }
[ "$(_field instruction_file)" = ".cursorrules" ] || { fail "instruction_file mismatch"; exit 1; }
[ "$(_field skill_dir)" = ".cursor/rules" ] || { fail "skill_dir mismatch"; exit 1; }
[ "$(_field hooks_file)" = ".cursor/hooks.json" ] || { fail "hooks_file mismatch"; exit 1; }
[ "$(_field hooks_mode)" = "standalone" ] || { fail "hooks_mode mismatch"; exit 1; }
[ "$(_field hooks_style)" = "flat" ] || { fail "hooks_style mismatch"; exit 1; }
[ "$(_field hooks_version)" = "1" ] || { fail "hooks_version mismatch"; exit 1; }
[ "$(_field ignore_file)" = ".cursorignore" ] || { fail "ignore_file mismatch"; exit 1; }
_inst="$PDIR/instructions/rnex-cursor-integration.md"
[ -s "$_inst" ] || { fail "Missing instruction file $_inst"; exit 1; }
if grep -Eq '^(plugin_id|skills_dir|instructions_file|extra_ignore):' "$PDIR/plugin.yaml"; then
  fail "Deprecated manifest key found"; exit 1
fi
pass

run_test "cursor: hooks/after_sync & before_plugin_disable invoke SDK with frontmatter & plugin guard"
_CWS="$_T_TMP/ws"; mkdir -p "$_CWS"
_EVENTS="$_T_TMP/events"
# shellcheck disable=SC2030
(
  export RNEX_ROOT="$_CWS" NEXUS_DIR="$_CWS"
  rnex_sdk_sync_frontmatter_instructions() { printf 'FM_SYNC:%s:%s:%s\n' "$1" "$2" "$3" > "$_EVENTS"; }
  rnex_sdk_sync_provider() { printf 'SYNC:%s:%s\n' "$1" "$2" >> "$_EVENTS"; }
  rnex_sdk_clean_frontmatter_instructions() { printf 'FM_CLEAN:%s:%s\n' "$1" "$2" >> "$_EVENTS"; }
  rnex_sdk_disable_provider() { printf 'DISABLE:%s:%s\n' "$1" "$2" >> "$_EVENTS"; }

  # shellcheck source=/dev/null
  . "$PDIR/hooks/after_sync.sh"
  grep -q "FM_SYNC:$_CWS:.cursor/rules/rnex-context.mdc:" "$_EVENTS" && \
  grep -q "alwaysApply: true" "$_EVENTS" && \
  grep -q "SYNC:$_CWS:cursor" "$_EVENTS" || exit 10

  # Cross-plugin disable invocation must no-op for non-cursor plugins
  : > "$_EVENTS"
  RNEX_PLUGIN_NAME="claude" sh -c '. "$1"' _ "$PDIR/hooks/before_plugin_disable.sh"
  [ ! -s "$_EVENTS" ] || exit 11

  # Matching disable removes frontmatter rules and delegates provider cleanup
  RNEX_PLUGIN_NAME="cursor"
  # shellcheck source=/dev/null
  . "$PDIR/hooks/before_plugin_disable.sh"
  grep -q "FM_CLEAN:$_CWS:.cursor/rules/rnex-context.mdc" "$_EVENTS" && \
  grep -q "DISABLE:$_CWS:cursor" "$_EVENTS" || exit 12
) || { fail "Cursor hook contract test failed ($?)"; exit 1; }
pass

_t_finish
