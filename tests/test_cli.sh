#!/bin/sh
# shellcheck shell=sh
# ============================================================================
# tests/test_cli.sh — Main test runner for Repo Nexus test suites
# ============================================================================
# Architectural Layer: Quality Assurance / Test Automation Framework
# Design Pattern: Test Runner & Aggregator (Template Method)
# Responsibilities:
#   - Discovers and executes core and per-plugin test suites in isolated sandboxes.
#   - Supports selective execution (e.g., 'core', 'plugins', '01', 'claude').
#   - Aggregates PASS/FAIL metrics across all executed suites and enforces
#     non-zero exit status on any suite crash or silent zero-test exit.
# ============================================================================
set -e

DIR="$(cd "$(dirname "$0")/.." && pwd)"
export DIR

# Source shared test helper
# shellcheck source=tests/test_helper.sh
. "$DIR/tests/test_helper.sh"

SUITES_DIR="$DIR/tests/suites"
PLUGINS_DIR="$DIR/plugins"

_NL="
"

_append_line() {
  _al_cur="$1"
  _al_item="$2"
  if [ -z "$_al_cur" ]; then
    printf '%s' "$_al_item"
  else
    printf '%s%s%s' "$_al_cur" "$_NL" "$_al_item"
  fi
}

CORE_SUITES=""
for _c_test in "$SUITES_DIR"/[0-9]*_*.sh; do
  [ -f "$_c_test" ] || continue
  CORE_SUITES="$(_append_line "$CORE_SUITES" "$_c_test")"
done

PLUGIN_SUITES=""
for _p_test in "$PLUGINS_DIR"/*/tests/test_plugin.sh; do
  [ -f "$_p_test" ] || continue
  PLUGIN_SUITES="$(_append_line "$PLUGIN_SUITES" "$_p_test")"
done

# Resolve suites to run (all suites by default, or specific suites if arguments provided)
SUITES=""
if [ $# -gt 0 ]; then
  for arg in "$@"; do
    case "$arg" in
      core)
        SUITES="$(_append_line "$SUITES" "$CORE_SUITES")"
        ;;
      plugins|plugin)
        SUITES="$(_append_line "$SUITES" "$PLUGIN_SUITES")"
        ;;
      *.sh)
        if [ -f "$arg" ]; then
          SUITES="$(_append_line "$SUITES" "$arg")"
        elif [ -f "$SUITES_DIR/$arg" ]; then
          SUITES="$(_append_line "$SUITES" "$SUITES_DIR/$arg")"
        elif [ -f "$PLUGINS_DIR/$arg" ]; then
          SUITES="$(_append_line "$SUITES" "$PLUGINS_DIR/$arg")"
        else
          echo "Error: Test suite '$arg' not found." >&2
          exit 1
        fi
        ;;
      *)
        # Check core suites by prefix match
        _match="$(find "$SUITES_DIR" -name "${arg}*.sh" 2>/dev/null | LC_ALL=C sort | head -n1)"
        if [ -n "$_match" ] && [ -f "$_match" ]; then
          SUITES="$(_append_line "$SUITES" "$_match")"
        # Check plugin suite by exact or prefix match
        elif [ -f "$PLUGINS_DIR/$arg/tests/test_plugin.sh" ]; then
          SUITES="$(_append_line "$SUITES" "$PLUGINS_DIR/$arg/tests/test_plugin.sh")"
        else
          _pmatch="$(find "$PLUGINS_DIR" -maxdepth 1 -name "${arg}*" 2>/dev/null | LC_ALL=C sort | head -n1)"
          if [ -n "$_pmatch" ] && [ -f "$_pmatch/tests/test_plugin.sh" ]; then
            SUITES="$(_append_line "$SUITES" "$_pmatch/tests/test_plugin.sh")"
          else
            echo "Error: Test suite matching '$arg' not found in $SUITES_DIR or $PLUGINS_DIR." >&2
            exit 1
          fi
        fi
        ;;
    esac
  done
else
  SUITES="$(_append_line "$CORE_SUITES" "$PLUGIN_SUITES")"
fi

# Runner-owned temp dir for logs, metrics, and PID tracking (cleaned on exit/signal)
_RUNNER_TMP="$(mktemp -d)"
_CHILD_PIDS=""
_cleanup_runner() {
  for _cpid in $_CHILD_PIDS; do
    kill "$_cpid" 2>/dev/null || true
  done
  rm -rf "${_RUNNER_TMP:?}"
  if [ -n "${TEST_TMP:-}" ]; then
    rm -rf "${TEST_TMP:?}"
  fi
}
trap '_cleanup_runner' EXIT INT TERM

# Materialize validated suite list into indexed files so paths with spaces are safe
_suite_count=0
while IFS= read -r _suite || [ -n "$_suite" ]; do
  [ -n "$_suite" ] || continue
  [ -f "$_suite" ] || continue
  _suite_count=$((_suite_count + 1))
  printf '%s' "$_suite" > "$_RUNNER_TMP/suite.$_suite_count.path"
done <<EOF_SUITES
$SUITES
EOF_SUITES

if [ "$_suite_count" -eq 0 ]; then
  echo "Error: No test suites selected." >&2
  exit 1
fi

_run_isolated_suite() {
  _ris_suite="$1"
  _ris_metric="$2"
  (
    _iso_tmp="$(mktemp -d)"
    export TEST_TMP="$_iso_tmp"
    export TEST_METRICS_FILE="$_ris_metric"
    export _STANDALONE_RUN=1
    trap 'rm -rf "${_iso_tmp:?}"' EXIT INT TERM
    sh "$_ris_suite"
  )
}

_collect_suite_result() {
  _csr_suite="$1"
  _csr_metric="$2"
  _csr_rc="$3"

  if [ -f "$_csr_metric" ] && [ -s "$_csr_metric" ]; then
    read -r _m_tot _m_pass _m_fail < "$_csr_metric"
    TOTAL=$((TOTAL + _m_tot))
    PASS=$((PASS + _m_pass))
    FAIL=$((FAIL + _m_fail))
    if [ "$_csr_rc" -ne 0 ] && [ "$_m_fail" -eq 0 ]; then
      TOTAL=$((TOTAL + 1))
      FAIL=$((FAIL + 1))
      echo "  [✗] FAILED: Suite $_csr_suite exited with status $_csr_rc (after reporting $_m_pass/$_m_tot passed)"
    elif [ "$_m_tot" -eq 0 ]; then
      TOTAL=$((TOTAL + 1))
      FAIL=$((FAIL + 1))
      echo "  [✗] FAILED: Suite $_csr_suite reported 0 tests"
    fi
  else
    TOTAL=$((TOTAL + 1))
    FAIL=$((FAIL + 1))
    echo "  [✗] FAILED: Suite $_csr_suite exited with status $_csr_rc without reporting test metrics"
  fi
}

PASS=0
FAIL=0
TOTAL=0

if [ "$_suite_count" -le 1 ] || [ "${RNEX_TEST_PARALLEL:-1}" -eq 0 ]; then
  # Single suite or forced sequential: still isolate each suite in its own subshell + TEST_TMP
  _idx=1
  while [ "$_idx" -le "$_suite_count" ]; do
    _cur_suite="$(cat "$_RUNNER_TMP/suite.$_idx.path")"
    _cur_metric="$_RUNNER_TMP/suite.$_idx.metric"
    _exit_rc=0
    _run_isolated_suite "$_cur_suite" "$_cur_metric" || _exit_rc=$?
    _collect_suite_result "$_cur_suite" "$_cur_metric" "$_exit_rc"
    _idx=$((_idx + 1))
  done
else
  # Multi-suite parallel execution: execute concurrently in isolated subshells
  _idx=1
  while [ "$_idx" -le "$_suite_count" ]; do
    _cur_suite="$(cat "$_RUNNER_TMP/suite.$_idx.path")"
    _cur_log="$_RUNNER_TMP/suite.$_idx.log"
    _cur_metric="$_RUNNER_TMP/suite.$_idx.metric"

    _run_isolated_suite "$_cur_suite" "$_cur_metric" > "$_cur_log" 2>&1 &
    _sub_pid=$!
    printf '%s' "$_sub_pid" > "$_RUNNER_TMP/suite.$_idx.pid"
    _CHILD_PIDS="${_CHILD_PIDS:+$_CHILD_PIDS }$_sub_pid"

    _idx=$((_idx + 1))
  done

  # Collect results deterministically in submission order
  _idx=1
  while [ "$_idx" -le "$_suite_count" ]; do
    _cur_suite="$(cat "$_RUNNER_TMP/suite.$_idx.path")"
    _cur_log="$_RUNNER_TMP/suite.$_idx.log"
    _cur_metric="$_RUNNER_TMP/suite.$_idx.metric"
    _cur_pid="$(cat "$_RUNNER_TMP/suite.$_idx.pid")"

    _exit_rc=0
    wait "$_cur_pid" 2>/dev/null || _exit_rc=$?

    if [ -f "$_cur_log" ]; then
      cat "$_cur_log"
    fi

    _collect_suite_result "$_cur_suite" "$_cur_metric" "$_exit_rc"
    _idx=$((_idx + 1))
  done
fi

report_results
