#!/bin/sh
# shellcheck shell=sh
# ============================================================================
# tests/unit/ai.sh — Isolated unit tests for lib/ai.sh
# ============================================================================
set -e

DIR="$(CDPATH='' cd -- "${0%/*}/../.." 2>/dev/null && pwd -P)"
[ -f "$DIR/lib/ai.sh" ] || DIR="$(CDPATH='' cd -- "$PWD" && pwd -P)"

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

# Local stubs isolating lib/ai.sh
AI_MARKER_START="<!-- REPO-NEXUS:START -->"
AI_MARKER_END="<!-- REPO-NEXUS:END -->"
log_ok() { :; }
log_info() { :; }
log_warn() { :; }
log_err() { printf '[✗] %s\n' "$1" >&2; }
resolve_path() { printf '%s' "$1"; }
normalize_rel_path() { printf '%s' "${1#./}"; }
is_enabled_val() { case "${1:-}" in [Ff][Aa][Ll][Ss][Ee]|[Nn][Oo]|0|[Dd][Ii][Ss][Aa][Bb][Ll][Ee][Dd]|[Oo][Ff][Ff]|[Nn][Oo][Nn][Ee]) return 1 ;; *) return 0 ;; esac; }
clean_rel_subpath() { _crs="${1:-}"; while [ "${_crs#./}" != "$_crs" ]; do _crs="${_crs#./}"; done; while [ "$_crs" != "${_crs%/}" ] && [ -n "${_crs%/}" ]; do _crs="${_crs%/}"; done; printf '%s' "$_crs"; }
ensure_provider_ignore() { :; }
rnex_mktemp_in() { mktemp "${1%/}/${2:-.tmp}.XXXXXX"; }
rnex_atomic_write_file() { mv "$2" "$1"; }
rnex_with_lock() { shift 3; "$@"; }
rnex_check_marker_pair() {
  _c_s="$(grep -cFx -- "$2" "$1" 2>/dev/null || true)"; _c_e="$(grep -cFx -- "$3" "$1" 2>/dev/null || true)"
  [ "${_c_s:-0}" -eq "${_c_e:-0}" ]
}
rnex_replace_delimited_block() {
  { printf '%s\n' "$2"; cat "$4"; printf '%s\n' "$3"; } > "$1"
}
yaml_get_repos_dir() { printf 'repos'; }
yaml_get_git_ignore() { printf 'dist/\n'; }
yaml_list_repos() { printf 'api\nlegacy\n'; }
yaml_list_all_repos_sorted() { printf 'api\nlegacy\n'; }
yaml_get_merged_repo_field() {
  case "$1:$2" in
    api:enabled) printf 'true' ;;
    legacy:enabled) printf 'false' ;;
    api:readonly) printf 'true' ;;
    api:path) printf 'repos/api' ;;
    *) printf '%s' "${3:-}" ;;
  esac
}
yaml_get() { [ "$1" = "api" ] && [ "$2" = "path" ] && printf 'repos/api' || printf ''; }
repo_is_enabled() { [ "$1" = "api" ]; }
repo_is_readonly() { return 0; }
repo_get_workspace_rel_path() { printf 'repos/%s' "$1"; }
yaml_list_plugins() { printf 'alpha\nbeta\n'; }
yaml_plugin_enabled() { return 0; }
plugin_resolve_dir() { printf '%s/plugins/%s' "$NEXUS_DIR" "$1"; }
plugin_get_field() {
  [ "$2" = "instruction_file" ] && [ "${STUB_CUSTOM_IFILE:-0}" = "1" ] && printf 'CLAUDE.md' || true
}
list_all_available_plugin_dirs() { printf '%s/plugins/alpha\n%s/plugins/beta\n' "$NEXUS_DIR" "$NEXUS_DIR"; }
provider_option_enabled() { return 1; }
merge_rnex_instructions() { printf 'MERGED\n' > "$1"; }
clean_rnex_instructions() { rm -f "$1"; }
get_rnex_instructions() { printf 'DIRECTIVE\n'; }
_sdk_validate_workspace_rel_path() { case "$2" in /*|*..*) return 1 ;; *) return 0 ;; esac; }

# shellcheck source=lib/ai.sh
. "$DIR/lib/ai.sh"

_AWS="$_T_TMP/ws"
mkdir -p "$_AWS/plugins/alpha" "$_AWS/plugins/beta" "$_AWS/.rnex/tmp"
export NEXUS_DIR="$_AWS" RNEX_ROOT="$_AWS" SCRIPT_LOCATION="$DIR" WORKSPACE_LOCAL_CONFIG_FILE=".local.rnex.yaml"
export RNEX_LOCAL_CONFIG_FILE=".local.rnex.yaml"

run_test "ai: reconcile_gitignore, fallback AGENTS.md toggle, and repos-instructions generation"
reconcile_gitignore "$_AWS"
if ! { grep -q "repos/" "$_AWS/.gitignore" && grep -q "dist/" "$_AWS/.gitignore"; }; then fail "reconcile_gitignore failed"; exit 1; fi

reconcile_ai_instructions_files "$_AWS"
[ -f "$_AWS/AGENTS.md" ] || { fail "Fallback AGENTS.md not created when no provider instruction_file exists"; exit 1; }

STUB_CUSTOM_IFILE=1
reconcile_ai_instructions_files "$_AWS"
[ ! -f "$_AWS/AGENTS.md" ] || { fail "Fallback AGENTS.md not removed when provider instruction_file becomes active"; exit 1; }
STUB_CUSTOM_IFILE=0

rnex_ai_generate_repos_instructions "$_AWS" > "$_AWS/.rnex/repos-instructions.md"
_bt="\`"
if ! grep -q "| ${_bt}repos/api${_bt} | ${_bt}read-only${_bt} |" "$_AWS/.rnex/repos-instructions.md" || \
   grep -q "${_bt}repos/legacy${_bt}" "$_AWS/.rnex/repos-instructions.md"; then
  fail "repos-instructions.md content mismatch"; exit 1
fi
pass

run_test "ai: ordered Section 2 pointer compilation and path validation"
printf '# Alpha guide\nSee {.rnex/repos-instructions.md}\n' > "$_AWS/plugins/alpha/ai-instructions.md"
printf '# Beta guide\n' > "$_AWS/plugins/beta/ai-instructions.md"

render_ai_instructions "$_AWS" > "$_AWS/.rnex/ai-instructions.md"
if ! grep -q '\.rnex/plugins/alpha/ai-instructions\.md' "$_AWS/.rnex/ai-instructions.md" || \
   ! grep -q '\.rnex/plugins/beta/ai-instructions\.md' "$_AWS/.rnex/ai-instructions.md"; then
  fail "Section 2 missing plugin instructions"; exit 1
fi
_a_ln="$(grep -n "alpha/ai-instructions.md" "$_AWS/.rnex/ai-instructions.md" | head -n1 | cut -d: -f1)"
_b_ln="$(grep -n "beta/ai-instructions.md" "$_AWS/.rnex/ai-instructions.md" | head -n1 | cut -d: -f1)"
[ "$_a_ln" -lt "$_b_ln" ] || { fail "Plugin Section 2 order violated"; exit 1; }
grep -q 'repos-instructions.md' "$_AWS/.rnex/ai-instructions.md" || { fail "Missing Section 1 repos-instructions routing"; exit 1; }
pass

_t_finish
