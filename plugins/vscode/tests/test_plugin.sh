#!/bin/sh
# shellcheck shell=sh
# ============================================================================
# plugins/vscode/tests/test_plugin.sh — Self-contained unit tests for vscode
# ============================================================================
set -e

PDIR="$(CDPATH='' cd -- "${0%/*}/.." 2>/dev/null && pwd -P)"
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

# ---- Self-contained SDK stubs ----------------------------------------------
_reset_stubs() {
  STUB_PLUG_EN=0
  STUB_CFG_ENABLED="" ; STUB_CFG_ENABLED_RC=1
  STUB_MAP_RC=1
  STUB_HAS_LEGACY_EN=1
  STUB_NAME="" ; STUB_NAME_RC=1
  STUB_IRO="" ; STUB_IRO_RC=1
  STUB_SETTINGS_JSON="" ; STUB_SETTINGS_RC=1
  STUB_HAS_FOLDERS=1
  STUB_FOLDERS_REC="" ; STUB_FOLDERS_RC=0
  STUB_FOLDERS_LOCAL=1
  STUB_REPOS_META=""
  STUB_GI_CALLS=""
}

rnex_sdk_get_workspace_root() { printf '%s' "${1:-$_WS}"; }
rnex_sdk_mktemp_in() { mktemp "${1%/}/${2:-.tmp}.XXXXXX"; }
rnex_sdk_atomic_write() { mv -f "$2" "$1"; }
rnex_sdk_with_lock() { shift 3; "$@"; }
rnex_sdk_plugin_is_enabled() { return "${STUB_PLUG_EN:-0}"; }
rnex_sdk_plugin_has_config() {
  shift 2
  case "$*" in
    "codeWorkspace enabled") return "${STUB_HAS_LEGACY_EN:-1}" ;;
    "folders")               return "${STUB_HAS_FOLDERS:-1}" ;;
  esac
  return 1
}
rnex_sdk_plugin_validate_config_map() { return "${STUB_MAP_RC:-1}"; }
rnex_sdk_plugin_get_config_scalar() {
  shift 2
  case "$*" in
    "enabled")                          printf '%s' "$STUB_CFG_ENABLED"; return "$STUB_CFG_ENABLED_RC" ;;
    "codeWorkspace name")               printf '%s' "$STUB_NAME"; return "$STUB_NAME_RC" ;;
    "codeWorkspace includeReadonlyRepos") printf '%s' "$STUB_IRO"; return "$STUB_IRO_RC" ;;
  esac
  return 1
}
rnex_sdk_plugin_get_config_json() { printf '%s' "$STUB_SETTINGS_JSON"; return "${STUB_SETTINGS_RC:-1}"; }
rnex_sdk_plugin_get_config_seq_records() { printf '%s' "$STUB_FOLDERS_REC"; return "${STUB_FOLDERS_RC:-0}"; }
rnex_sdk_plugin_config_is_local() { return "${STUB_FOLDERS_LOCAL:-1}"; }
rnex_sdk_validate_rel_path() {
  case "${2:-}" in
    ''|/*|.|..|../*|*/../*|*/..) return 1 ;;
    *) return 0 ;;
  esac
}
rnex_sdk_list_repos_metadata() { printf '%s' "$STUB_REPOS_META"; }
rnex_sdk_register_gitignore_entries() { shift 2; STUB_GI_CALLS="${STUB_GI_CALLS}REG:$*;"; }
rnex_sdk_unregister_gitignore_entries() { STUB_GI_CALLS="${STUB_GI_CALLS}UNREG;"; }

# shellcheck source=plugins/vscode/lib/utils.sh
. "$PDIR/lib/utils.sh"
# shellcheck source=plugins/vscode/lib/helpers.sh
. "$PDIR/lib/helpers.sh"

_WS="$_T_TMP/ws"
mkdir -p "$_WS/repos/rw-repo" "$_WS/repos/ro-repo" "$_WS/repos/disabled-repo"

run_test "vscode: manifest, JSON escaping, name normalization, and strict bool parsing"
grep -q '^name: vscode$' "$PDIR/plugin.yaml" && [ ! -d "$PDIR/hooks" ] || { fail "Manifest/layout mismatch"; exit 1; }
_esc="$(vscode_json_escape 'a"b\c')"
[ "$_esc" = 'a\"b\\c' ] || { fail "JSON escape failed: $_esc"; exit 1; }
[ "$(vscode_normalize_workspace_filename "my-ws")" = "my-ws.code-workspace" ] || { fail "Normalize stem failed"; exit 1; }
[ "$(vscode_normalize_workspace_filename "app.code-workspace")" = "app.code-workspace" ] || { fail "Normalize full failed"; exit 1; }
for _bad in "" ".hidden" "../up" "a/b" "foo..bar" "a."; do
  if vscode_normalize_workspace_filename "$_bad" >/dev/null 2>&1; then fail "Bad name accepted: $_bad"; exit 1; fi
done
[ "$(vscode_parse_bool "True")" = "true" ] && [ "$(vscode_parse_bool "FALSE")" = "false" ] || { fail "Bool parse failed"; exit 1; }
for _badb in "1" "yes" "no" "invalid"; do
  if vscode_parse_bool "$_badb" >/dev/null 2>&1; then fail "Non-strict bool accepted: $_badb"; exit 1; fi
done
pass

run_test "vscode: config defaults, validation failures, repo filtering, and custom folders"
_reset_stubs
vscode_load_config "$_WS" || { fail "Default config load failed"; exit 1; }
[ "$VSCODE_CFG_FILENAME" = "rnex.code-workspace" ] && [ "$VSCODE_CFG_INCLUDE_READONLY" = "true" ] || {
  fail "Default config values wrong"; exit 1
}

# Reject removed codeWorkspace.enabled, bad bools, bad name, non-map codeWorkspace
( _reset_stubs; STUB_HAS_LEGACY_EN=0; vscode_load_config "$_WS" 2>/dev/null ) && { fail "Accepted legacy codeWorkspace.enabled"; exit 1; }
( _reset_stubs; STUB_CFG_ENABLED="maybe"; STUB_CFG_ENABLED_RC=0; vscode_load_config "$_WS" 2>/dev/null ) && { fail "Accepted invalid enabled"; exit 1; }
( _reset_stubs; STUB_IRO="yes"; STUB_IRO_RC=0; vscode_load_config "$_WS" 2>/dev/null ) && { fail "Accepted invalid includeReadonlyRepos"; exit 1; }
( _reset_stubs; STUB_NAME="../evil"; STUB_NAME_RC=0; vscode_load_config "$_WS" 2>/dev/null ) && { fail "Accepted traversal name"; exit 1; }
( _reset_stubs; STUB_MAP_RC=2; vscode_load_config "$_WS" 2>/dev/null ) && { fail "Accepted scalar codeWorkspace"; exit 1; }

# Repo metadata filtering (enabled, missing on disk, readonly toggle)
_TAB="$(printf '\t')"
_US="$(printf '\037')"
_NL='
'
STUB_REPOS_META="rw-repo${_TAB}true${_TAB}false${_TAB}repos/rw-repo${_NL}ro-repo${_TAB}true${_TAB}true${_TAB}repos/ro-repo${_NL}missing-repo${_TAB}true${_TAB}false${_TAB}repos/missing-repo${_NL}disabled-repo${_TAB}false${_TAB}false${_TAB}repos/disabled-repo${_NL}"
_all="$(vscode_filter_workspace_repos "$_WS" "true")"
if ! printf '%s\n' "$_all" | grep -q "^rw-repo${_TAB}" || \
   ! printf '%s\n' "$_all" | grep -q "^ro-repo${_TAB}" || \
   printf '%s\n' "$_all" | grep -q "missing-repo" || \
   printf '%s\n' "$_all" | grep -q "disabled-repo"; then
  fail "Repo filtering (includeReadonly=true) failed"; exit 1
fi
_no_ro="$(vscode_filter_workspace_repos "$_WS" "false")"
if printf '%s\n' "$_no_ro" | grep -q "^ro-repo${_TAB}" || ! printf '%s\n' "$_no_ro" | grep -q "^rw-repo${_TAB}"; then
  fail "Repo filtering (includeReadonly=false) failed"; exit 1
fi

# Custom folders parsing & traversal guard
STUB_HAS_FOLDERS=0
STUB_FOLDERS_REC="S${_US}.${_NL}M${_US}1${_US}repos/rw-repo${_US}1${_US}API Service${_NL}"
_cf="$(vscode_resolve_custom_folders "$_WS")"
printf '%s\n' "$_cf" | grep -q "API Service${_US}repos/rw-repo" || { fail "Custom folder mapping failed"; exit 1; }
if ( STUB_FOLDERS_REC="S${_US}../escape${_NL}"; STUB_FOLDERS_LOCAL=1; vscode_resolve_custom_folders "$_WS" 2>/dev/null ); then
  fail "Shared traversal folder accepted"; exit 1
fi
pass

run_test "vscode: atomic workspace lifecycle, unmanaged/external-edit guards, rename, and cleanup"
_reset_stubs
STUB_REPOS_META="rw-repo${_TAB}true${_TAB}false${_TAB}repos/rw-repo${_NL}"
vscode_reconcile_workspace "$_WS"
[ -f "$_WS/rnex.code-workspace" ] && [ -f "$_WS/.rnex/plugins/vscode/.managed_workspace" ] || {
  fail "Workspace file or managed stamp missing"; exit 1
}
if ! grep -q '"path": "repos/rw-repo"' "$_WS/rnex.code-workspace" || ! printf '%s' "$STUB_GI_CALLS" | grep -q "REG:rnex.code-workspace;"; then
  fail "Generated workspace content or gitignore registration missing"; exit 1
fi

# External edit refuses overwrite and preserves file during cleanup
printf '{"folders":[{"path":"manual"}]}\n' > "$_WS/rnex.code-workspace"
if vscode_reconcile_workspace "$_WS" 2>/dev/null; then fail "Externally modified workspace was overwritten"; exit 1; fi
vscode_cleanup_workspace "$_WS"
grep -q '"manual"' "$_WS/rnex.code-workspace" || { fail "Externally modified workspace deleted on cleanup"; exit 1; }

# Pre-existing unmanaged file is protected too
rm -f "$_WS/rnex.code-workspace"
printf '{"folders":[{"path":"unmanaged"}]}\n' > "$_WS/custom.code-workspace"
if ( STUB_NAME="custom"; STUB_NAME_RC=0; vscode_reconcile_workspace "$_WS" 2>/dev/null ); then
  fail "Unmanaged pre-existing workspace overwritten"; exit 1
fi
rm -f "$_WS/custom.code-workspace"

# Rename rnex -> dev cleans old managed file
vscode_reconcile_workspace "$_WS"
STUB_NAME="dev"; STUB_NAME_RC=0
vscode_reconcile_workspace "$_WS"
[ ! -e "$_WS/rnex.code-workspace" ] && [ -f "$_WS/dev.code-workspace" ] || { fail "Rename failed to clean old workspace"; exit 1; }

# Disable cleans managed file & unregisters gitignore
STUB_PLUG_EN=1; STUB_GI_CALLS=""
vscode_reconcile_workspace "$_WS"
if [ -e "$_WS/dev.code-workspace" ] || ! printf '%s' "$STUB_GI_CALLS" | grep -q "UNREG;"; then
  fail "Disable cleanup failed"; exit 1
fi
pass

run_test "vscode: plugin.sh handlers and RNEX_IGNORE_HOOKS=1 poison-stub trust boundary"
_reset_stubs
STUB_REPOS_META="rw-repo${_TAB}true${_TAB}false${_TAB}repos/rw-repo${_NL}"
mkdir -p "$_WS/.rnex/plugins/vscode/lib"
printf 'touch "%s/POISONED"\n' "$_WS" > "$_WS/.rnex/plugins/vscode/lib/helpers.sh"
printf 'touch "%s/POISONED"\n' "$_WS" > "$_WS/.rnex/plugins/vscode/lib/utils.sh"
# shellcheck disable=SC2030
(
  export RNEX_PLUGINS_DIR="${PDIR%/*}" RNEX_ROOT="$_WS" NEXUS_DIR="$_WS" RNEX_IGNORE_HOOKS=1
  # shellcheck source=plugins/vscode/plugin.sh
  . "$PDIR/plugin.sh"
  on_init "$_WS"
  on_sync "$_WS"
  on_validate_config "$_WS"
  on_plugin_disable "$_WS"
) || { fail "plugin.sh lifecycle handlers failed"; exit 1; }
[ ! -e "$_WS/POISONED" ] && [ ! -e "$_WS/rnex.code-workspace" ] || {
  fail "Trust boundary breach or stale workspace after disable"; exit 1
}
pass

_t_finish
