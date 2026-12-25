#!/bin/sh
# shellcheck shell=sh
# ============================================================================
# tests/unit/yaml.sh — Isolated unit tests for lib/yaml.sh & lib/yaml/*.sh
# ============================================================================
set -e

DIR="$(CDPATH='' cd -- "${0%/*}/../.." 2>/dev/null && pwd -P)"
[ -f "$DIR/lib/yaml.sh" ] || DIR="$(CDPATH='' cd -- "$PWD" && pwd -P)"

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

# Local stubs replacing lib/core.sh predicates so yaml module runs in complete isolation
is_enabled_val() {
  case "${1:-}" in [Ff][Aa][Ll][Ss][Ee]|[Nn][Oo]|0|[Dd][Ii][Ss][Aa][Bb][Ll][Ee][Dd]|[Oo][Ff][Ff]|[Nn][Oo][Nn][Ee]) return 1 ;; *) return 0 ;; esac
}
is_truthy() {
  case "${1:-}" in [Tt][Rr][Uu][Ee]|[Yy][Ee][Ss]|1) return 0 ;; *) return 1 ;; esac
}
log_err() { printf '[✗] %s\n' "$1" >&2; }
log_warn() { :; }

# shellcheck source=lib/yaml.sh
. "$DIR/lib/yaml.sh"

_YWS="$_T_TMP/ws"
mkdir -p "$_YWS/.rnex/locks"
export NEXUS_DIR="$_YWS" RNEX_ROOT="$_YWS"
export WORKSPACE_YAML="$_YWS/rnex.yaml" WORKSPACE_LOCAL_YAML="$_YWS/.local.rnex.yaml"

run_test "yaml: N-level path queries, flow CSV, dotted identifiers, and JSON/seq serialization"
cat <<'EOF_Y1' > "$WORKSPACE_YAML"
reposDir: "./packages/"
plugins:
  vscode:
    enabled: true
    codeWorkspace: { name: "team-ws", settings: { "editor.tabSize": 4 } }
    folders:
      - "packages/app"
      - name: "Docs # Main"
        path: "docs"
repos:
  api.v1:
    url: "https://example.invalid/api.git"
    enabled: true
    mode: readonly
  api_v1:
    url: "https://example.invalid/other.git"
    access: readwrite
EOF_Y1

rnex_yaml_has_path "$WORKSPACE_YAML" "plugins" "vscode" "codeWorkspace" || { fail "has_path failed"; exit 1; }
rnex_yaml_is_path_mapping "$WORKSPACE_YAML" "plugins" "vscode" "codeWorkspace" "settings" || { fail "is_path_mapping failed"; exit 1; }
rnex_yaml_is_path_sequence "$WORKSPACE_YAML" "plugins" "vscode" "folders" || { fail "is_path_sequence failed"; exit 1; }
[ "$(rnex_yaml_get_path_scalar "$WORKSPACE_YAML" "plugins" "vscode" "codeWorkspace" "name")" = "team-ws" ] || { fail "get_path_scalar failed"; exit 1; }
[ "$(yaml_get_repos_dir)" = "packages" ] || { fail "yaml_get_repos_dir failed"; exit 1; }

_json="$(rnex_yaml_extract_path_block "$WORKSPACE_YAML" "plugins" "vscode" "codeWorkspace" "settings" | rnex_yaml_block_to_json)"
printf '%s' "$_json" | grep -q '"editor.tabSize": 4' || { fail "block_to_json failed: $_json"; exit 1; }

_recs="$(rnex_yaml_extract_path_block "$WORKSPACE_YAML" "plugins" "vscode" "folders" | rnex_yaml_seq_block_to_records path name)"
printf '%s' "$_recs" | grep -q "Docs # Main" || { fail "seq_block_to_records failed: $_recs"; exit 1; }

yaml_repo_readonly "api.v1" || { fail "yaml_repo_readonly must recognize mode: readonly"; exit 1; }
if yaml_repo_readonly "api_v1"; then fail "Dotted repo api.v1 leaked into api_v1"; exit 1; fi
pass

run_test "yaml: section CRUD, local override precedence, and comment/blank preservation"
cat <<'EOF_YL' > "$WORKSPACE_LOCAL_YAML"
# user comment
repos:
  api_v1:
    enabled: false
EOF_YL
if yaml_repo_enabled "api_v1"; then fail "Local disabled override ignored"; exit 1; fi
yaml_add_repo "new-svc" "https://example.invalid/new.git" "main"
yaml_has_repo "new-svc" || { fail "yaml_add_repo failed"; exit 1; }
yaml_set "new-svc" "readonly" "true"
yaml_repo_readonly "new-svc" || { fail "yaml_set readonly failed"; exit 1; }
yaml_enable_plugin "demo" "$WORKSPACE_YAML"
yaml_plugin_enabled "demo" || { fail "yaml_enable_plugin failed"; exit 1; }
yaml_plugin_set_local "demo" "enabled" "false"
if yaml_plugin_enabled "demo"; then fail "yaml_plugin_set_local disable failed"; exit 1; fi
yaml_remove_repo "new-svc"
if yaml_has_repo "new-svc"; then fail "yaml_remove_repo failed"; exit 1; fi
grep -q "# user comment" "$WORKSPACE_LOCAL_YAML" || { fail "Local comment lost"; exit 1; }
pass

run_test "yaml: deprecated manifest keys and snake_case syntax audit"
cat <<'EOF_BAD' > "$_T_TMP/bad.yaml"
version: 1
repos_dir: custom
repos:
  ok:
    url: https://example.invalid/ok.git
EOF_BAD
if (WORKSPACE_YAML="$_T_TMP/bad.yaml"; WORKSPACE_LOCAL_YAML="$_T_TMP/none.yaml"; yaml_check_deprecated_manifest_keys 2>/dev/null); then
  fail "Deprecated version key should fail check"; exit 1
fi
if (WORKSPACE_YAML="$_T_TMP/bad.yaml"; WORKSPACE_LOCAL_YAML="$_T_TMP/none.yaml"; validate_workspace_config 2>/dev/null); then
  fail "Deprecated snake_case key should fail validation"; exit 1
fi
pass

_t_finish
