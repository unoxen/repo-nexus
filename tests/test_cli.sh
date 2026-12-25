#!/bin/sh
# shellcheck shell=sh
# ============================================================================
# tests/test_cli.sh — Self-contained modular test runner for Repo Nexus
# ============================================================================
# Supports:
#   ./tests/test_cli.sh                  # All unit modules + plugins + smoke
#   ./tests/test_cli.sh core             # Core module unit suites (tests/unit/*.sh)
#   ./tests/test_cli.sh plugins          # All plugin unit suites (plugins/*/tests/test_plugin.sh)
#   ./tests/test_cli.sh smoke            # End-to-end integration smoke suite
#   ./tests/test_cli.sh --module <id>    # Run one module (e.g. yaml, sdk, plugin-vscode, smoke)
#   ./tests/test_cli.sh <name>           # Run module by name or path
#   ./tests/test_cli.sh --list-modules   # Print supported module IDs
# Environment:
#   RNEX_TEST_PARALLEL=0|1 (default 1)   RNEX_TEST_JOBS=<n> (default 4)
# ============================================================================
set -e

DIR="$(CDPATH='' cd -- "${0%/*}/.." 2>/dev/null && pwd -P)"
[ -x "$DIR/rnex" ] || DIR="$(CDPATH='' cd -- "$PWD" && pwd -P)"
export DIR

UNIT_DIR="$DIR/tests/unit"
SMOKE_TEST="$DIR/tests/smoke/test_smoke.sh"
PLUGINS_DIR="$DIR/plugins"

_NL="
"

_append_unique_line() {
  _aul_cur="$1"; _aul_item="$2"
  case "$_NL$_aul_cur$_NL" in
    *"$_NL$_aul_item$_NL"*) printf '%s' "$_aul_cur" ;;
    *)
      if [ -z "$_aul_cur" ]; then
        printf '%s' "$_aul_item"
      else
        printf '%s%s%s' "$_aul_cur" "$_NL" "$_aul_item"
      fi
      ;;
  esac
}

_list_unit_suites() {
  for _u in "$UNIT_DIR"/*.sh; do
    [ -f "$_u" ] && printf '%s\n' "$_u"
  done
}

_list_plugin_suites() {
  for _p in "$PLUGINS_DIR"/*/tests/test_plugin.sh; do
    [ -f "$_p" ] && printf '%s\n' "$_p"
  done
}

_list_module_ids() {
  for _u in "$UNIT_DIR"/*.sh; do
    [ -f "$_u" ] || continue
    _ub="${_u##*/}"
    printf '%s\n' "${_ub%.sh}"
  done
  for _p in "$PLUGINS_DIR"/*/tests/test_plugin.sh; do
    [ -f "$_p" ] || continue
    _pd="${_p%/tests/test_plugin.sh}"
    printf 'plugin-%s\n' "${_pd##*/}"
  done
  [ -f "$SMOKE_TEST" ] && printf 'smoke\n'
  return 0
}

_resolve_module_path() {
  _rmp_id="$1"
  case "$_rmp_id" in
    core|yaml|workspace|repos|plugins|sdk|ai|hooks|commands|scripts)
      [ -f "$UNIT_DIR/${_rmp_id}.sh" ] && { printf '%s' "$UNIT_DIR/${_rmp_id}.sh"; return 0; }
      ;;
    plugin-*)
      _rmp_p="${_rmp_id#plugin-}"
      [ -f "$PLUGINS_DIR/$_rmp_p/tests/test_plugin.sh" ] && { printf '%s' "$PLUGINS_DIR/$_rmp_p/tests/test_plugin.sh"; return 0; }
      ;;
    smoke)
      [ -f "$SMOKE_TEST" ] && { printf '%s' "$SMOKE_TEST"; return 0; }
      ;;
  esac
  return 1
}

CORE_SUITES="$(_list_unit_suites)"
PLUGIN_SUITES="$(_list_plugin_suites)"

SUITES=""
if [ $# -gt 0 ]; then
  while [ $# -gt 0 ]; do
    _arg="$1"; shift
    case "$_arg" in
      --list-modules)
        _list_module_ids
        exit 0
        ;;
      --module)
        [ $# -gt 0 ] || { printf 'Error: --module requires a module id.\n' >&2; exit 1; }
        _mod_id="$1"; shift
        _mod_path="$(_resolve_module_path "$_mod_id" || true)"
        [ -n "$_mod_path" ] || { printf 'Error: Unknown module "%s".\n' "$_mod_id" >&2; exit 1; }
        SUITES="$(_append_unique_line "$SUITES" "$_mod_path")"
        ;;
      --module=*)
        _mod_id="${_arg#--module=}"
        _mod_path="$(_resolve_module_path "$_mod_id" || true)"
        [ -n "$_mod_path" ] || { printf 'Error: Unknown module "%s".\n' "$_mod_id" >&2; exit 1; }
        SUITES="$(_append_unique_line "$SUITES" "$_mod_path")"
        ;;
      core)
        while IFS= read -r _s || [ -n "$_s" ]; do [ -n "$_s" ] && SUITES="$(_append_unique_line "$SUITES" "$_s")"; done <<EOF_C
$CORE_SUITES
EOF_C
        ;;
      plugins|plugin)
        while IFS= read -r _s || [ -n "$_s" ]; do [ -n "$_s" ] && SUITES="$(_append_unique_line "$SUITES" "$_s")"; done <<EOF_P
$PLUGIN_SUITES
EOF_P
        ;;
      smoke)
        [ -f "$SMOKE_TEST" ] || { printf 'Error: Smoke suite missing at %s\n' "$SMOKE_TEST" >&2; exit 1; }
        SUITES="$(_append_unique_line "$SUITES" "$SMOKE_TEST")"
        ;;
      *.sh)
        if [ -f "$_arg" ]; then
          SUITES="$(_append_unique_line "$SUITES" "$_arg")"
        elif [ -f "$UNIT_DIR/$_arg" ]; then
          SUITES="$(_append_unique_line "$SUITES" "$UNIT_DIR/$_arg")"
        else
          printf 'Error: Test suite "%s" not found.\n' "$_arg" >&2
          exit 1
        fi
        ;;
      *)
        _mod_path="$(_resolve_module_path "$_arg" || true)"
        if [ -n "$_mod_path" ]; then
          SUITES="$(_append_unique_line "$SUITES" "$_mod_path")"
        elif [ -f "$PLUGINS_DIR/$_arg/tests/test_plugin.sh" ]; then
          SUITES="$(_append_unique_line "$SUITES" "$PLUGINS_DIR/$_arg/tests/test_plugin.sh")"
        else
          _pmatch="$(find "$PLUGINS_DIR" -maxdepth 1 -name "${_arg}*" 2>/dev/null | LC_ALL=C sort | head -n1 || true)"
          if [ -n "$_pmatch" ] && [ -f "$_pmatch/tests/test_plugin.sh" ]; then
            SUITES="$(_append_unique_line "$SUITES" "$_pmatch/tests/test_plugin.sh")"
          else
            printf 'Error: Test suite or module matching "%s" not found.\n' "$_arg" >&2
            exit 1
          fi
        fi
        ;;
    esac
  done
else
  while IFS= read -r _s || [ -n "$_s" ]; do [ -n "$_s" ] && SUITES="$(_append_unique_line "$SUITES" "$_s")"; done <<EOF_ALL_C
$CORE_SUITES
EOF_ALL_C
  while IFS= read -r _s || [ -n "$_s" ]; do [ -n "$_s" ] && SUITES="$(_append_unique_line "$SUITES" "$_s")"; done <<EOF_ALL_P
$PLUGIN_SUITES
EOF_ALL_P
  [ -f "$SMOKE_TEST" ] && SUITES="$(_append_unique_line "$SUITES" "$SMOKE_TEST")"
fi

_RUNNER_TMP="$(mktemp -d)"
_ACTIVE_PIDS=""
_cleanup_runner() {
  for _cpid in $_ACTIVE_PIDS; do
    kill "$_cpid" 2>/dev/null || true
  done
  rm -rf "${_RUNNER_TMP:?}"
}
trap '_cleanup_runner' EXIT INT TERM

_suite_count=0
while IFS= read -r _suite || [ -n "$_suite" ]; do
  [ -n "$_suite" ] && [ -f "$_suite" ] || continue
  _suite_count=$((_suite_count + 1))
  printf '%s' "$_suite" > "$_RUNNER_TMP/suite.$_suite_count.path"
done <<EOF_SUITES
$SUITES
EOF_SUITES

if [ "$_suite_count" -eq 0 ]; then
  printf 'Error: No test suites selected.\n' >&2
  exit 1
fi

_run_isolated_suite() {
  _ris_suite="$1"; _ris_metric="$2"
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
  _csr_suite="$1"; _csr_metric="$2"; _csr_rc="$3"
  if [ -f "$_csr_metric" ] && [ -s "$_csr_metric" ]; then
    read -r _m_tot _m_pass _m_fail < "$_csr_metric"
    TOTAL=$((TOTAL + _m_tot))
    PASS=$((PASS + _m_pass))
    FAIL=$((FAIL + _m_fail))
    if [ "$_csr_rc" -ne 0 ] && [ "$_m_fail" -eq 0 ]; then
      TOTAL=$((TOTAL + 1)); FAIL=$((FAIL + 1))
      printf '  [✗] FAILED: Suite %s exited %d after %d/%d passed\n' "$_csr_suite" "$_csr_rc" "$_m_pass" "$_m_tot" >&2
    elif [ "$_m_tot" -eq 0 ]; then
      TOTAL=$((TOTAL + 1)); FAIL=$((FAIL + 1))
      printf '  [✗] FAILED: Suite %s reported 0 tests\n' "$_csr_suite" >&2
    fi
  else
    TOTAL=$((TOTAL + 1)); FAIL=$((FAIL + 1))
    printf '  [✗] FAILED: Suite %s exited %d without reporting metrics\n' "$_csr_suite" "$_csr_rc" >&2
  fi
}

PASS=0; FAIL=0; TOTAL=0
_jobs="${RNEX_TEST_JOBS:-4}"
case "$_jobs" in ''|*[!0-9]*|0) _jobs=4 ;; esac

if [ "$_suite_count" -le 1 ] || [ "${RNEX_TEST_PARALLEL:-1}" -eq 0 ]; then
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
  # Bounded worker batching so CI runners are never oversubscribed
  _batch_start=1
  while [ "$_batch_start" -le "$_suite_count" ]; do
    _batch_end=$((_batch_start + _jobs - 1))
    [ "$_batch_end" -le "$_suite_count" ] || _batch_end="$_suite_count"

    _idx="$_batch_start"
    _ACTIVE_PIDS=""
    while [ "$_idx" -le "$_batch_end" ]; do
      _cur_suite="$(cat "$_RUNNER_TMP/suite.$_idx.path")"
      _cur_log="$_RUNNER_TMP/suite.$_idx.log"
      _cur_metric="$_RUNNER_TMP/suite.$_idx.metric"

      _run_isolated_suite "$_cur_suite" "$_cur_metric" > "$_cur_log" 2>&1 &
      _sub_pid=$!
      printf '%s' "$_sub_pid" > "$_RUNNER_TMP/suite.$_idx.pid"
      _ACTIVE_PIDS="${_ACTIVE_PIDS:+$_ACTIVE_PIDS }$_sub_pid"
      _idx=$((_idx + 1))
    done

    _idx="$_batch_start"
    while [ "$_idx" -le "$_batch_end" ]; do
      _cur_suite="$(cat "$_RUNNER_TMP/suite.$_idx.path")"
      _cur_log="$_RUNNER_TMP/suite.$_idx.log"
      _cur_metric="$_RUNNER_TMP/suite.$_idx.metric"
      _cur_pid="$(cat "$_RUNNER_TMP/suite.$_idx.pid")"

      _exit_rc=0
      wait "$_cur_pid" 2>/dev/null || _exit_rc=$?
      [ -f "$_cur_log" ] && cat "$_cur_log"
      _collect_suite_result "$_cur_suite" "$_cur_metric" "$_exit_rc"
      _idx=$((_idx + 1))
    done
    _ACTIVE_PIDS=""
    _batch_start=$((_batch_end + 1))
  done
fi

printf '\n====================================\n'
if [ "$FAIL" -eq 0 ] && [ "$TOTAL" -gt 0 ]; then
  printf '  All %d Automated Tests Passed! ✓\n' "$TOTAL"
  printf '====================================\n'
  exit 0
fi
printf '  %d/%d Passed, %d FAILED\n' "$PASS" "$TOTAL" "$FAIL"
printf '====================================\n'
exit 1
