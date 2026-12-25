#!/bin/sh
# shellcheck shell=sh
# ============================================================================
# tests/smoke/test_smoke.sh — End-to-end integration smoke suite for ./rnex
# ============================================================================
set -e

DIR="$(CDPATH='' cd -- "${0%/*}/../.." 2>/dev/null && pwd -P)"
[ -x "$DIR/rnex" ] || DIR="$(CDPATH='' cd -- "$PWD" && pwd -P)"
RNEX_BIN="$DIR/rnex"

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

_SEED_RW="$_T_TMP/seed-api"
_SEED_RO="$_T_TMP/seed-docs"
for _sd in "$_SEED_RW" "$_SEED_RO"; do
  git init -q "$_sd"
  git -C "$_sd" config user.email "smoke@example.com"
  git -C "$_sd" config user.name "Smoke"
  printf '# %s\nOverview doc.\n' "${_sd##*/}" > "$_sd/README.md"
  git -C "$_sd" add README.md
  git -C "$_sd" commit -q -m "init"
done

_WS="$_T_TMP/ws"
mkdir -p "$_WS/docs"
git init -q "$_WS"
git -C "$_WS" config user.email "smoke@example.com"
git -C "$_WS" config user.name "Smoke"
printf '# Meta Workspace\nTop readme.\n' > "$_WS/README.md"
printf '# Architecture\nSystem overview.\n' > "$_WS/docs/arch.md"

run_test "smoke: init, repo add/clone/list/exec, sync, llm-wiki ingest, and disable E2E"
(
  cd "$_WS" || exit 1
  "$RNEX_BIN" --version | grep -q '^rnex ' || exit 10
  "$RNEX_BIN" init -y --claude --vscode --llm-wiki >/dev/null || exit 11
  [ -f "$_WS/rnex.yaml" ] && [ -f "$_WS/CLAUDE.md" ] && [ -f "$_WS/.rnex/ai-instructions.md" ] || exit 12

  "$RNEX_BIN" repo add api "file://$_SEED_RW" >/dev/null || exit 13
  "$RNEX_BIN" repo add docs-ref "file://$_SEED_RO" --readonly >/dev/null || exit 14
  "$RNEX_BIN" clone -y >/dev/null || exit 15
  "$RNEX_BIN" list | grep -q 'api' && "$RNEX_BIN" list | grep -q 'docs-ref' || exit 16

  _bt="\`"
  grep -q 'repos/api' "$_WS/rnex.code-workspace" && \
  grep -q 'repos/docs-ref' "$_WS/rnex.code-workspace" && \
  grep -q "${_bt}repos/docs-ref${_bt} | ${_bt}read-only${_bt}" "$_WS/.rnex/repos-instructions.md" || exit 17

  if "$RNEX_BIN" repo exec api -- false >/dev/null 2>&1; then exit 18; fi
  "$RNEX_BIN" exec -- pwd | grep -q 'repos/api' || exit 19

  "$RNEX_BIN" plugin llm-wiki ingest -q >/dev/null || exit 20
  [ -f "$_WS/.rnex/wiki/index.md" ] && [ -f "$_WS/.rnex/wiki/log.md" ] || exit 21

  "$RNEX_BIN" plugin disable claude >/dev/null || exit 22
  [ ! -e "$_WS/CLAUDE.md" ] && [ -f "$_WS/AGENTS.md" ] || exit 23
) || { fail "Core/plugin E2E smoke flow failed ($?)"; exit 1; }
pass

run_test "smoke: git.hooks wrapper installation, execution, and --ignore-hooks bypass"
(
  cd "$_WS" || exit 1
  awk '
    /^[[:space:]]*pre-commit:[[:space:]]*\[\][[:space:]]*$/ {
      print "    pre-commit:"
      print "      - \"touch .rnex/smoke_hook_ran\""
      next
    }
    { print }
  ' "$_WS/rnex.yaml" > "$_WS/rnex.yaml.tmp" && mv "$_WS/rnex.yaml.tmp" "$_WS/rnex.yaml"
  grep -q 'touch \.rnex/smoke_hook_ran' "$_WS/rnex.yaml" || exit 30

  "$RNEX_BIN" --ignore-hooks sync -y >/dev/null || exit 31
  [ -x "$_WS/.git/hooks/pre-commit" ] && [ ! -e "$_WS/.rnex/smoke_hook_ran" ] || exit 32

  git add README.md
  PATH="$DIR:$PATH" git commit -q -m "smoke commit" || exit 33
  [ -f "$_WS/.rnex/smoke_hook_ran" ] || exit 34
) || { fail "Git hook E2E flow failed ($?)"; exit 1; }
pass

_t_finish
