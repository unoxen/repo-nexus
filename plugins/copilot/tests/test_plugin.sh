#!/bin/sh
# shellcheck shell=sh
# ============================================================================
# plugins/copilot/tests/test_plugin.sh — Self-contained unit tests for copilot
# ============================================================================
set -e

PDIR="$(CDPATH='' cd -- "${0%/*}/.." 2>/dev/null && pwd -P)"
_T_TOT=0; _T_PASS=0; _T_FAIL=0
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

run_test "copilot: manifest schema, dual_command hooks v1 contract, and no deprecated keys"
[ "$(_field name)" = "copilot" ] || { fail "name mismatch"; exit 1; }
[ "$(_field instruction_file)" = ".github/copilot-instructions.md" ] || { fail "instruction_file mismatch"; exit 1; }
[ "$(_field skill_dir)" = ".github/skills" ] || { fail "skill_dir mismatch"; exit 1; }
[ "$(_field hooks_file)" = ".github/hooks/rnex.json" ] || { fail "hooks_file mismatch"; exit 1; }
[ "$(_field hooks_mode)" = "standalone" ] || { fail "hooks_mode mismatch"; exit 1; }
[ "$(_field hooks_style)" = "dual_command" ] || { fail "hooks_style mismatch"; exit 1; }
[ "$(_field hooks_version)" = "1" ] || { fail "hooks_version mismatch"; exit 1; }
case " $(_field hooks_events) " in
  *" SessionStart:sessionStart "*) ;;
  *) fail "hooks_events missing SessionStart:sessionStart mapping"; exit 1 ;;
esac
grep -Eq '^[[:space:]]+skills:[[:space:]]*true$' "$PDIR/plugin.yaml" || { fail "Missing config_defaults.skills: true"; exit 1; }
if grep -Eq '^(plugin_id|skills_dir|instructions_file|extra_ignore):' "$PDIR/plugin.yaml"; then
  fail "Deprecated manifest key found"; exit 1
fi
pass

run_test "copilot: instruction asset exists cleanly without CRLF"
_inst="$PDIR/instructions/rnex-copilot-integration.md"
[ -s "$_inst" ] || { fail "Missing instruction file $_inst"; exit 1; }
grep -q 'instructions/rnex-copilot-integration\.md' "$PDIR/plugin.yaml" || { fail "Manifest missing instructions mapping"; exit 1; }
if LC_ALL=C grep -q "$(printf '\r')" "$PDIR/plugin.yaml" "$_inst"; then
  fail "CRLF line endings found"; exit 1
fi
pass

_t_finish
