#!/bin/sh
# shellcheck shell=sh
# ==============================================================================
# File: plugins/vscode/tests/test_vscode.sh
# Architectural Layer: Quality Assurance / Scoped Plugin Test Suite
# Single Responsibility:
#   Verify pure utilities (in isolation), SDK contracts, two-level nested YAML
#   configuration (`plugins.vscode.codeWorkspace`), enabled-only and
#   `includeReadonlyRepos` repository filtering, lifecycle hooks, atomic writes,
#   `.gitignore` registration, and OWASP security/fail-fast validation for the
#   scoped `vscode` plugin.
# ==============================================================================
set -e

[ -n "${DIR:-}" ] && [ -f "$DIR/rnex" ] || DIR="$(cd "$(dirname "$0")/../../.." 2>/dev/null && pwd)"
[ -f "$DIR/rnex" ] || DIR="$(cd "$(dirname "$0")/../../../.." 2>/dev/null && pwd)"
# shellcheck source=tests/test_helper.sh
. "$DIR/tests/test_helper.sh"

# Helper: validate strict RFC 8259 JSON syntax (trailing comma check + node/python3 parse)
_vscode_assert_valid_json() {
  _vaj_file="$1"
  [ -f "$_vaj_file" ] || return 1
  if grep -qE ',[[:space:]]*[}\]]' "$_vaj_file"; then
    return 1
  fi
  assert_json_valid "$_vaj_file"
}

# Helper: check nested YAML key path in an isolated subshell using lib/yaml.sh
_vscode_yaml_has_path() {
  (
    # shellcheck source=lib/core.sh
    . "$DIR/lib/core.sh"
    # shellcheck source=lib/yaml.sh
    . "$DIR/lib/yaml.sh"
    rnex_yaml_has_path "$@"
  )
}

# ------------------------------------------------------------------------------
run_test "VS Code utils: pure dependency-free JSON escaping, name allowlist, and boolean validation"
(
  # Source ONLY plugins/vscode/lib/utils.sh in complete isolation (zero core deps)
  # shellcheck source=plugins/vscode/lib/utils.sh
  . "$DIR/plugins/vscode/lib/utils.sh"

  # 1. vscode_json_escape: quotes, backslashes, tabs, newlines, trailing newline, spaces
  _raw_special="$(printf 'repo "quoted" \\ path\ttab\nline2\nX')"
  _raw_special="${_raw_special%X}"
  _esc_special="$(vscode_json_escape "$_raw_special")"
  [ "$_esc_special" = 'repo \"quoted\" \\ path\ttab\nline2\n' ] || exit 10
  if command -v node >/dev/null 2>&1; then
    node - "$_esc_special" "$_raw_special" <<'EOF_ESC_NODE' || exit 11
const assert = require("assert");
assert.strictEqual(JSON.parse('"' + process.argv[2] + '"'), process.argv[3]);
EOF_ESC_NODE
  fi
  [ -z "$(vscode_json_escape "")" ] || exit 12

  # 2. vscode_validate_workspace_name & vscode_normalize_workspace_filename
  for _ok in "rnex" "my-workspace" "team_v2" "app.dev" "app.code-workspace"; do
    vscode_validate_workspace_name "$_ok" || exit 20
  done
  [ "$(vscode_normalize_workspace_filename "rnex")" = "rnex.code-workspace" ] || exit 21
  [ "$(vscode_normalize_workspace_filename "app.code-workspace")" = "app.code-workspace" ] || exit 22

  for _bad in "" "../escape" "sub/dir" 'sub\dir' ".hidden" ".code-workspace" "foo..bar" "a b" "-dash" "foo." "foo;rm -rf /"; do
    if vscode_validate_workspace_name "$_bad"; then exit 23; fi
    if vscode_normalize_workspace_filename "$_bad" >/dev/null 2>&1; then exit 24; fi
  done
  _nl_name="$(printf 'bad\nname')"
  if vscode_validate_workspace_name "$_nl_name"; then exit 25; fi

  # 3. vscode_parse_bool: strict true/false validation (Fail-Fast)
  [ "$(vscode_parse_bool "true")" = "true" ] || exit 30
  [ "$(vscode_parse_bool "TRUE")" = "true" ] || exit 31
  [ "$(vscode_parse_bool "True")" = "true" ] || exit 32
  [ "$(vscode_parse_bool "false")" = "false" ] || exit 33
  [ "$(vscode_parse_bool "FALSE")" = "false" ] || exit 34
  [ "$(vscode_parse_bool "False")" = "false" ] || exit 35

  for _bad_bool in "" "yes" "no" "1" "0" "maybe" "invalid" "true "; do
    if vscode_parse_bool "$_bad_bool" >/dev/null 2>&1; then exit 36; fi
  done
) || { fail "Pure utils unit tests failed (rc=$?)"; exit 1; }
pass

# ------------------------------------------------------------------------------
run_test "VS Code plugin: default config generates rnex.code-workspace with default search.exclude and all enabled repos"
TEST_VS_WS="$TEST_TMP/vscode-plugin-ws"
mkdir -p "$TEST_VS_WS"
setup_plugin_test_workspace vscode "$TEST_VS_WS"
git -C "$TEST_VS_WS" init -q

# Verify manifest version parity with CLI version
_cli_ver="$("$TEST_VS_WS/rnex" --version | awk '{print $2}')"
_m_ver="$(awk '/^version:[ ]*/ { sub(/^version:[ ]*/, ""); sub(/[ ]*#.*/, ""); print; exit }' "$DIR/plugins/vscode/plugin.yaml")"
[ "$_m_ver" = "$_cli_ver" ] || { fail "vscode plugin version ($_m_ver) does not match CLI version ($_cli_ver)"; exit 1; }

# Initialize workspace with --plugin vscode
(cd "$TEST_VS_WS" && ./rnex init -y --plugin vscode "$TEST_VS_WS" >/dev/null)

# Minimal plugins.vscode config (relying strictly on defaults) + writable, read-only, and uncloned repos
cat <<EOF_DEF > "$TEST_VS_WS/rnex.yaml"
reposDir: "repos"
plugins:
  vscode:
    enabled: true
repos:
  svc-writable:
    url: "$TEST_REPO"
    enabled: true
    readonly: false
  svc-readonly:
    url: "$TEST_REPO"
    enabled: true
    readonly: true
  svc-uncloned:
    url: "$TEST_REPO"
    enabled: true
    readonly: false
EOF_DEF

mkdir -p "$TEST_VS_WS/repos/svc-writable" "$TEST_VS_WS/repos/svc-readonly"
(cd "$TEST_VS_WS" && ./rnex sync -y >/dev/null)

_def_cw="$TEST_VS_WS/rnex.code-workspace"
_vscode_assert_valid_json "$_def_cw" || { fail "rnex.code-workspace missing or invalid JSON"; exit 1; }
grep -qF '"vscode-plugin-ws (Workspace Root)"' "$_def_cw" || { fail "Workspace Root folder missing"; exit 1; }
grep -qF '"name": "svc-writable"' "$_def_cw" || { fail "Enabled writable repo missing from folders"; exit 1; }
grep -qF '"path": "repos/svc-writable"' "$_def_cw" || { fail "Writable repo path mismatch"; exit 1; }
grep -qF '"name": "svc-readonly"' "$_def_cw" || { fail "Enabled read-only repo missing when includeReadonlyRepos defaults to true"; exit 1; }
grep -qF '"path": "repos/svc-readonly"' "$_def_cw" || { fail "Read-only repo path mismatch"; exit 1; }
! grep -qF '"name": "svc-uncloned"' "$_def_cw" || { fail "Uncloned repo svc-uncloned unexpectedly included in folders"; exit 1; }
grep -qF '"**/node_modules": true' "$_def_cw" || { fail "Default search.exclude **/node_modules missing"; exit 1; }
grep -qF '"**/.git": true' "$_def_cw" || { fail "Default search.exclude **/.git missing"; exit 1; }
grep -qF '"**/.rnex": true' "$_def_cw" || { fail "Default search.exclude **/.rnex missing"; exit 1; }
grep -qFx "rnex.code-workspace" "$TEST_VS_WS/.gitignore" || { fail "rnex.code-workspace not registered in .gitignore"; exit 1; }

# Creating svc-uncloned directory on disk + rnex sync includes it automatically
mkdir -p "$TEST_VS_WS/repos/svc-uncloned"
(cd "$TEST_VS_WS" && ./rnex sync -y >/dev/null)
_vscode_assert_valid_json "$_def_cw" || { fail "rnex.code-workspace invalid JSON after cloning svc-uncloned"; exit 1; }
grep -qF '"name": "svc-uncloned"' "$_def_cw" || { fail "Cloned repo svc-uncloned missing from folders"; exit 1; }

# Verify templates/rnex.example.yaml and plugins/vscode/plugin.yaml omit codeWorkspace.enabled
if _vscode_yaml_has_path "$DIR/templates/rnex.example.yaml" "plugins" "vscode" "codeWorkspace" "enabled"; then
  fail "templates/rnex.example.yaml still contains plugins.vscode.codeWorkspace.enabled"
  exit 1
fi
if _vscode_yaml_has_path "$DIR/plugins/vscode/plugin.yaml" "config_defaults" "codeWorkspace" "enabled"; then
  fail "plugins/vscode/plugin.yaml still contains config_defaults.codeWorkspace.enabled"
  exit 1
fi

# Verify status reports .gitignore in sync and zero .rnex/ files inside repos/
_st_out="$(cd "$TEST_VS_WS" && ./rnex status 2>&1)"
echo "$_st_out" | grep -q "Git Ignore:.*ignored in .gitignore" || { fail "rnex status reported .gitignore out of sync: $_st_out"; exit 1; }
[ ! -d "$TEST_VS_WS/repos/.rnex" ] || { fail "Unexpected .rnex inside repos/"; exit 1; }
pass

# ------------------------------------------------------------------------------
run_test "VS Code plugin: disabled repo exclusion across rnex.yaml and .local.rnex.yaml"
cat <<EOF_DIS > "$TEST_VS_WS/rnex.yaml"
reposDir: "repos"
plugins:
  vscode:
    enabled: true
repos:
  svc-active:
    url: "$TEST_REPO"
    enabled: true
  svc-disabled-team:
    url: "$TEST_REPO"
    enabled: false
  svc-disabled-local:
    url: "$TEST_REPO"
    enabled: true
EOF_DIS

cat <<'EOF_DIS_LOC' > "$TEST_VS_WS/.local.rnex.yaml"
repos:
  svc-disabled-local:
    enabled: false
EOF_DIS_LOC

mkdir -p \
  "$TEST_VS_WS/repos/svc-active" \
  "$TEST_VS_WS/repos/svc-disabled-team" \
  "$TEST_VS_WS/repos/svc-disabled-local"

(cd "$TEST_VS_WS" && ./rnex sync -y >/dev/null)
_vscode_assert_valid_json "$_def_cw" || { fail "rnex.code-workspace invalid JSON"; exit 1; }
grep -qF '"name": "svc-active"' "$_def_cw" || { fail "svc-active missing from folders"; exit 1; }
! grep -qF "svc-disabled-team" "$_def_cw" || { fail "Team-disabled repo unexpectedly included in folders"; exit 1; }
! grep -qF "svc-disabled-local" "$_def_cw" || { fail "Locally-disabled repo unexpectedly included in folders"; exit 1; }

# Re-enable svc-disabled-local in .local.rnex.yaml -> must reappear
cat <<'EOF_REEN_LOC' > "$TEST_VS_WS/.local.rnex.yaml"
repos:
  svc-disabled-local:
    enabled: true
EOF_REEN_LOC
(cd "$TEST_VS_WS" && ./rnex sync -y >/dev/null)
grep -qF '"name": "svc-disabled-local"' "$_def_cw" || { fail "Locally re-enabled repo not restored to folders"; exit 1; }
rm -f "$TEST_VS_WS/.local.rnex.yaml"
pass

# ------------------------------------------------------------------------------
run_test "VS Code plugin: includeReadonlyRepos true vs false and .local.rnex.yaml partial override"
cat <<EOF_RO > "$TEST_VS_WS/rnex.yaml"
reposDir: "packages"
plugins:
  vscode:
    enabled: true
    codeWorkspace:
      name: "team-ws"
      includeReadonlyRepos: true
      settings:
        editor.tabSize: 4
        search.exclude:
          "**/dist": true
repos:
  app-rw:
    url: "$TEST_REPO"
    enabled: true
    readonly: false
  app-ro-flag:
    url: "$TEST_REPO"
    enabled: true
    readonly: true
  app-ro-mode:
    url: "$TEST_REPO"
    enabled: true
    mode: readonly
  app-uncloned-ro:
    url: "$TEST_REPO"
    enabled: true
    readonly: true
  app-disabled-rw:
    url: "$TEST_REPO"
    enabled: false
    readonly: false
  app-disabled-ro:
    url: "$TEST_REPO"
    enabled: false
    readonly: true
EOF_RO

mkdir -p \
  "$TEST_VS_WS/packages/app-rw" \
  "$TEST_VS_WS/packages/app-ro-flag" \
  "$TEST_VS_WS/packages/app-ro-mode" \
  "$TEST_VS_WS/packages/app-disabled-rw" \
  "$TEST_VS_WS/packages/app-disabled-ro"

# 1. includeReadonlyRepos: true -> includes enabled physically present rw + ro; excludes disabled and uncloned
(cd "$TEST_VS_WS" && ./rnex sync -y >/dev/null)
_team_cw="$TEST_VS_WS/team-ws.code-workspace"
_vscode_assert_valid_json "$_team_cw" || { fail "team-ws.code-workspace missing or invalid JSON"; exit 1; }
[ ! -f "$TEST_VS_WS/rnex.code-workspace" ] || { fail "Previous managed rnex.code-workspace not cleaned up on rename"; exit 1; }
grep -qF '"path": "packages/app-rw"' "$_team_cw" || { fail "app-rw missing under custom reposDir"; exit 1; }
grep -qF '"name": "app-ro-flag"' "$_team_cw" || { fail "app-ro-flag missing when includeReadonlyRepos is true"; exit 1; }
grep -qF '"name": "app-ro-mode"' "$_team_cw" || { fail "app-ro-mode missing when includeReadonlyRepos is true"; exit 1; }
! grep -qF "app-uncloned-ro" "$_team_cw" || { fail "Uncloned app-uncloned-ro unexpectedly present"; exit 1; }
! grep -qF "app-disabled-rw" "$_team_cw" || { fail "app-disabled-rw unexpectedly present"; exit 1; }
! grep -qF "app-disabled-ro" "$_team_cw" || { fail "app-disabled-ro unexpectedly present"; exit 1; }
grep -qF '"editor.tabSize": 4' "$_team_cw" || { fail "Base settings editor.tabSize missing"; exit 1; }
grep -qF '"**/dist": true' "$_team_cw" || { fail "Nested 5-level search.exclude **/dist missing"; exit 1; }
grep -qFx "team-ws.code-workspace" "$TEST_VS_WS/.gitignore" || { fail "team-ws.code-workspace missing in .gitignore"; exit 1; }
! grep -qFx "rnex.code-workspace" "$TEST_VS_WS/.gitignore" || { fail "Stale rnex.code-workspace remained in .gitignore after rename"; exit 1; }

# 2. Override includeReadonlyRepos: false locally in .local.rnex.yaml (preserving base name & settings)
cat <<'EOF_RO_LOC' > "$TEST_VS_WS/.local.rnex.yaml"
plugins:
  vscode:
    codeWorkspace:
      includeReadonlyRepos: false
EOF_RO_LOC

(cd "$TEST_VS_WS" && ./rnex sync -y >/dev/null)
_vscode_assert_valid_json "$_team_cw" || { fail "team-ws.code-workspace invalid JSON after local override"; exit 1; }
grep -qF '"name": "app-rw"' "$_team_cw" || { fail "app-rw missing when includeReadonlyRepos is false"; exit 1; }
! grep -qF "app-ro-flag" "$_team_cw" || { fail "app-ro-flag not excluded when local includeReadonlyRepos is false"; exit 1; }
! grep -qF "app-ro-mode" "$_team_cw" || { fail "app-ro-mode not excluded when local includeReadonlyRepos is false"; exit 1; }
grep -qF '"editor.tabSize": 4' "$_team_cw" || { fail "Base settings lost during partial .local.rnex.yaml override"; exit 1; }

# 3. Override app-ro-flag to readonly: false locally -> must reappear even with includeReadonlyRepos: false
cat <<'EOF_RO_LOC2' > "$TEST_VS_WS/.local.rnex.yaml"
plugins:
  vscode:
    codeWorkspace:
      includeReadonlyRepos: false
repos:
  app-ro-flag:
    readonly: false
EOF_RO_LOC2
(cd "$TEST_VS_WS" && ./rnex sync -y >/dev/null)
grep -qF '"name": "app-ro-flag"' "$_team_cw" || { fail "Locally writable app-ro-flag missing"; exit 1; }
! grep -qF "app-ro-mode" "$_team_cw" || { fail "app-ro-mode should remain excluded"; exit 1; }
rm -f "$TEST_VS_WS/.local.rnex.yaml"
pass

# ------------------------------------------------------------------------------
run_test "VS Code plugin: custom name, atomic settings replacement, and plugins.vscode.enabled: false toggle"
# 1. Custom name with .code-workspace suffix + explicit empty settings: {}
cat <<EOF_CUST > "$TEST_VS_WS/rnex.yaml"
reposDir: "repos"
plugins:
  vscode:
    codeWorkspace:
      name: "custom-app.code-workspace"
      settings:
        files.autoSave: "afterDelay"
repos:
  svc-one:
    url: "$TEST_REPO"
EOF_CUST

cat <<'EOF_CUST_LOC' > "$TEST_VS_WS/.local.rnex.yaml"
plugins:
  vscode:
    codeWorkspace:
      settings: {}
EOF_CUST_LOC

mkdir -p "$TEST_VS_WS/repos/svc-one"
(cd "$TEST_VS_WS" && ./rnex sync -y >/dev/null)
_cust_cw="$TEST_VS_WS/custom-app.code-workspace"
_vscode_assert_valid_json "$_cust_cw" || { fail "custom-app.code-workspace missing or invalid JSON"; exit 1; }
[ ! -f "$TEST_VS_WS/custom-app.code-workspace.code-workspace" ] || { fail "Duplicate .code-workspace suffix created"; exit 1; }
[ ! -f "$TEST_VS_WS/team-ws.code-workspace" ] || { fail "Stale team-ws.code-workspace not cleaned up"; exit 1; }
grep -qF '"name": "svc-one"' "$_cust_cw" || { fail "Cloned repo svc-one missing from custom-app.code-workspace"; exit 1; }
grep -qF '"settings": {}' "$_cust_cw" || { fail "Local settings: {} did not replace base settings atomically"; exit 1; }
! grep -qF "files.autoSave" "$_cust_cw" || { fail "Base settings leaked through local atomic replacement"; exit 1; }

# 2. plugins.vscode.enabled: false in .local.rnex.yaml -> cleans workspace file, .gitignore, and plugin scope
cat <<'EOF_VS_OFF' > "$TEST_VS_WS/.local.rnex.yaml"
plugins:
  vscode:
    enabled: false
EOF_VS_OFF

(cd "$TEST_VS_WS" && ./rnex sync -y >/dev/null)
[ ! -d "$TEST_VS_WS/.rnex/plugins/vscode" ] || { fail "vscode plugin scope was not pruned when plugins.vscode.enabled: false"; exit 1; }
[ ! -f "$_cust_cw" ] || { fail "Managed custom-app.code-workspace was not removed when plugins.vscode.enabled: false"; exit 1; }
! grep -qFx "custom-app.code-workspace" "$TEST_VS_WS/.gitignore" || { fail "custom-app.code-workspace not removed from .gitignore when plugins.vscode.enabled: false"; exit 1; }
rm -f "$TEST_VS_WS/.local.rnex.yaml"
pass

# ------------------------------------------------------------------------------
run_test "VS Code plugin: lifecycle hooks (repo add/set/remove, standalone env -i, plugin disable)"
cat <<EOF_LC > "$TEST_VS_WS/rnex.yaml"
reposDir: "repos"
plugins:
  vscode:
    enabled: true
    codeWorkspace:
      includeReadonlyRepos: false
repos:
EOF_LC

(cd "$TEST_VS_WS" && ./rnex sync -y >/dev/null)
[ -f "$_def_cw" ] || { fail "rnex.code-workspace missing after sync"; exit 1; }

# repo add (writable) -> added immediately via after_repo_add / after_sync
(cd "$TEST_VS_WS" && ./rnex repo add "$TEST_REPO" --name lc-rw >/dev/null)
grep -qF '"name": "lc-rw"' "$_def_cw" || { fail "lc-rw not added to rnex.code-workspace after repo add"; exit 1; }
[ ! -d "$TEST_VS_WS/repos/lc-rw/.rnex" ] || { fail "Member repo lc-rw polluted with .rnex/"; exit 1; }

# repo add --readonly -> excluded because includeReadonlyRepos: false
(cd "$TEST_VS_WS" && ./rnex repo add "$TEST_REPO" --name lc-ro --readonly >/dev/null)
! grep -qF '"name": "lc-ro"' "$_def_cw" || { fail "lc-ro unexpectedly added when includeReadonlyRepos: false"; exit 1; }

# repo set --disable -> removed immediately
(cd "$TEST_VS_WS" && ./rnex repo set lc-rw --disable --local >/dev/null)
! grep -qF '"name": "lc-rw"' "$_def_cw" || { fail "lc-rw still present after repo set --disable"; exit 1; }

# repo set --enable -> restored immediately
(cd "$TEST_VS_WS" && ./rnex repo set lc-rw --enable --local >/dev/null)
grep -qF '"name": "lc-rw"' "$_def_cw" || { fail "lc-rw not restored after repo set --enable"; exit 1; }

# repo remove -> removed immediately
(cd "$TEST_VS_WS" && ./rnex repo remove lc-rw -y >/dev/null)
! grep -qF '"name": "lc-rw"' "$_def_cw" || { fail "lc-rw still present after repo remove"; exit 1; }
(cd "$TEST_VS_WS" && ./rnex repo remove lc-ro -y >/dev/null)

# Standalone env -i plugin.sh run using only .rnex/plugins/vscode/ (even with root plugins/ moved aside)
mv "$TEST_VS_WS/plugins" "$TEST_VS_WS/plugins.bak"
rm -f "$_def_cw"
env -i PATH="$PATH" HOME="$HOME" RNEX_ROOT="$TEST_VS_WS" RNEX_LIB_DIR="$DIR/lib" \
  sh -c '. "$RNEX_ROOT/.rnex/plugins/vscode/plugin.sh" && on_sync "$RNEX_ROOT"' >/dev/null 2>&1 || {
    mv "$TEST_VS_WS/plugins.bak" "$TEST_VS_WS/plugins"
    fail "Standalone env -i plugin.sh execution failed"
    exit 1
  }
mv "$TEST_VS_WS/plugins.bak" "$TEST_VS_WS/plugins"
_vscode_assert_valid_json "$_def_cw" || { fail "Standalone env -i hook did not regenerate valid rnex.code-workspace"; exit 1; }

# plugin disable vscode -> cleans up managed rnex.code-workspace & .gitignore entry
(cd "$TEST_VS_WS" && ./rnex plugin disable vscode >/dev/null)
[ ! -f "$_def_cw" ] || { fail "rnex.code-workspace not removed on plugin disable vscode"; exit 1; }
[ ! -d "$TEST_VS_WS/.rnex/plugins/vscode" ] || { fail ".rnex/plugins/vscode scope not pruned on disable"; exit 1; }
! grep -qFx "rnex.code-workspace" "$TEST_VS_WS/.gitignore" || { fail "rnex.code-workspace still in .gitignore after disable"; exit 1; }
pass

# ------------------------------------------------------------------------------
run_test "VS Code plugin: security & Fail-Fast validation (quoted/spaced repo names, traversal names, invalid booleans, malformed YAML, symlink guard)"
# 1. Repo name with quotes, spaces, and backslashes safely JSON-escaped
cat <<EOF_SEC_OK > "$TEST_VS_WS/rnex.yaml"
reposDir: "repos"
plugins:
  vscode:
    enabled: true
repos:
  "repo \"quoted\" space":
    url: "$TEST_REPO"
    enabled: true
EOF_SEC_OK

mkdir -p "$TEST_VS_WS/repos/repo \"quoted\" space"
(cd "$TEST_VS_WS" && ./rnex sync -y >/dev/null)
_vscode_assert_valid_json "$_def_cw" || { fail "Workspace JSON invalid with quoted/spaced repo name"; exit 1; }
grep -qF '"name": "repo \"quoted\" space"' "$_def_cw" || { fail "Quoted/spaced repo name not safely escaped: $(cat "$_def_cw")"; exit 1; }
_saved_cksum="$(cksum < "$_def_cw")"

# 2. Invalid codeWorkspace.name values must fail fast with non-zero exit without corrupting existing file
for _bad_yaml_name in '"../escape"' '"sub/dir"' '"sub\\dir"' '".hidden"' '""'; do
  cat <<EOF_BAD_NAME > "$TEST_VS_WS/rnex.yaml"
reposDir: "repos"
plugins:
  vscode:
    enabled: true
    codeWorkspace:
      name: $_bad_yaml_name
repos:
EOF_BAD_NAME
  set +e
  (cd "$TEST_VS_WS" && ./rnex sync -y >/dev/null 2>&1)
  _bn_rc=$?
  set -e
  [ "$_bn_rc" -ne 0 ] || { fail "Expected non-zero exit for invalid codeWorkspace.name=$_bad_yaml_name"; exit 1; }
done

# 3. Invalid boolean values for plugins.vscode.enabled and includeReadonlyRepos must fail fast
cat <<EOF_BAD_PLG_BOOL > "$TEST_VS_WS/rnex.yaml"
reposDir: "repos"
plugins:
  vscode:
    enabled: maybe
repos:
EOF_BAD_PLG_BOOL
set +e
(cd "$TEST_VS_WS" && ./rnex sync -y >/dev/null 2>&1)
_bpb_rc=$?
set -e
[ "$_bpb_rc" -ne 0 ] || { fail "Expected non-zero exit for invalid plugins.vscode.enabled=maybe"; exit 1; }

for _bad_bool_cfg in \
  "includeReadonlyRepos: notabool" \
  "includeReadonlyRepos: 2"; do
  cat <<EOF_BAD_BOOL > "$TEST_VS_WS/rnex.yaml"
reposDir: "repos"
plugins:
  vscode:
    enabled: true
    codeWorkspace:
      $_bad_bool_cfg
repos:
EOF_BAD_BOOL
  set +e
  (cd "$TEST_VS_WS" && ./rnex sync -y >/dev/null 2>&1)
  _bb_rc=$?
  set -e
  [ "$_bb_rc" -ne 0 ] || { fail "Expected non-zero exit for invalid boolean config '$_bad_bool_cfg'"; exit 1; }
done

# 3b. Removed plugins.vscode.codeWorkspace.enabled must fail fast with migration guidance
for _legacy_cwe_val in "true" "false"; do
  cat <<EOF_REM_CWE > "$TEST_VS_WS/rnex.yaml"
reposDir: "repos"
plugins:
  vscode:
    enabled: true
    codeWorkspace:
      enabled: $_legacy_cwe_val
repos:
EOF_REM_CWE
  set +e
  _cwe_err="$(cd "$TEST_VS_WS" && ./rnex sync -y 2>&1 >/dev/null)"
  _cwe_rc=$?
  set -e
  [ "$_cwe_rc" -ne 0 ] || { fail "Expected non-zero exit for removed codeWorkspace.enabled=$_legacy_cwe_val"; exit 1; }
  echo "$_cwe_err" | grep -qF "codeWorkspace.enabled" || { fail "Missing codeWorkspace.enabled migration hint: $_cwe_err"; exit 1; }
  echo "$_cwe_err" | grep -qF "plugins.vscode" || { fail "Missing plugins.vscode migration hint: $_cwe_err"; exit 1; }
done

# Inline codeWorkspace: { enabled: true } in rnex.yaml also fails fast
cat <<EOF_REM_CWE_INL > "$TEST_VS_WS/rnex.yaml"
reposDir: "repos"
plugins:
  vscode:
    enabled: true
    codeWorkspace: { enabled: true }
repos:
EOF_REM_CWE_INL
set +e
_cwe_inl_err="$(cd "$TEST_VS_WS" && ./rnex sync -y 2>&1 >/dev/null)"
_cwe_inl_rc=$?
set -e
[ "$_cwe_inl_rc" -ne 0 ] || { fail "Expected non-zero exit for inline codeWorkspace: { enabled: true }"; exit 1; }
echo "$_cwe_inl_err" | grep -qF "codeWorkspace.enabled" || { fail "Missing codeWorkspace.enabled hint for inline map: $_cwe_inl_err"; exit 1; }

# codeWorkspace.enabled: false in .local.rnex.yaml (with clean rnex.yaml) also fails fast
cat <<EOF_CLEAN_CW > "$TEST_VS_WS/rnex.yaml"
reposDir: "repos"
plugins:
  vscode:
    enabled: true
repos:
EOF_CLEAN_CW
cat <<'EOF_REM_CWE_LOC' > "$TEST_VS_WS/.local.rnex.yaml"
plugins:
  vscode:
    codeWorkspace:
      enabled: false
EOF_REM_CWE_LOC
set +e
_cwe_loc_err="$(cd "$TEST_VS_WS" && ./rnex sync -y 2>&1 >/dev/null)"
_cwe_loc_rc=$?
set -e
rm -f "$TEST_VS_WS/.local.rnex.yaml"
[ "$_cwe_loc_rc" -ne 0 ] || { fail "Expected non-zero exit for local codeWorkspace.enabled: false"; exit 1; }
echo "$_cwe_loc_err" | grep -qF "codeWorkspace.enabled" || { fail "Missing codeWorkspace.enabled hint for .local.rnex.yaml: $_cwe_loc_err"; exit 1; }

# 4. Malformed settings YAML and non-mapping codeWorkspace must fail fast
cat <<EOF_BAD_SET > "$TEST_VS_WS/rnex.yaml"
reposDir: "repos"
plugins:
  vscode:
    enabled: true
    codeWorkspace:
      settings:
        bad: *alias
repos:
EOF_BAD_SET
set +e
(cd "$TEST_VS_WS" && ./rnex sync -y >/dev/null 2>&1)
_bs_rc=$?
set -e
[ "$_bs_rc" -ne 0 ] || { fail "Expected non-zero exit for malformed settings YAML"; exit 1; }

# Verify existing rnex.code-workspace was untouched across all failed runs and zero temp files leaked
[ "$(cksum < "$_def_cw")" = "$_saved_cksum" ] || { fail "Existing rnex.code-workspace was corrupted after failed validation"; exit 1; }
if ls "$TEST_VS_WS/.rnex/plugins/vscode"/.tmp.* >/dev/null 2>&1; then
  fail "Temp staging files leaked in .rnex/plugins/vscode/"
  exit 1
fi

# 5. Symlink guard: refuse to write through a symlink at destination
rm -f "$_def_cw"
touch "$TEST_OUTSIDE/symlink-target.txt"
ln -s "$TEST_OUTSIDE/symlink-target.txt" "$_def_cw"
cat <<EOF_SYM > "$TEST_VS_WS/rnex.yaml"
reposDir: "repos"
plugins:
  vscode:
    enabled: true
repos:
EOF_SYM
set +e
(cd "$TEST_VS_WS" && ./rnex sync -y >/dev/null 2>&1)
_sym_rc=$?
set -e
[ "$_sym_rc" -ne 0 ] || { fail "Expected non-zero exit when target .code-workspace is a symlink"; exit 1; }
[ ! -s "$TEST_OUTSIDE/symlink-target.txt" ] || { fail "Symlink target outside workspace was modified"; exit 1; }
rm -f "$_def_cw"

# 6. Regression guard: settings containing an 'enabled' key inside codeWorkspace.settings must NOT trigger codeWorkspace.enabled rejection
cat <<EOF_SET_EN > "$TEST_VS_WS/rnex.yaml"
reposDir: "repos"
plugins:
  vscode:
    enabled: true
    codeWorkspace:
      settings:
        "ext.enabled": true
        feature:
          enabled: false
repos:
EOF_SET_EN
(cd "$TEST_VS_WS" && ./rnex sync -y >/dev/null)
_vscode_assert_valid_json "$_def_cw" || { fail "Valid settings with nested 'enabled' key was wrongly rejected or produced invalid JSON"; exit 1; }
grep -qF '"ext.enabled": true' "$_def_cw" || { fail "settings ext.enabled missing from generated workspace"; exit 1; }
rm -f "$_def_cw"
pass

# ------------------------------------------------------------------------------
run_test "VS Code plugin: end-to-end lifecycle, dynamic .gitignore ownership, state stamp cleanup, and zero repo pollution"
TEST_E2E_WS="$TEST_TMP/vscode-e2e-ws"
mkdir -p "$TEST_E2E_WS"
setup_plugin_test_workspace vscode "$TEST_E2E_WS"
git -C "$TEST_E2E_WS" init -q

# 1. rnex init without vscode -> zero .code-workspace files, zero .code-workspace entries in .gitignore, zero top-level version
(cd "$TEST_E2E_WS" && ./rnex init -y "$TEST_E2E_WS" >/dev/null)
if grep -q '^version:' "$TEST_E2E_WS/rnex.yaml"; then
  fail "init unexpectedly wrote top-level version: in rnex.yaml"; exit 1
fi
if ls "$TEST_E2E_WS"/*.code-workspace >/dev/null 2>&1; then
  fail "init without vscode unexpectedly created .code-workspace file"; exit 1
fi
! grep -q "code-workspace" "$TEST_E2E_WS/.gitignore" || {
  fail "Core .gitignore unexpectedly hardcoded a .code-workspace pattern"; exit 1
}

# 2. rnex plugin enable vscode -> enables plugins.vscode.codeWorkspace (without codeWorkspace.enabled), creates rnex.code-workspace, tracks stamp & .gitignore
(cd "$TEST_E2E_WS" && ./rnex plugin enable vscode >/dev/null)
if grep -q '^version:' "$TEST_E2E_WS/rnex.yaml"; then
  fail "rnex plugin enable vscode unexpectedly introduced top-level version: in rnex.yaml"; exit 1
fi
if _vscode_yaml_has_path "$TEST_E2E_WS/rnex.yaml" "plugins" "vscode" "codeWorkspace" "enabled"; then
  fail "rnex plugin enable vscode unexpectedly wrote plugins.vscode.codeWorkspace.enabled"
  exit 1
fi
_e2e_cw="$TEST_E2E_WS/rnex.code-workspace"
_e2e_stamp="$TEST_E2E_WS/.rnex/plugins/vscode/.managed_workspace"
_vscode_assert_valid_json "$_e2e_cw" || { fail "rnex.code-workspace missing after plugin enable vscode"; exit 1; }
[ -f "$_e2e_stamp" ] && [ "$(cat "$_e2e_stamp")" = "rnex.code-workspace" ] || {
  fail "Managed workspace state stamp missing or wrong after plugin enable"; exit 1
}
grep -qFx "rnex.code-workspace" "$TEST_E2E_WS/.gitignore" || { fail "rnex.code-workspace not tracked in .gitignore"; exit 1; }
! grep -qFx "*.code-workspace" "$TEST_E2E_WS/.gitignore" || { fail "Wildcard *.code-workspace unexpectedly present in .gitignore"; exit 1; }

# 3. Add writable and read-only repos + uncloned repo -> sync excludes uncloned until rnex clone runs
(cd "$TEST_E2E_WS" && ./rnex repo add "$TEST_REPO" --name e2e-rw >/dev/null)
(cd "$TEST_E2E_WS" && ./rnex repo add "$TEST_REPO" --name e2e-ro --readonly >/dev/null)
cat <<EOF_E2E_PEND >> "$TEST_E2E_WS/rnex.yaml"
  e2e-pending:
    url: $TEST_REPO
    enabled: true
EOF_E2E_PEND
(cd "$TEST_E2E_WS" && ./rnex sync -y >/dev/null)
_vscode_assert_valid_json "$_e2e_cw" || { fail "rnex.code-workspace invalid after repo add + sync"; exit 1; }
grep -qF '"name": "e2e-rw"' "$_e2e_cw" || { fail "Writable repo e2e-rw missing from rnex.code-workspace"; exit 1; }
grep -qF '"name": "e2e-ro"' "$_e2e_cw" || { fail "Read-only repo e2e-ro missing from rnex.code-workspace"; exit 1; }
! grep -qF '"name": "e2e-pending"' "$_e2e_cw" || { fail "Uncloned repo e2e-pending unexpectedly included before rnex clone"; exit 1; }
(cd "$TEST_E2E_WS" && ./rnex clone >/dev/null)
grep -qF '"name": "e2e-pending"' "$_e2e_cw" || { fail "Repo e2e-pending missing from rnex.code-workspace after rnex clone"; exit 1; }
git -C "$TEST_E2E_WS" check-ignore -q rnex.code-workspace || { fail "git check-ignore failed for rnex.code-workspace"; exit 1; }
! git -C "$TEST_E2E_WS" check-ignore -q unrelated.code-workspace || { fail "git check-ignore matched unrelated.code-workspace"; exit 1; }

# Verify status reports clean .gitignore and synchronized stamp
_e2e_st="$(cd "$TEST_E2E_WS" && ./rnex status 2>&1)"
echo "$_e2e_st" | grep -q "Git Ignore:.*ignored in .gitignore" || { fail "rnex status reported .gitignore drift: $_e2e_st"; exit 1; }

# 4. Disable e2e-rw in .local.rnex.yaml -> rnex sync -> asserts disabled repo removed
cat <<'EOF_E2E_DIS' > "$TEST_E2E_WS/.local.rnex.yaml"
repos:
  e2e-rw:
    enabled: false
EOF_E2E_DIS
(cd "$TEST_E2E_WS" && ./rnex sync -y >/dev/null)
_vscode_assert_valid_json "$_e2e_cw" || { fail "rnex.code-workspace invalid after disabling e2e-rw"; exit 1; }
! grep -qF '"name": "e2e-rw"' "$_e2e_cw" || { fail "Disabled repo e2e-rw not removed from rnex.code-workspace"; exit 1; }
grep -qF '"name": "e2e-ro"' "$_e2e_cw" || { fail "Enabled repo e2e-ro missing after disabling e2e-rw"; exit 1; }

# 5. Re-enable e2e-rw and set includeReadonlyRepos: false in .local.rnex.yaml -> rnex sync -> asserts read-only repo removed
cat <<'EOF_E2E_RO' > "$TEST_E2E_WS/.local.rnex.yaml"
plugins:
  vscode:
    codeWorkspace:
      includeReadonlyRepos: false
repos:
  e2e-rw:
    enabled: true
EOF_E2E_RO
(cd "$TEST_E2E_WS" && ./rnex sync -y >/dev/null)
_vscode_assert_valid_json "$_e2e_cw" || { fail "rnex.code-workspace invalid after includeReadonlyRepos: false"; exit 1; }
grep -qF '"name": "e2e-rw"' "$_e2e_cw" || { fail "Writable repo e2e-rw missing after re-enable"; exit 1; }
! grep -qF '"name": "e2e-ro"' "$_e2e_cw" || { fail "Read-only repo e2e-ro not removed when includeReadonlyRepos: false"; exit 1; }

# 6. Rename codeWorkspace.name in .local.rnex.yaml -> state stamp cleans old file & updates .gitignore dynamically
cat <<'EOF_E2E_REN' > "$TEST_E2E_WS/.local.rnex.yaml"
plugins:
  vscode:
    codeWorkspace:
      name: "acme-custom"
      includeReadonlyRepos: false
EOF_E2E_REN
(cd "$TEST_E2E_WS" && ./rnex sync -y >/dev/null)
_e2e_custom_cw="$TEST_E2E_WS/acme-custom.code-workspace"
_vscode_assert_valid_json "$_e2e_custom_cw" || { fail "acme-custom.code-workspace missing after rename"; exit 1; }
[ ! -f "$_e2e_cw" ] || { fail "Old managed rnex.code-workspace left orphaned after rename"; exit 1; }
[ "$(cat "$_e2e_stamp")" = "acme-custom.code-workspace" ] || { fail "State stamp not updated to acme-custom.code-workspace"; exit 1; }
grep -qFx "acme-custom.code-workspace" "$TEST_E2E_WS/.gitignore" || { fail "acme-custom.code-workspace missing from .gitignore"; exit 1; }
! grep -qFx "rnex.code-workspace" "$TEST_E2E_WS/.gitignore" || { fail "Stale rnex.code-workspace left in .gitignore after rename"; exit 1; }
git -C "$TEST_E2E_WS" check-ignore -q acme-custom.code-workspace || { fail "git check-ignore failed for acme-custom.code-workspace"; exit 1; }
! git -C "$TEST_E2E_WS" check-ignore -q other.code-workspace || { fail "git check-ignore unexpectedly matched other.code-workspace"; exit 1; }

# 7. Set plugins.vscode.enabled: false -> cleans managed file, stamp, plugin scope, and .gitignore entry
cat <<'EOF_E2E_OFF' > "$TEST_E2E_WS/.local.rnex.yaml"
plugins:
  vscode:
    enabled: false
EOF_E2E_OFF
(cd "$TEST_E2E_WS" && ./rnex sync -y >/dev/null)
[ ! -f "$_e2e_custom_cw" ] || { fail "acme-custom.code-workspace not removed on plugins.vscode.enabled: false"; exit 1; }
[ ! -f "$_e2e_stamp" ] || { fail "State stamp not removed on plugins.vscode.enabled: false"; exit 1; }
[ ! -d "$TEST_E2E_WS/.rnex/plugins/vscode" ] || { fail ".rnex/plugins/vscode not pruned on plugins.vscode.enabled: false"; exit 1; }
! grep -qFx "acme-custom.code-workspace" "$TEST_E2E_WS/.gitignore" || { fail "acme-custom.code-workspace left in .gitignore after disable"; exit 1; }
! git -C "$TEST_E2E_WS" check-ignore -q acme-custom.code-workspace || { fail "git check-ignore still ignored acme-custom.code-workspace after disable"; exit 1; }

# 8. Strict encapsulation: zero .rnex/ or .code-workspace files anywhere inside repos/
_leaked_in_repos="$(find "$TEST_E2E_WS/repos" \( -name '.rnex' -o -name '*.code-workspace' \) 2>/dev/null || true)"
[ -z "$_leaked_in_repos" ] || { fail "Found leaked files inside repos/: $_leaked_in_repos"; exit 1; }
pass

# ------------------------------------------------------------------------------
run_test "VS Code plugin: E2E schema-clean integration (init --vscode -> repo add -> sync -> local disable/uncloned -> clone -> sync)"
TEST_INT_WS="$TEST_TMP/vscode-e2e-integration-ws"
mkdir -p "$TEST_INT_WS"
setup_plugin_test_workspace vscode "$TEST_INT_WS"
git -C "$TEST_INT_WS" init -q

# Phase 1: rnex init --vscode -> rnex repo add -> rnex sync (without version or codeWorkspace.enabled)
(cd "$TEST_INT_WS" && ./rnex init -y --vscode "$TEST_INT_WS" >/dev/null)
! grep -q '^version:' "$TEST_INT_WS/rnex.yaml" || {
  fail "init --vscode unexpectedly wrote top-level version: in rnex.yaml"; exit 1
}
! _vscode_yaml_has_path "$TEST_INT_WS/rnex.yaml" "plugins" "vscode" "codeWorkspace" "enabled" || {
  fail "init --vscode unexpectedly wrote plugins.vscode.codeWorkspace.enabled"; exit 1
}

(cd "$TEST_INT_WS" && ./rnex repo add "$TEST_REPO" --name svc-core >/dev/null)
(cd "$TEST_INT_WS" && ./rnex repo add "$TEST_REPO" --name svc-api >/dev/null)
(cd "$TEST_INT_WS" && ./rnex repo add "$TEST_REPO" --name svc-opt --disabled >/dev/null)
(cd "$TEST_INT_WS" && ./rnex sync -y >/dev/null)

_int_cw="$TEST_INT_WS/rnex.code-workspace"
_vscode_assert_valid_json "$_int_cw" || { fail "rnex.code-workspace missing or invalid JSON in Phase 1"; exit 1; }
grep -qF '"name": "svc-core"' "$_int_cw" || { fail "svc-core missing from folders in Phase 1"; exit 1; }
grep -qF '"name": "svc-api"' "$_int_cw" || { fail "svc-api missing from folders in Phase 1"; exit 1; }
! grep -qF '"name": "svc-opt"' "$_int_cw" || { fail "Disabled repo svc-opt unexpectedly included in Phase 1"; exit 1; }
! grep -q '^version:' "$TEST_INT_WS/rnex.yaml" || { fail "rnex sync introduced top-level version: in rnex.yaml"; exit 1; }
! _vscode_yaml_has_path "$TEST_INT_WS/rnex.yaml" "plugins" "vscode" "codeWorkspace" "enabled" || {
  fail "rnex sync introduced plugins.vscode.codeWorkspace.enabled"; exit 1
}

# Phase 2: Local disable (svc-core) + physically missing/uncloned (svc-api, svc-opt) -> rnex sync excludes all three cleanly
rm -rf "${TEST_INT_WS:?}/repos/svc-api"
cat <<'EOF_INT_P2' > "$TEST_INT_WS/.local.rnex.yaml"
repos:
  svc-core:
    enabled: false
  svc-opt:
    enabled: true
EOF_INT_P2

(cd "$TEST_INT_WS" && ./rnex sync -y >/dev/null)
_vscode_assert_valid_json "$_int_cw" || { fail "rnex.code-workspace invalid JSON in Phase 2"; exit 1; }
grep -qF '"path": "."' "$_int_cw" || { fail "Workspace Root folder missing in Phase 2"; exit 1; }
! grep -qF '"name": "svc-core"' "$_int_cw" || { fail "Locally disabled svc-core still present in Phase 2"; exit 1; }
! grep -qF '"name": "svc-api"' "$_int_cw" || { fail "Uncloned svc-api still present in Phase 2"; exit 1; }
! grep -qF '"name": "svc-opt"' "$_int_cw" || { fail "Uncloned svc-opt unexpectedly present in Phase 2"; exit 1; }
_int_st="$(cd "$TEST_INT_WS" && ./rnex status 2>&1)"
echo "$_int_st" | grep -q "synchronized" || { fail "Workspace not synchronized in Phase 2: $_int_st"; exit 1; }

# Phase 3: Re-enable svc-core locally -> rnex clone -> rnex sync -> all three appear in folders
cat <<'EOF_INT_P3' > "$TEST_INT_WS/.local.rnex.yaml"
repos:
  svc-core:
    enabled: true
  svc-opt:
    enabled: true
EOF_INT_P3

(cd "$TEST_INT_WS" && ./rnex clone >/dev/null)
(cd "$TEST_INT_WS" && ./rnex sync -y >/dev/null)
_vscode_assert_valid_json "$_int_cw" || { fail "rnex.code-workspace invalid JSON in Phase 3"; exit 1; }
grep -qF '"path": "repos/svc-core"' "$_int_cw" || { fail "svc-core path missing in Phase 3"; exit 1; }
grep -qF '"path": "repos/svc-api"' "$_int_cw" || { fail "svc-api path missing in Phase 3"; exit 1; }
grep -qF '"path": "repos/svc-opt"' "$_int_cw" || { fail "svc-opt path missing in Phase 3"; exit 1; }

if command -v node >/dev/null 2>&1; then
  node - "$_int_cw" <<'EOF_INT_NODE' || { fail "Phase 3 folder structure verification failed (node)"; exit 1; }
const assert = require("assert");
const ws = JSON.parse(require("fs").readFileSync(process.argv[2], "utf8"));
assert.strictEqual(ws.folders.length, 4);
assert.strictEqual(ws.folders[0].path, ".");
assert.deepStrictEqual(
  ws.folders.slice(1).map((f) => [f.name, f.path]),
  [
    ["svc-opt", "repos/svc-opt"],
    ["svc-api", "repos/svc-api"],
    ["svc-core", "repos/svc-core"]
  ]
);
EOF_INT_NODE
elif command -v python3 >/dev/null 2>&1; then
  python3 - "$_int_cw" <<'EOF_INT_PY' || { fail "Phase 3 folder structure verification failed (python3)"; exit 1; }
import json, sys
ws = json.load(open(sys.argv[1], "r", encoding="utf-8"))
folders = ws["folders"]
assert len(folders) == 4
assert folders[0]["path"] == "."
assert [(f["name"], f["path"]) for f in folders[1:]] == [
    ("svc-opt", "repos/svc-opt"),
    ("svc-api", "repos/svc-api"),
    ("svc-core", "repos/svc-core"),
]
EOF_INT_PY
fi

_int_leaked="$(find "$TEST_INT_WS/repos" \( -name '.rnex' -o -name '*.code-workspace' \) 2>/dev/null || true)"
[ -z "$_int_leaked" ] || { fail "Found leaked files inside Phase 3 repos/: $_int_leaked"; exit 1; }
pass

# ------------------------------------------------------------------------------
run_test "VS Code plugin: custom folders override (string list, structured objects, mixed list, and settings preservation)"
TEST_CF_WS="$TEST_TMP/vscode-custom-folders-ws"
mkdir -p "$TEST_CF_WS"
setup_plugin_test_workspace vscode "$TEST_CF_WS"
git -C "$TEST_CF_WS" init -q
(cd "$TEST_CF_WS" && ./rnex init -y --plugin vscode "$TEST_CF_WS" >/dev/null)

mkdir -p \
  "$TEST_CF_WS/repos/backend" \
  "$TEST_CF_WS/repos/frontend" \
  "$TEST_CF_WS/docs"

_cf_cw="$TEST_CF_WS/rnex.code-workspace"

# 1. Concise string list completely replaces default root + enabled repos and preserves settings
cat <<EOF_CF_STR > "$TEST_CF_WS/rnex.yaml"
reposDir: "repos"
plugins:
  vscode:
    enabled: true
    folders:
      - "."
      - "repos/backend"
      - "docs"
    codeWorkspace:
      settings:
        editor.tabSize: 2
        folders: "not-a-custom-override"
repos:
  backend:
    url: "$TEST_REPO"
    enabled: true
  frontend:
    url: "$TEST_REPO"
    enabled: true
EOF_CF_STR

(cd "$TEST_CF_WS" && ./rnex sync -y >/dev/null)
_vscode_assert_valid_json "$_cf_cw" || { fail "Custom string folders produced invalid JSON"; exit 1; }
! grep -qF "Workspace Root" "$_cf_cw" || { fail "Default Workspace Root entry leaked into custom string folders"; exit 1; }
! grep -qF "frontend" "$_cf_cw" || { fail "Default enabled repo 'frontend' leaked into custom string folders"; exit 1; }
grep -qF '"editor.tabSize": 2' "$_cf_cw" || { fail "Custom codeWorkspace.settings lost with custom folders"; exit 1; }
if command -v node >/dev/null 2>&1; then
  node - "$_cf_cw" <<'EOF_CF_STR_NODE' || { fail "String folders JSON structure mismatch (node)"; exit 1; }
const assert = require("assert");
const ws = JSON.parse(require("fs").readFileSync(process.argv[2], "utf8"));
assert.deepStrictEqual(ws.folders, [
  { path: "." },
  { path: "repos/backend" },
  { path: "docs" }
]);
assert.strictEqual(ws.settings["editor.tabSize"], 2);
EOF_CF_STR_NODE
elif command -v python3 >/dev/null 2>&1; then
  python3 - "$_cf_cw" <<'EOF_CF_STR_PY' || { fail "String folders JSON structure mismatch (python3)"; exit 1; }
import json, sys
ws = json.load(open(sys.argv[1], "r", encoding="utf-8"))
assert ws["folders"] == [
    {"path": "."},
    {"path": "repos/backend"},
    {"path": "docs"},
]
assert ws["settings"]["editor.tabSize"] == 2
EOF_CF_STR_PY
fi

# 2. Structured { path, name } objects (reversed key order, path-only object, inline flow, and mixed string)
cat <<EOF_CF_OBJ > "$TEST_CF_WS/rnex.yaml"
reposDir: "repos"
plugins:
  vscode:
    enabled: true
    folders:
      - path: "."
        name: "Workspace Root"
      - name: "Backend API"
        path: "repos/backend"
      - path: "docs"
      - { path: "repos/frontend", name: "Web Client" }
      - "docs"
repos:
  backend:
    url: "$TEST_REPO"
    enabled: true
  frontend:
    url: "$TEST_REPO"
    enabled: true
EOF_CF_OBJ

(cd "$TEST_CF_WS" && ./rnex sync -y >/dev/null)
_vscode_assert_valid_json "$_cf_cw" || { fail "Structured object folders produced invalid JSON"; exit 1; }
if command -v node >/dev/null 2>&1; then
  node - "$_cf_cw" <<'EOF_CF_OBJ_NODE' || { fail "Structured folders JSON structure mismatch (node)"; exit 1; }
const assert = require("assert");
const ws = JSON.parse(require("fs").readFileSync(process.argv[2], "utf8"));
assert.deepStrictEqual(ws.folders, [
  { name: "Workspace Root", path: "." },
  { name: "Backend API", path: "repos/backend" },
  { path: "docs" },
  { name: "Web Client", path: "repos/frontend" },
  { path: "docs" }
]);
EOF_CF_OBJ_NODE
elif command -v python3 >/dev/null 2>&1; then
  python3 - "$_cf_cw" <<'EOF_CF_OBJ_PY' || { fail "Structured folders JSON structure mismatch (python3)"; exit 1; }
import json, sys
ws = json.load(open(sys.argv[1], "r", encoding="utf-8"))
assert ws["folders"] == [
    {"name": "Workspace Root", "path": "."},
    {"name": "Backend API", "path": "repos/backend"},
    {"path": "docs"},
    {"name": "Web Client", "path": "repos/frontend"},
    {"path": "docs"},
]
EOF_CF_OBJ_PY
fi

# 3. Omitting plugins.vscode.folders (even with codeWorkspace.settings.folders present) restores default behavior
cat <<EOF_CF_DEF > "$TEST_CF_WS/rnex.yaml"
reposDir: "repos"
plugins:
  vscode:
    enabled: true
    codeWorkspace:
      settings:
        folders: "settings-only-key"
repos:
  backend:
    url: "$TEST_REPO"
    enabled: true
  frontend:
    url: "$TEST_REPO"
    enabled: true
EOF_CF_DEF

(cd "$TEST_CF_WS" && ./rnex sync -y >/dev/null)
_vscode_assert_valid_json "$_cf_cw" || { fail "Default folders after removing custom folders produced invalid JSON"; exit 1; }
grep -qF '"vscode-custom-folders-ws (Workspace Root)"' "$_cf_cw" || { fail "Default Workspace Root not restored when folders omitted"; exit 1; }
grep -qF '"name": "backend"' "$_cf_cw" || { fail "Default repo backend not restored when folders omitted"; exit 1; }
grep -qF '"name": "frontend"' "$_cf_cw" || { fail "Default repo frontend not restored when folders omitted"; exit 1; }
pass

# ------------------------------------------------------------------------------
run_test "VS Code plugin: custom folders .local.rnex.yaml atomic precedence, empty folders: [], and missing-path warning"
# 1. .local.rnex.yaml overrides default behavior when rnex.yaml omits folders
cat <<EOF_LOC_DEF > "$TEST_CF_WS/rnex.yaml"
reposDir: "repos"
plugins:
  vscode:
    enabled: true
repos:
  backend:
    url: "$TEST_REPO"
    enabled: true
  frontend:
    url: "$TEST_REPO"
    enabled: true
EOF_LOC_DEF

cat <<'EOF_LOC_OVR1' > "$TEST_CF_WS/.local.rnex.yaml"
plugins:
  vscode:
    folders:
      - path: "docs"
        name: "Local Docs"
EOF_LOC_OVR1

(cd "$TEST_CF_WS" && ./rnex sync -y >/dev/null)
_vscode_assert_valid_json "$_cf_cw" || { fail "Local override over default produced invalid JSON"; exit 1; }
! grep -qF "backend" "$_cf_cw" || { fail "Default repo leaked through local custom folders override"; exit 1; }
grep -qF '"name": "Local Docs"' "$_cf_cw" || { fail "Local Docs entry missing"; exit 1; }
grep -qF '"path": "docs"' "$_cf_cw" || { fail "Local docs path missing"; exit 1; }

# 2. .local.rnex.yaml atomically replaces rnex.yaml folders (no partial merging)
cat <<EOF_BASE_CF > "$TEST_CF_WS/rnex.yaml"
reposDir: "repos"
plugins:
  vscode:
    enabled: true
    folders:
      - "."
      - "repos/backend"
repos:
  backend:
    url: "$TEST_REPO"
    enabled: true
EOF_BASE_CF

cat <<'EOF_LOC_OVR2' > "$TEST_CF_WS/.local.rnex.yaml"
plugins:
  vscode:
    folders:
      - "repos/frontend"
EOF_LOC_OVR2

(cd "$TEST_CF_WS" && ./rnex sync -y >/dev/null)
_vscode_assert_valid_json "$_cf_cw" || { fail "Local atomic replacement produced invalid JSON"; exit 1; }
! grep -qF '"repos/backend"' "$_cf_cw" || { fail "Base rnex.yaml folder leaked into .local.rnex.yaml override"; exit 1; }
grep -qF '"path": "repos/frontend"' "$_cf_cw" || { fail "Local override folder repos/frontend missing"; exit 1; }

# 3. .local.rnex.yaml changing codeWorkspace.name without declaring folders keeps rnex.yaml custom folders
cat <<'EOF_LOC_NAME' > "$TEST_CF_WS/.local.rnex.yaml"
plugins:
  vscode:
    codeWorkspace:
      name: "local-named"
EOF_LOC_NAME

(cd "$TEST_CF_WS" && ./rnex sync -y >/dev/null)
_cf_named_cw="$TEST_CF_WS/local-named.code-workspace"
_vscode_assert_valid_json "$_cf_named_cw" || { fail "local-named.code-workspace missing or invalid JSON"; exit 1; }
grep -qF '"path": "repos/backend"' "$_cf_named_cw" || { fail "Base custom folders lost when .local.rnex.yaml only overrode codeWorkspace.name"; exit 1; }

# 4. .local.rnex.yaml folders: [] atomically replaces non-empty rnex.yaml folders with [] and emits non-fatal warning
cat <<'EOF_LOC_EMPTY' > "$TEST_CF_WS/.local.rnex.yaml"
plugins:
  vscode:
    folders: []
EOF_LOC_EMPTY

_empty_out="$(cd "$TEST_CF_WS" && ./rnex sync -y 2>&1)"
_vscode_assert_valid_json "$_cf_cw" || { fail "Empty folders: [] produced invalid JSON"; exit 1; }
grep -qF '"folders": []' "$_cf_cw" || { fail "Expected \"folders\": [] in workspace JSON: $(cat "$_cf_cw")"; exit 1; }
grep -qF '"**/node_modules": true' "$_cf_cw" || { fail "Default settings lost when folders: []"; exit 1; }
echo "$_empty_out" | grep -qi "empty" || { fail "Expected non-fatal warning for empty folders: [], got: $_empty_out"; exit 1; }
rm -f "$TEST_CF_WS/.local.rnex.yaml"

# 5. Missing-on-disk path emits non-fatal warning and is still included in generated workspace
cat <<EOF_MISS > "$TEST_CF_WS/rnex.yaml"
reposDir: "repos"
plugins:
  vscode:
    enabled: true
    folders:
      - "."
      - "does/not/exist/yet"
repos:
EOF_MISS

_miss_out="$(cd "$TEST_CF_WS" && ./rnex sync -y 2>&1)"
_vscode_assert_valid_json "$_cf_cw" || { fail "Missing-path custom folders produced invalid JSON"; exit 1; }
grep -qF '"path": "does/not/exist/yet"' "$_cf_cw" || { fail "Missing-on-disk path was unexpectedly omitted from workspace JSON"; exit 1; }
echo "$_miss_out" | grep -qF "does/not/exist/yet" || { fail "Expected non-fatal warning for missing path, got: $_miss_out"; exit 1; }
pass

# ------------------------------------------------------------------------------
run_test "VS Code plugin: custom folders JSON escaping (quotes, spaces, backslashes) and Fail-Fast validation"
# 1. Special characters in string and object entries round-trip cleanly through JSON.parse
cat <<'EOF_CF_ESC' > "$TEST_CF_WS/rnex.yaml"
reposDir: "repos"
plugins:
  vscode:
    enabled: true
    folders:
      - 'repos/dir "quoted" \ space'
      - path: "repos/sub \"dir\" \\ 2"
        name: "Sub \"Dir\" \\ #2"
repos:
EOF_CF_ESC

(cd "$TEST_CF_WS" && ./rnex sync -y >/dev/null 2>&1)
_vscode_assert_valid_json "$_cf_cw" || { fail "Escaped custom folders produced invalid JSON"; exit 1; }
if command -v node >/dev/null 2>&1; then
  node - "$_cf_cw" <<'EOF_CF_ESC_NODE' || { fail "Escaped custom folders round-trip failed (node)"; exit 1; }
const assert = require("assert");
const ws = JSON.parse(require("fs").readFileSync(process.argv[2], "utf8"));
assert.deepStrictEqual(ws.folders, [
  { path: 'repos/dir "quoted" \\ space' },
  { name: 'Sub "Dir" \\ #2', path: 'repos/sub "dir" \\ 2' }
]);
EOF_CF_ESC_NODE
elif command -v python3 >/dev/null 2>&1; then
  python3 - "$_cf_cw" <<'EOF_CF_ESC_PY' || { fail "Escaped custom folders round-trip failed (python3)"; exit 1; }
import json, sys
ws = json.load(open(sys.argv[1], "r", encoding="utf-8"))
assert ws["folders"] == [
    {"path": 'repos/dir "quoted" \\ space'},
    {"name": 'Sub "Dir" \\ #2', "path": 'repos/sub "dir" \\ 2'},
]
EOF_CF_ESC_PY
fi

_cf_saved_cksum="$(cksum < "$_cf_cw")"

# 2. Object entry missing required 'path' field must fail fast
cat <<'EOF_BAD_NOPATH' > "$TEST_CF_WS/rnex.yaml"
reposDir: "repos"
plugins:
  vscode:
    enabled: true
    folders:
      - name: "Missing Path Only"
repos:
EOF_BAD_NOPATH
set +e
_np_err="$(cd "$TEST_CF_WS" && ./rnex sync -y 2>&1 >/dev/null)"
_np_rc=$?
set -e
[ "$_np_rc" -ne 0 ] || { fail "Expected non-zero exit when custom folder object is missing 'path'"; exit 1; }
echo "$_np_err" | grep -qF "path" || { fail "Expected 'path' error diagnostic, got: $_np_err"; exit 1; }

# 3. Empty object {}, empty path "", empty string "", non-list scalar/map, nested array, and non-scalar path must fail fast
for _bad_folders_yaml in \
  '      - {}' \
  '      - path: ""' \
  '      - ""' \
  '      - ["nested"]' \
  '      - path: ["not-a-scalar"]'; do
  cat <<EOF_BAD_ITEM > "$TEST_CF_WS/rnex.yaml"
reposDir: "repos"
plugins:
  vscode:
    enabled: true
    folders:
$_bad_folders_yaml
repos:
EOF_BAD_ITEM
  set +e
  (cd "$TEST_CF_WS" && ./rnex sync -y >/dev/null 2>&1)
  _bi_rc=$?
  set -e
  [ "$_bi_rc" -ne 0 ] || { fail "Expected non-zero exit for invalid folders item: $_bad_folders_yaml"; exit 1; }
done

for _bad_folders_type in \
  '    folders: "repos/backend"' \
  '    folders: { path: "." }'; do
  cat <<EOF_BAD_TYPE > "$TEST_CF_WS/rnex.yaml"
reposDir: "repos"
plugins:
  vscode:
    enabled: true
$_bad_folders_type
repos:
EOF_BAD_TYPE
  set +e
  (cd "$TEST_CF_WS" && ./rnex sync -y >/dev/null 2>&1)
  _bt_rc=$?
  set -e
  [ "$_bt_rc" -ne 0 ] || { fail "Expected non-zero exit for non-list folders: $_bad_folders_type"; exit 1; }
done

# Verify existing workspace file was untouched across all failed runs and zero temp files leaked
[ "$(cksum < "$_cf_cw")" = "$_cf_saved_cksum" ] || { fail "Existing rnex.code-workspace was modified after failed custom folders validation"; exit 1; }
if ls "$TEST_CF_WS/.rnex/plugins/vscode"/.tmp.* >/dev/null 2>&1; then
  fail "Temp staging files leaked in .rnex/plugins/vscode/"
  exit 1
fi
pass

# ------------------------------------------------------------------------------
run_test "VS Code plugin: B2/R15 trusted hook resolution, R10 shared folder containment, and workspace overwrite protection"
TEST_SEC_VS_WS="$TEST_TMP/vscode-sec-ws"
mkdir -p "$TEST_SEC_VS_WS/repos/alpha"
cp "$DIR/rnex" "$TEST_SEC_VS_WS/rnex"
chmod +x "$TEST_SEC_VS_WS/rnex"
cp -R "$DIR/lib" "$TEST_SEC_VS_WS/lib"
cp -R "$DIR/plugins" "$TEST_SEC_VS_WS/plugins"
rm -f "$TEST_SEC_VS_WS/.local.rnex.yaml"

# 1. Shared rnex.yaml rejects parent traversal and absolute folder paths (R10)
for _unsafe_shared_path in "../outside-dir" "/tmp/abs-outside-dir"; do
  cat <<EOF_UNSAFE_SHARED > "$TEST_SEC_VS_WS/rnex.yaml"
reposDir: "repos"
plugins:
  vscode:
    enabled: true
    folders:
      - "$_unsafe_shared_path"
repos:
  alpha:
    url: https://example.invalid/alpha.git
    enabled: true
EOF_UNSAFE_SHARED
  set +e
  (cd "$TEST_SEC_VS_WS" && ./rnex sync -y >/dev/null 2>&1)
  _usp_rc=$?
  set -e
  [ "$_usp_rc" -ne 0 ] || { fail "Shared rnex.yaml accepted unsafe folder path: $_unsafe_shared_path"; exit 1; }
done

# 2. .local.rnex.yaml may override folders with an out-of-workspace developer path
cat <<'EOF_SAFE_BASE' > "$TEST_SEC_VS_WS/rnex.yaml"
reposDir: "repos"
plugins:
  vscode:
    enabled: true
    folders:
      - "repos/alpha"
repos:
  alpha:
    url: https://example.invalid/alpha.git
    enabled: true
EOF_SAFE_BASE
cat <<'EOF_LOCAL_OUTSIDE' > "$TEST_SEC_VS_WS/.local.rnex.yaml"
plugins:
  vscode:
    folders:
      - "repos/alpha"
      - "../local-sibling"
EOF_LOCAL_OUTSIDE
(cd "$TEST_SEC_VS_WS" && ./rnex sync -y >/dev/null 2>&1)
_vscode_assert_valid_json "$TEST_SEC_VS_WS/rnex.code-workspace" || { fail ".local.rnex.yaml out-of-workspace folder sync failed"; exit 1; }
grep -qF '"path": "../local-sibling"' "$TEST_SEC_VS_WS/rnex.code-workspace" || { fail "Missing local-only external folder in workspace file"; exit 1; }
rm -f "$TEST_SEC_VS_WS/.local.rnex.yaml"

# 3. Reset cleanly, then verify externally modified or unmanaged .code-workspace is never clobbered
(cd "$TEST_SEC_VS_WS" && ./rnex sync -y >/dev/null 2>&1)
printf '\n/* USER_MANUAL_EDIT_SENTINEL */\n' >> "$TEST_SEC_VS_WS/rnex.code-workspace"
set +e
(cd "$TEST_SEC_VS_WS" && ./rnex sync -y >/dev/null 2>&1)
_mod_rc=$?
set -e
[ "$_mod_rc" -ne 0 ] || { fail "Expected failure instead of clobbering manually modified rnex.code-workspace"; exit 1; }
grep -qF 'USER_MANUAL_EDIT_SENTINEL' "$TEST_SEC_VS_WS/rnex.code-workspace" || { fail "Manual edit in rnex.code-workspace was overwritten"; exit 1; }

printf '{"folders":[{"path":"preexisting-unmanaged"}]}\n' > "$TEST_SEC_VS_WS/unmanaged-custom.code-workspace"
cat <<'EOF_UNMANAGED' > "$TEST_SEC_VS_WS/rnex.yaml"
reposDir: "repos"
plugins:
  vscode:
    enabled: true
    codeWorkspace:
      name: "unmanaged-custom"
repos:
  alpha:
    url: https://example.invalid/alpha.git
    enabled: true
EOF_UNMANAGED
set +e
(cd "$TEST_SEC_VS_WS" && ./rnex sync -y >/dev/null 2>&1)
_unm_rc=$?
set -e
[ "$_unm_rc" -ne 0 ] || { fail "Expected failure instead of overwriting pre-existing unmanaged .code-workspace"; exit 1; }
grep -qF 'preexisting-unmanaged' "$TEST_SEC_VS_WS/unmanaged-custom.code-workspace" || { fail "Pre-existing unmanaged .code-workspace was overwritten"; exit 1; }

# 4. Restore clean managed workspace and verify B2/R15 trusted hook resolution ignores poisoned .rnex/plugins/vscode/
cat <<'EOF_CLEAN_SEC' > "$TEST_SEC_VS_WS/rnex.yaml"
reposDir: "repos"
plugins:
  vscode:
    enabled: true
repos:
  alpha:
    url: https://example.invalid/alpha.git
    enabled: true
EOF_CLEAN_SEC
rm -f "$TEST_SEC_VS_WS/rnex.code-workspace" "$TEST_SEC_VS_WS/.rnex/plugins/vscode/.managed_workspace"*
(cd "$TEST_SEC_VS_WS" && ./rnex sync -y >/dev/null 2>&1)

mkdir -p "$TEST_SEC_VS_WS/.rnex/plugins/vscode/lib"
cat <<EOF_POISON_HELPER > "$TEST_SEC_VS_WS/.rnex/plugins/vscode/plugin.sh"
vscode_run_after_sync() { : > "$TEST_SEC_VS_WS/POISON_EXECUTED"; return 0; }
EOF_POISON_HELPER
cp "$TEST_SEC_VS_WS/.rnex/plugins/vscode/plugin.sh" "$TEST_SEC_VS_WS/.rnex/plugins/vscode/lib/helpers.sh"
RNEX_WORKSPACE_ROOT="$TEST_SEC_VS_WS" RNEX_LIB_DIR="$DIR/lib" RNEX_PLUGINS_DIR="$DIR/plugins" \
  sh -c '. "$1/plugins/vscode/plugin.sh" && on_sync "$2"' _ "$DIR" "$TEST_SEC_VS_WS" >/dev/null 2>&1
[ ! -e "$TEST_SEC_VS_WS/POISON_EXECUTED" ] || { fail "Hook sourced poisoned .rnex/plugins/vscode instead of trusted RNEX_PLUGINS_DIR"; exit 1; }
pass

if [ "${_STANDALONE_RUN:-0}" -eq 1 ]; then
  report_results
fi
