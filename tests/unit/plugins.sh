#!/bin/sh
# shellcheck shell=sh
# ============================================================================
# tests/unit/plugins.sh — Isolated unit tests for lib/plugins.sh
# ============================================================================
set -e

DIR="$(CDPATH='' cd -- "${0%/*}/../.." 2>/dev/null && pwd -P)"
[ -f "$DIR/lib/plugins.sh" ] || DIR="$(CDPATH='' cd -- "$PWD" && pwd -P)"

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

# Local stubs isolating lib/plugins.sh
log_ok() { :; }
log_info() { :; }
log_warn() { :; }
log_err() { printf '[✗] %s\n' "$1" >&2; }
die() { printf '[✗] %s\n' "$1" >&2; exit 1; }
rnex_validate_safe_identifier() { case "$1" in ''|*[!A-Za-z0-9._-]*|*..*|-*) return 1 ;; *) return 0 ;; esac; }
rnex_is_path_within_root() { case "$1" in "${2%/}"/*) return 0 ;; *) return 1 ;; esac; }
resolve_path() { printf '%s' "$1"; }
strip_trailing_slashes() { _sts="${1:-}"; while [ "${_sts%/}" != "$_sts" ]; do _sts="${_sts%/}"; done; printf '%s' "$_sts"; }
normalize_rel_path() { printf '%s' "${1#./}"; }
clean_plugin_user_skills() { :; }
run_plugin_hook() { printf '%s:%s\n' "$1" "$2" >> "$_T_TMP/hooks_ran"; }
yaml_list_plugins() { printf '%s' "${STUB_PLUGINS:-}"; }
rnex_plugins_list_ordered_active() { printf '%s' "${STUB_PLUGINS:-}"; }
yaml_plugin_enabled() { case "${STUB_ENABLED:-}" in *"$1"*) return 0 ;; *) return 1 ;; esac; }
yaml_get_plugin_config() {
  if [ "$1" = "over" ] && [ "$2" = "path" ]; then printf '%s' "${STUB_OVER_PATH:-}"; return 0; fi
  [ "$1" = "ext" ] && [ "$2" = "path" ] && printf '%s' "${STUB_EXT_PATH:-}" || true
}
yaml_plugin_get() { yaml_get_plugin_config "$@"; }
yaml_get_repos_dir() { printf 'repos'; }

# shellcheck source=lib/plugins.sh
. "$DIR/lib/plugins.sh"

_PWS="$_T_TMP/ws"
_BUILTIN="$_T_TMP/builtin-plugins"
mkdir -p "$_PWS/plugins/over" "$_BUILTIN/over" "$_BUILTIN/core-p/commands" "$_PWS/ext-p/hooks"
# shellcheck disable=SC2031
export NEXUS_DIR="$_PWS" RNEX_ROOT="$_PWS" SCRIPT_LOCATION="$_T_TMP" RNEX_PLUGINS_DIR="$_BUILTIN"
printf 'name: over\nversion: 1.0.0\ndescription: builtin\n' > "$_BUILTIN/over/plugin.yaml"
printf 'name: over\nversion: 2.0.0\ndescription: local-override\n' > "$_PWS/plugins/over/plugin.yaml"
printf 'name: core-p\nversion: 0.5.0\ncommands:\n  hello:\n    description: hi\n' > "$_BUILTIN/core-p/plugin.yaml"
printf '#!/bin/sh\necho "CMD:$*"\n' > "$_BUILTIN/core-p/commands/hello.sh"; chmod +x "$_BUILTIN/core-p/commands/hello.sh"

run_test "plugins: resolution priority, built-in classification, fields, and placeholders"
STUB_OVER_PATH="plugins/over"
[ "$(plugin_resolve_dir "over")" = "$_PWS/plugins/over" ] || { fail "Explicit path override did not win Priority 1"; exit 1; }
[ "$(plugin_get_version "over")" = "2.0.0" ] || { fail "plugin_get_version failed"; exit 1; }
STUB_OVER_PATH=""
[ "$(plugin_resolve_dir "over")" = "$_BUILTIN/over" ] || { fail "Built-in Priority 2 failed"; exit 1; }
_plugin_is_builtin "core-p" "$_BUILTIN/core-p" || { fail "_plugin_is_builtin failed for built-in"; exit 1; }
if _plugin_is_builtin "ext" "$_PWS/ext-p"; then fail "External plugin marked built-in"; exit 1; fi
[ "$(plugin_resolve_placeholders "core-p" "$_BUILTIN/core-p" "{plugin_dir}/{reposDir}/sub")" = ".rnex/plugins/core-p/repos/sub" ] || {
  fail "Placeholder substitution failed"; exit 1
}
pass

run_test "plugins: sync_plugins stale purge, disabled cleanup, and validator trust boundary"
_NL='
'
STUB_PLUGINS="core-p${_NL}ext${_NL}"
STUB_ENABLED="core-p ext"
STUB_EXT_PATH="ext-p"
printf 'name: ext\nversion: 0.1.0\n' > "$_PWS/ext-p/plugin.yaml"
printf '#!/bin/sh\ntouch "%s/ext_val_ran"\nexit 0\n' "$_PWS" > "$_PWS/ext-p/hooks/validate_config.sh"
chmod +x "$_PWS/ext-p/hooks/validate_config.sh"

if (RNEX_IGNORE_HOOKS=1 validate_configured_plugins); then :; else fail "Validator failed unexpectedly"; exit 1; fi
[ ! -e "$_PWS/ext_val_ran" ] || { fail "External validate_config.sh ran under RNEX_IGNORE_HOOKS=1"; exit 1; }

# Unknown plugin fails validate_configured_plugins
STUB_PLUGINS="core-p${_NL}missing-plug${_NL}"; STUB_ENABLED="core-p missing-plug"
if validate_configured_plugins 2>/dev/null; then fail "Unknown plugin should fail validation"; exit 1; fi

# Sync copies core-p and purges stale orphan scope
STUB_PLUGINS="core-p${_NL}"; STUB_ENABLED="core-p"
mkdir -p "$_PWS/.rnex/plugins/stale-p"
sync_plugins
[ -f "$_PWS/.rnex/plugins/core-p/plugin.yaml" ] && [ ! -d "$_PWS/.rnex/plugins/stale-p" ] || {
  fail "sync_plugins failed scope sync or stale purge"; exit 1
}
_out="$(run_plugin_command "core-p" "hello" "world")"
[ "$_out" = "CMD:world" ] || { fail "run_plugin_command output mismatch: $_out"; exit 1; }
if (run_plugin_command "core-p" "../evil" 2>/dev/null); then fail "Traversal command accepted"; exit 1; fi
pass

_t_finish
