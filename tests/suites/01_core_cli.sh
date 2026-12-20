#!/bin/sh
# shellcheck shell=sh
# ============================================================================
# tests/suites/01_core_cli.sh — Core CLI & Workspace Lifecycle Tests (Tests 1-11)
# ============================================================================
set -e

[ -n "$DIR" ] && [ -f "$DIR/rnex" ] || DIR="$(cd "$(dirname "$0")/../.." && pwd)"
. "$DIR/tests/test_helper.sh"
setup_test_workspace
cd "$TEST_WORKSPACE"

# --------------------------------------------------------------------------
run_test "Initialize workspace with gitignore and routing instructions"
"$TEST_WORKSPACE/rnex" init -y "$TEST_WORKSPACE" >/dev/null
[ -f "$TEST_WORKSPACE/rnex.yaml" ] || { fail "rnex.yaml missing"; exit 1; }
[ -f "$TEST_WORKSPACE/AGENTS.md" ] || { fail "AGENTS.md missing"; exit 1; }
[ -d "$TEST_WORKSPACE/repos" ] || { fail "repos/ dir missing"; exit 1; }
[ -f "$TEST_WORKSPACE/repos/.gitkeep" ] || { fail "repos/.gitkeep missing"; exit 1; }
[ -f "$TEST_WORKSPACE/.gitignore" ] || { fail ".gitignore missing"; exit 1; }
[ -f "$TEST_WORKSPACE/.ignore" ] || { fail ".ignore missing on 1st init/sync run"; exit 1; }
grep -q '!repos/\*' "$TEST_WORKSPACE/.ignore" || { fail "!repos/* not in .ignore on 1st run"; exit 1; }
grep -q '^sync_stamp$' "$TEST_WORKSPACE/.rnex/.gitignore" || { fail "sync_stamp not in .rnex/.gitignore"; exit 1; }
grep -q 'repos/\*' "$TEST_WORKSPACE/.gitignore" || { fail "repos/* not in .gitignore"; exit 1; }
! grep -q '^\.rnex/' "$TEST_WORKSPACE/.gitignore" || { fail ".rnex/ should not be in .gitignore"; exit 1; }
grep -q '.local.rnex.yaml' "$TEST_WORKSPACE/.gitignore" || { fail ".local.rnex.yaml not in .gitignore"; exit 1; }
pass

# --------------------------------------------------------------------------
run_test "Re-init warns and suggests rnex sync"
_reinit_output="$("$TEST_WORKSPACE/rnex" init -y "$TEST_WORKSPACE" 2>&1)"
echo "$_reinit_output" | grep -qi "already" || { fail "No already-initialized warning"; exit 1; }
echo "$_reinit_output" | grep -q "rnex sync" || { fail "No rnex sync suggestion"; exit 1; }
pass

# --------------------------------------------------------------------------
run_test "Add member repository (clones into repos/ cleanly without member .rnex/)"
"$TEST_WORKSPACE/rnex" repo add "$TEST_REPO" --name test-app >/dev/null
[ -d "$TEST_WORKSPACE/repos/test-app/.git" ] || { fail "Physical clone in repos/test-app missing"; exit 1; }
[ ! -d "$TEST_WORKSPACE/repos/test-app/.rnex" ] || { fail ".rnex/ should not be created in member repo by default"; exit 1; }
grep -q "test-app:" "$TEST_WORKSPACE/rnex.yaml" || { fail "test-app not in rnex.yaml"; exit 1; }
pass

# --------------------------------------------------------------------------
run_test "Batch command execution (rnex exec)"
_exec_out="$("$TEST_WORKSPACE/rnex" exec "git status -s" 2>&1)"
echo "$_exec_out" | grep -q "test-app" || { fail "rnex exec did not execute in test-app"; exit 1; }
echo "$_exec_out" | grep -q "succeeded" || { fail "rnex exec reported failure"; exit 1; }
pass

# --------------------------------------------------------------------------
run_test "Disable and enable repository (rnex repo set)"
"$TEST_WORKSPACE/rnex" repo set test-app --disable >/dev/null
_list_out="$("$TEST_WORKSPACE/rnex" list 2>&1)"
echo "$_list_out" | grep "test-app" | grep -q "disabled" || { fail "test-app not listed as disabled"; exit 1; }

# Disabled repos are skipped by rnex exec
_exec_dis="$("$TEST_WORKSPACE/rnex" exec "echo running" 2>&1)"
! echo "$_exec_dis" | grep -q "running" || { fail "Disabled repo should be skipped by exec"; exit 1; }

"$TEST_WORKSPACE/rnex" repo set test-app --enable >/dev/null
_list_en="$("$TEST_WORKSPACE/rnex" list 2>&1)"
echo "$_list_en" | grep "test-app" | grep -q "enabled" || { fail "test-app not listed as enabled"; exit 1; }
pass

# --------------------------------------------------------------------------
run_test "Clone command restores missing repositories"
# Temporarily remove test-app physical folder
rm -rf "$TEST_WORKSPACE/repos/test-app"
[ ! -d "$TEST_WORKSPACE/repos/test-app" ] || { fail "Failed to remove test-app dir"; exit 1; }

"$TEST_WORKSPACE/rnex" clone >/dev/null
[ -d "$TEST_WORKSPACE/repos/test-app/.git" ] || { fail "rnex clone did not restore test-app"; exit 1; }

# Test single-repo clone (rnex repo clone <name>) restores targeted repository
rm -rf "$TEST_WORKSPACE/repos/test-app"
[ ! -d "$TEST_WORKSPACE/repos/test-app" ] || { fail "Failed to remove test-app dir"; exit 1; }
"$TEST_WORKSPACE/rnex" repo clone test-app >/dev/null
[ -d "$TEST_WORKSPACE/repos/test-app/.git" ] || { fail "rnex repo clone did not restore test-app"; exit 1; }
pass

# --------------------------------------------------------------------------
run_test "Idempotent rnex sync, read-only status, rejection of status --fix, and removal of fix"
# Assert that running rnex fix exits with non-zero status and unknown command error
set +e
_fix_err="$("$TEST_WORKSPACE/rnex" fix 2>&1)"
_fix_rc=$?
set -e
[ "$_fix_rc" -ne 0 ] || { fail "rnex fix unexpectedly exited 0"; exit 1; }
echo "$_fix_err" | grep -q "Unknown command: fix" || { fail "rnex fix did not fail with Unknown command"; exit 1; }

# Assert that status --fix is rejected with error pointing to rnex sync
set +e
_status_fix_err="$("$TEST_WORKSPACE/rnex" status --fix 2>&1)"
_status_fix_rc=$?
set -e
[ "$_status_fix_rc" -ne 0 ] || { fail "rnex status --fix unexpectedly exited 0"; exit 1; }
echo "$_status_fix_err" | grep -q "Use 'rnex sync'" || { fail "rnex status --fix did not fail with migration message"; exit 1; }

# Read-only status reports out of sync when sync stamp is missing
rm -f "$TEST_WORKSPACE/.rnex/sync_stamp"
_status_out="$("$TEST_WORKSPACE/rnex" status 2>&1)"
echo "$_status_out" | grep -q "out of sync" || { fail "rnex status did not report missing sync stamp"; exit 1; }

# Reconcile with rnex sync (verify .ignore created on 1st sync even when .gitignore is missing)
rm -f "$TEST_WORKSPACE/.ignore" "$TEST_WORKSPACE/.gitignore"
"$TEST_WORKSPACE/rnex" sync >/dev/null
[ -f "$TEST_WORKSPACE/.gitignore" ] || { fail "rnex sync did not recreate .gitignore"; exit 1; }
[ -f "$TEST_WORKSPACE/.ignore" ] || { fail "rnex sync did not recreate .ignore on 1st run"; exit 1; }
[ -f "$TEST_WORKSPACE/.rnex/sync_stamp" ] || { fail "rnex sync did not create sync_stamp"; exit 1; }
_status_synced="$("$TEST_WORKSPACE/rnex" status 2>&1)"
echo "$_status_synced" | grep -q "synchronized" || { fail "rnex status did not report synchronized status"; exit 1; }
pass

# --------------------------------------------------------------------------
run_test "Auto-sync triggers on config change across commands and prompt hook"
# 1. Edit rnex.yaml: invalidate stamp
rm -f "$TEST_WORKSPACE/.ignore"
echo "# modified config" >> "$TEST_WORKSPACE/rnex.yaml"
# Next workspace command (e.g. rnex list) should auto-reconcile and recreate .ignore and update stamp
"$TEST_WORKSPACE/rnex" list >/dev/null
[ -f "$TEST_WORKSPACE/.ignore" ] || { fail "rnex list did not auto-sync when rnex.yaml changed"; exit 1; }
_stamp_after_edit="$(cat "$TEST_WORKSPACE/.rnex/sync_stamp" 2>/dev/null)"

# 2. Create .local.rnex.yaml: invalidate stamp
rm -f "$TEST_WORKSPACE/.ignore"
printf 'repos: {}\n' > "$TEST_WORKSPACE/.local.rnex.yaml"
"$TEST_WORKSPACE/rnex" list >/dev/null
[ -f "$TEST_WORKSPACE/.ignore" ] || { fail "rnex list did not auto-sync when .local.rnex.yaml created"; exit 1; }
_stamp_after_local="$(cat "$TEST_WORKSPACE/.rnex/sync_stamp" 2>/dev/null)"
[ "$_stamp_after_local" != "$_stamp_after_edit" ] || { fail "sync stamp was not updated after .local.rnex.yaml created"; exit 1; }

# 3. Delete .local.rnex.yaml: invalidate stamp
rm -f "$TEST_WORKSPACE/.ignore"
rm -f "$TEST_WORKSPACE/.local.rnex.yaml"
"$TEST_WORKSPACE/rnex" list >/dev/null
[ -f "$TEST_WORKSPACE/.ignore" ] || { fail "rnex list did not auto-sync when .local.rnex.yaml deleted"; exit 1; }
_stamp_after_del="$(cat "$TEST_WORKSPACE/.rnex/sync_stamp" 2>/dev/null)"
[ "$_stamp_after_del" != "$_stamp_after_local" ] || { fail "sync stamp was not updated after .local.rnex.yaml deleted"; exit 1; }

# 3b. Invalid config in .local.rnex.yaml must fail fast during check_auto_sync (not swallowed by rnex list)
printf 'git_hooks: false\n' > "$TEST_WORKSPACE/.local.rnex.yaml"
set +e
_invalid_auto_err="$("$TEST_WORKSPACE/rnex" list 2>&1)"
_invalid_auto_rc=$?
set -e
[ "$_invalid_auto_rc" -ne 0 ] || { fail "rnex list swallowed auto-sync failure for invalid config 'git_hooks: false'"; exit 1; }
echo "$_invalid_auto_err" | grep -q "Deprecated configuration key" || { fail "Expected deprecation error from auto-sync, got: $_invalid_auto_err"; exit 1; }
rm -f "$TEST_WORKSPACE/.local.rnex.yaml"
"$TEST_WORKSPACE/rnex" list >/dev/null

# 4. Generated .rnex/bin/rnex-auto-sync.sh triggers on config change and no-ops when up-to-date
[ -x "$TEST_WORKSPACE/.rnex/bin/rnex-auto-sync.sh" ] || { fail "rnex-auto-sync.sh missing or not executable"; exit 1; }
rm -f "$TEST_WORKSPACE/.ignore"
(cd "$TEST_WORKSPACE" && ./.rnex/bin/rnex-auto-sync.sh)
[ ! -f "$TEST_WORKSPACE/.ignore" ] || { fail "rnex-auto-sync.sh synced unnecessarily when stamp matched"; exit 1; }
echo "# auto-sync script change" >> "$TEST_WORKSPACE/rnex.yaml"
(cd "$TEST_WORKSPACE" && ./.rnex/bin/rnex-auto-sync.sh)
[ -f "$TEST_WORKSPACE/.ignore" ] || { fail "rnex-auto-sync.sh did not auto-reconcile workspace on config change"; exit 1; }

# 5. Shipped shell prompt hook _rnex_auto_sync from 'rnex completion bash' triggers reconciliation (evaluated under bash)
_comp_hook="$("$TEST_WORKSPACE/rnex" completion bash | awk '/^_rnex_auto_sync\(\)/,/^}/')"
[ -n "$_comp_hook" ] || { fail "rnex completion bash did not emit _rnex_auto_sync"; exit 1; }
"$TEST_WORKSPACE/rnex" completion bash | bash -n || { fail "rnex completion bash produced invalid bash syntax"; exit 1; }
rm -f "$TEST_WORKSPACE/.ignore"
touch -t 202001010000 "$TEST_WORKSPACE/.rnex/sync_stamp"
echo "# prompt hook change" >> "$TEST_WORKSPACE/rnex.yaml"
bash -c '
  cd "$1"
  PATH="$1:$PATH"
  export PATH
  eval "$2"
  _rnex_auto_sync
' _ "$TEST_WORKSPACE" "$_comp_hook"
[ -f "$TEST_WORKSPACE/.ignore" ] || { fail "Shipped _rnex_auto_sync did not auto-reconcile workspace"; exit 1; }
pass

# --------------------------------------------------------------------------
run_test "Explicit --config / -c from an external directory"
cd "$TEST_OUTSIDE"
"$TEST_WORKSPACE/rnex" --config "$TEST_WORKSPACE/rnex.yaml" status >/dev/null
"$TEST_WORKSPACE/rnex" -c "$TEST_WORKSPACE/rnex.yaml" list >/dev/null
cd "$TEST_WORKSPACE"
pass

# --------------------------------------------------------------------------
run_test "Remove member repository (unregisters and deletes repos/<name> from disk)"
"$TEST_WORKSPACE/rnex" repo remove test-app >/dev/null
[ ! -e "$TEST_WORKSPACE/repos/test-app" ] || { fail "Physical repo folder was not deleted on remove"; exit 1; }
! grep -q "test-app:" "$TEST_WORKSPACE/rnex.yaml" || { fail "test-app still in rnex.yaml"; exit 1; }
[ -d "$TEST_REPO/src" ] || { fail "Original source repo was deleted"; exit 1; }
pass

# --------------------------------------------------------------------------
run_test "Legacy top-level single-repo and deleted commands fail with unknown command"
for _bad_cmd in add remove enable disable readonly update upgrade hooks rnex-dir; do
  set +e
  _err_out="$("$TEST_WORKSPACE/rnex" "$_bad_cmd" 2>&1)"
  _bad_rc=$?
  set -e
  [ "$_bad_rc" -ne 0 ] || { fail "Command 'rnex $_bad_cmd' unexpectedly exited 0"; exit 1; }
  echo "$_err_out" | grep -qi "Unknown command" || { fail "Command 'rnex $_bad_cmd' did not fail with Unknown command: got '$_err_out'"; exit 1; }
done
pass

# --------------------------------------------------------------------------
run_test "Version command outputs version dynamically from package.json"
_expected_ver="$(grep '"version"' "$DIR/package.json" 2>/dev/null | head -n1 | sed -e 's/.*"version":[[:space:]]*"\([^"]*\)".*/\1/')"
_ver="$("$TEST_WORKSPACE/rnex" version 2>&1)"
echo "$_ver" | grep -q "$_expected_ver" || { fail "Version $_expected_ver not displayed: got $_ver"; exit 1; }
pass

# --------------------------------------------------------------------------
run_test "Swallowed exit codes in cmd_exec and repo exec properly propagated"
"$TEST_WORKSPACE/rnex" repo add "$TEST_REPO" --name repo-exec >/dev/null

set +e
"$TEST_WORKSPACE/rnex" exec "false" >/dev/null 2>&1
_exec_rc=$?
"$TEST_WORKSPACE/rnex" exec "exit 42" >/dev/null 2>&1
_exec_rc42=$?
"$TEST_WORKSPACE/rnex" repo exec repo-exec "exit 42" >/dev/null 2>&1
_repo_exec_rc42=$?
set -e
[ "$_exec_rc" -ne 0 ] || { fail "rnex exec false returned 0"; exit 1; }
[ "$_exec_rc42" -eq 42 ] || { fail "rnex exec exit 42 returned $_exec_rc42 (expected 42)"; exit 1; }
[ "$_repo_exec_rc42" -eq 42 ] || { fail "rnex repo exec exit 42 returned $_repo_exec_rc42 (expected 42)"; exit 1; }
"$TEST_WORKSPACE/rnex" exec "true" >/dev/null
pass

# --------------------------------------------------------------------------
run_test "Shell completion generator (bash, zsh, fish) including readonly"
_zsh_comp="$("$TEST_WORKSPACE/rnex" completion zsh 2>&1)"
echo "$_zsh_comp" | grep -q "compdef rnex" || { fail "zsh completion missing compdef"; exit 1; }
echo "$_zsh_comp" | grep -q "readonly" || { fail "zsh completion missing readonly"; exit 1; }
if command -v zsh >/dev/null 2>&1; then
  printf '%s\n' "$_zsh_comp" | zsh -n || { fail "zsh completion produced invalid zsh syntax"; exit 1; }
fi
_bash_comp="$("$TEST_WORKSPACE/rnex" completion bash 2>&1)"
echo "$_bash_comp" | grep -q "complete -F _rnex_completions" || { fail "bash completion missing complete -F"; exit 1; }
echo "$_bash_comp" | grep -q "readonly" || { fail "bash completion missing readonly"; exit 1; }
echo "$_bash_comp" | grep -q -- "--ignore-hooks sync" || { fail "bash prompt auto-sync missing --ignore-hooks"; exit 1; }
_fish_comp="$("$TEST_WORKSPACE/rnex" completion fish 2>&1)"
echo "$_fish_comp" | grep -q "readonly" || { fail "fish completion missing readonly"; exit 1; }
echo "$_fish_comp" | grep -q -- "--ignore-hooks sync" || { fail "fish prompt auto-sync missing --ignore-hooks"; exit 1; }
set +e
"$TEST_WORKSPACE/rnex" completion tcsh >/dev/null 2>&1
_bad_shell_rc=$?
set -e
[ "$_bad_shell_rc" -ne 0 ] || { fail "Unsupported shell 'tcsh' should exit non-zero"; exit 1; }
pass

# --------------------------------------------------------------------------
run_test "--config / -c pre-flight check_auto_sync detects changes from outside directory"
TEST_CFG_EXT_WS="$TEST_TMP/cfg-ext-ws"
mkdir -p "$TEST_CFG_EXT_WS"
cp "$CLI" "$TEST_CFG_EXT_WS/rnex"
chmod +x "$TEST_CFG_EXT_WS/rnex"
cp "$DIR/package.json" "$TEST_CFG_EXT_WS/package.json"
cp -R "$DIR/lib" "$TEST_CFG_EXT_WS/lib"
cp -R "$DIR/templates" "$TEST_CFG_EXT_WS/templates"
(cd "$TEST_CFG_EXT_WS" && ./rnex init -y >/dev/null)
[ -f "$TEST_CFG_EXT_WS/.rnex/sync_stamp" ] || { fail "sync stamp missing after init"; exit 1; }

printf "\n# modified config\n" >> "$TEST_CFG_EXT_WS/rnex.yaml"

cd "$TEST_OUTSIDE"
_outside_out="$("$TEST_CFG_EXT_WS/rnex" -c "$TEST_CFG_EXT_WS/rnex.yaml" list 2>&1)"
cd "$TEST_WORKSPACE"

_new_sum="$(cd "$TEST_CFG_EXT_WS" && cksum rnex.yaml .local.rnex.yaml 2>/dev/null | cksum | awk '{print $1, $2}')"
_stamp_val="$(cat "$TEST_CFG_EXT_WS/.rnex/sync_stamp" 2>/dev/null)"
[ "$_new_sum" = "$_stamp_val" ] || { fail "Auto-sync was not triggered for custom config from external directory"; exit 1; }
pass

# --------------------------------------------------------------------------
run_test "Exclude docs/, editors/, and tests/ from installations, npm packaging, and Linguist detection"
# 1. Verify package.json files array excludes docs/ and editors/
grep -q '"docs/"' "$DIR/package.json" && { fail "package.json files array still includes docs/"; exit 1; }
grep -q '"editors/"' "$DIR/package.json" && { fail "package.json files array includes editors/"; exit 1; }
grep -q '"rnex"' "$DIR/package.json" || { fail "package.json missing rnex in files"; exit 1; }
grep -q '"lib/"' "$DIR/package.json" || { fail "package.json missing lib/ in files"; exit 1; }
grep -q '"templates/"' "$DIR/package.json" || { fail "package.json missing templates/ in files"; exit 1; }
grep -q '"plugins/"' "$DIR/package.json" || { fail "package.json missing plugins/ in files"; exit 1; }
grep -q '"skills/"' "$DIR/package.json" || { fail "package.json missing skills/ in files"; exit 1; }

# 2. Verify .npmignore excludes /docs/, /editors/, .gitattributes, and plugins/*/tests/
grep -q '/docs/' "$DIR/.npmignore" || { fail ".npmignore missing /docs/"; exit 1; }
grep -q '/editors/' "$DIR/.npmignore" || { fail ".npmignore missing /editors/"; exit 1; }
grep -q '^\.gitattributes$' "$DIR/.npmignore" || { fail ".npmignore missing .gitattributes"; exit 1; }
grep -q 'plugins/\*/tests/' "$DIR/.npmignore" || { fail ".npmignore missing plugins/*/tests/"; exit 1; }

# 3. Verify .gitattributes masks editors/** from GitHub Linguist detection
_linguist_attr="$(git -C "$DIR" check-attr linguist-detectable -- editors/vscode/src/extension.ts 2>/dev/null || true)"
echo "$_linguist_attr" | grep -q 'linguist-detectable: unset' || { fail ".gitattributes did not unset linguist-detectable for editors/**: got '$_linguist_attr'"; exit 1; }

# 4. Verify .gitignore ignores VS Code extension build artifacts and packages
for _ignored_path in editors/vscode/node_modules/pkg editors/vscode/dist/extension.js editors/vscode/repo-nexus-vscode-0.0.1.vsix; do
  git -C "$DIR" check-ignore -q "$_ignored_path" || { fail ".gitignore does not ignore $_ignored_path"; exit 1; }
done

# 5. Verify no tracked .gitkeep files remain in repository
_gitkeep_count="$(git -C "$DIR" ls-files "*.gitkeep" 2>/dev/null | wc -l | tr -d ' ')"
[ "$_gitkeep_count" -eq 0 ] || { fail "Found $_gitkeep_count tracked .gitkeep files"; exit 1; }

# 6. Verify rnex install copies runtime assets and excludes docs/, editors/, and tests/
TEST_CLI_INST_BIN="$TEST_TMP/test-cli-inst-bin"
TEST_CLI_INST_SHARE="$TEST_TMP/test-cli-inst-share"
mkdir -p "$TEST_CLI_INST_BIN" "$TEST_CLI_INST_SHARE/editors/vscode"
touch "$TEST_CLI_INST_SHARE/rnex"
RNEX_INSTALL_DIR="$TEST_CLI_INST_SHARE" "$DIR/rnex" install "$TEST_CLI_INST_BIN" >/dev/null
[ -x "$TEST_CLI_INST_BIN/rnex" ] || { fail "rnex install did not create executable in bin dir"; exit 1; }
[ -d "$TEST_CLI_INST_SHARE/lib" ] || { fail "rnex install did not copy lib/ to install dir"; exit 1; }
[ -d "$TEST_CLI_INST_SHARE/templates" ] || { fail "rnex install did not copy templates/ to install dir"; exit 1; }
[ -d "$TEST_CLI_INST_SHARE/plugins" ] || { fail "rnex install did not copy plugins/ to install dir"; exit 1; }
[ -d "$TEST_CLI_INST_SHARE/skills" ] || { fail "rnex install did not copy skills/ to install dir"; exit 1; }
[ ! -d "$TEST_CLI_INST_SHARE/docs" ] || { fail "rnex install leaked docs/ into install dir"; exit 1; }
[ ! -d "$TEST_CLI_INST_SHARE/editors" ] || { fail "rnex install leaked or retained editors/ in install dir"; exit 1; }
[ ! -d "$TEST_CLI_INST_SHARE/plugins/claude/tests" ] || { fail "rnex install leaked tests into install dir"; exit 1; }
env -i PATH="$TEST_CLI_INST_BIN:/usr/bin:/bin" HOME="$TEST_TMP" "$TEST_CLI_INST_BIN/rnex" version >/dev/null || { fail "Installed rnex failed under clean env -i without RNEX_LIB_DIR"; exit 1; }
env -i PATH="$TEST_CLI_INST_BIN:/usr/bin:/bin" HOME="$TEST_TMP" "$TEST_CLI_INST_BIN/repo-nexus" version >/dev/null || { fail "Installed repo-nexus failed under clean env -i without RNEX_LIB_DIR"; exit 1; }

# 7. Verify scripts/install.sh copies runtime assets and excludes docs/, editors/, and tests/
TEST_SCRIPT_SRC="$TEST_TMP/test-script-src"
TEST_SCRIPT_INST_BIN="$TEST_TMP/test-script-inst-bin"
TEST_SCRIPT_INST_SHARE="$TEST_TMP/test-script-inst-share"
mkdir -p "$TEST_SCRIPT_SRC/docs" "$TEST_SCRIPT_SRC/editors/vscode/src" "$TEST_SCRIPT_INST_BIN" "$TEST_SCRIPT_INST_SHARE"
cp "$DIR/rnex" "$DIR/package.json" "$TEST_SCRIPT_SRC/"
cp -R "$DIR/lib" "$DIR/templates" "$DIR/plugins" "$DIR/skills" "$TEST_SCRIPT_SRC/"
printf '# docs placeholder\n' > "$TEST_SCRIPT_SRC/docs/index.md"
printf 'export function activate() {}\n' > "$TEST_SCRIPT_SRC/editors/vscode/src/extension.ts"
RNEX_REPO_URL="$TEST_SCRIPT_SRC" RNEX_INSTALL_DIR="$TEST_SCRIPT_INST_SHARE" RNEX_BIN_DIR="$TEST_SCRIPT_INST_BIN" sh "$DIR/scripts/install.sh" >/dev/null
[ -x "$TEST_SCRIPT_INST_BIN/rnex" ] || { fail "scripts/install.sh did not create executable in bin dir"; exit 1; }
[ -d "$TEST_SCRIPT_INST_SHARE/lib" ] || { fail "scripts/install.sh did not copy lib/ to install dir"; exit 1; }
[ -d "$TEST_SCRIPT_INST_SHARE/templates" ] || { fail "scripts/install.sh did not copy templates/ to install dir"; exit 1; }
[ -d "$TEST_SCRIPT_INST_SHARE/plugins" ] || { fail "scripts/install.sh did not copy plugins/ to install dir"; exit 1; }
[ -d "$TEST_SCRIPT_INST_SHARE/skills" ] || { fail "scripts/install.sh did not copy skills/ to install dir"; exit 1; }
[ ! -d "$TEST_SCRIPT_INST_SHARE/docs" ] || { fail "scripts/install.sh leaked docs/ into install dir"; exit 1; }
[ ! -d "$TEST_SCRIPT_INST_SHARE/editors" ] || { fail "scripts/install.sh leaked editors/ into install dir"; exit 1; }
[ ! -d "$TEST_SCRIPT_INST_SHARE/plugins/claude/tests" ] || { fail "scripts/install.sh leaked tests into install dir"; exit 1; }

# 8. Verify scripts/install.sh auto-detects local repository checkout without RNEX_REPO_URL
TEST_LOCAL_INST_BIN="$TEST_TMP/test-local-inst-bin"
TEST_LOCAL_INST_SHARE="$TEST_TMP/test-local-inst-share"
mkdir -p "$TEST_LOCAL_INST_BIN" "$TEST_LOCAL_INST_SHARE"
RNEX_INSTALL_DIR="$TEST_LOCAL_INST_SHARE" RNEX_BIN_DIR="$TEST_LOCAL_INST_BIN" sh "$DIR/scripts/install.sh" >/dev/null
[ -x "$TEST_LOCAL_INST_BIN/rnex" ] || { fail "scripts/install.sh local checkout mode did not create executable"; exit 1; }
[ -d "$TEST_LOCAL_INST_SHARE/plugins" ] || { fail "scripts/install.sh local checkout mode did not copy plugins/"; exit 1; }
[ ! -d "$TEST_LOCAL_INST_SHARE/editors" ] || { fail "scripts/install.sh local checkout mode leaked editors/"; exit 1; }

# 9. Verify zero obsolete toolkit/ path references remain in core scripts, lib, plugins, and tests
if grep -rnE '(^|[^a-zA-Z0-9_-])toolkit/' "$DIR/rnex" "$DIR/lib" "$DIR/scripts" "$DIR/plugins" "$DIR/tests/test_cli.sh" "$DIR/tests/test_helper.sh" "$DIR/.npmignore" >/dev/null 2>&1; then
  fail "Obsolete 'toolkit/' path reference found in scripts, lib, or tests"; exit 1
fi
pass

# --------------------------------------------------------------------------
run_test "Terminology audit (zero 'companion' occurrences), SEO keyword presence, and top README image"
if grep -ri --exclude-dir=dist --exclude-dir=cache "companion" "$DIR/README.md" "$DIR/package.json" "$DIR/docs" "$DIR/rnex" "$DIR/lib" "$DIR/templates" "$DIR/plugins" "$DIR/skills" >/dev/null 2>&1; then
  fail "Obsolete term 'companion' found in repository codebase"; exit 1
fi

for _kw in "nexus repository" "meta repository" "nexus repo" "meta repo"; do
  for _file in "$DIR/README.md" "$DIR/package.json" "$DIR/docs/index.md" "$DIR/docs/.vitepress/config.mts"; do
    if ! grep -iq "$_kw" "$_file"; then
      fail "Required SEO keyword '$_kw' missing in $_file"; exit 1
    fi
  done
done

_img_src="$(head -n 10 "$DIR/README.md" | grep '<img ' | sed 's/.*src="\([^"]*\)".*/\1/')"
[ -n "$_img_src" ] || { fail "README.md top 10 lines do not contain an <img> tag"; exit 1; }
[ -f "$DIR/$_img_src" ] || { fail "Hero image '$_img_src' referenced in README.md does not exist"; exit 1; }
pass

# --------------------------------------------------------------------------
run_test "Phase 1 hardening: safe logging, atomic permissions, URL redaction, lock .reclaim recovery, symlink checks, global flag passthrough, and prune/worktree guards"
# 1. log_* uses %s (literal \n and \t are never expanded into control chars)
_log_out="$(sh -c '. "$1/lib/core.sh"; log_info "dir\\nwith\\ttab"' _ "$DIR")"
[ "$_log_out" = '[i] dir\nwith\ttab' ] || { fail "log_info expanded escape sequences: got '$_log_out'"; exit 1; }

# 2. sanitize_url_credentials redacts URI userinfo while preserving SSH SCP & scoped paths
_u1="$(sh -c '. "$1/lib/core.sh"; sanitize_url_credentials "https://alice:s3cr3t@github.com/org/repo.git"' _ "$DIR")"
[ "$_u1" = "https://***@github.com/org/repo.git" ] || { fail "Failed to redact user:pass URL: $_u1"; exit 1; }
_u2="$(sh -c '. "$1/lib/core.sh"; sanitize_url_credentials "https://u:p@ss@github.com/org/repo.git"' _ "$DIR")"
[ "$_u2" = "https://***@github.com/org/repo.git" ] || { fail "Failed to redact password with @: $_u2"; exit 1; }
_u3="$(sh -c '. "$1/lib/core.sh"; sanitize_url_credentials "https://github.com/org/@scoped/repo.git"' _ "$DIR")"
[ "$_u3" = "https://github.com/org/@scoped/repo.git" ] || { fail "Corrupted scoped URL path: $_u3"; exit 1; }
_u4="$(sh -c '. "$1/lib/core.sh"; sanitize_url_credentials "git@github.com:org/repo.git"' _ "$DIR")"
[ "$_u4" = "git@github.com:org/repo.git" ] || { fail "Corrupted SSH SCP URL: $_u4"; exit 1; }

# 3. rnex_atomic_write_file preserves 0600 & 0755 permissions and respects umask for new files
_perm_dir="$TEST_TMP/p1-perm"
mkdir -p "$_perm_dir"
printf 'old\n' > "$_perm_dir/secret.yaml"
chmod 0600 "$_perm_dir/secret.yaml"
printf 'exec\n' > "$_perm_dir/script.sh"
chmod 0755 "$_perm_dir/script.sh"
sh -c '
  . "$1/lib/core.sh"
  t1="$(rnex_mktemp_in "$2" ".t1")" && printf "new\n" > "$t1" && rnex_atomic_write_file "$2/secret.yaml" "$t1"
  t2="$(rnex_mktemp_in "$2" ".t2")" && printf "new\n" > "$t2" && rnex_atomic_write_file "$2/script.sh" "$t2"
  umask 0077
  t3="$(rnex_mktemp_in "$2" ".t3")" && printf "priv\n" > "$t3" && rnex_atomic_write_file "$2/newpriv.yaml" "$t3"
' _ "$DIR" "$_perm_dir"
_m_sec="$(sh -c '. "$1/lib/core.sh"; _rnex_file_mode_octal "$2/secret.yaml"' _ "$DIR" "$_perm_dir")"
_m_exe="$(sh -c '. "$1/lib/core.sh"; _rnex_file_mode_octal "$2/script.sh"' _ "$DIR" "$_perm_dir")"
_m_new="$(sh -c '. "$1/lib/core.sh"; _rnex_file_mode_octal "$2/newpriv.yaml"' _ "$DIR" "$_perm_dir")"
[ "$_m_sec" = "0600" ] || { fail "rnex_atomic_write_file altered 0600 mode to $_m_sec"; exit 1; }
[ "$_m_exe" = "0755" ] || { fail "rnex_atomic_write_file altered 0755 mode to $_m_exe"; exit 1; }
[ "$_m_new" = "0600" ] || { fail "rnex_atomic_write_file ignored umask 0077 (got $_m_new)"; exit 1; }

# 4. rnex_lock_acquire recovers from stale .reclaim deadlock & protects owner nonce
_lock_dir="$TEST_TMP/p1-lock/test.lock"
mkdir -p "$_lock_dir" "${_lock_dir}.reclaim"
printf '999999\n' > "$_lock_dir/pid"
printf '999998\n' > "${_lock_dir}.reclaim/pid"
sh -c '
  . "$1/lib/core.sh"
  rnex_lock_acquire "$2" 5 || exit 1
  # Simulate wrong owner calling release — must NOT remove active lock
  _saved="$_RNEX_LOCK_OWNER"
  _RNEX_LOCK_OWNER="wrong-owner-nonce"
  rnex_lock_release "$2"
  [ -d "$2" ] || exit 2
  _RNEX_LOCK_OWNER="$_saved"
  rnex_lock_release "$2"
  [ ! -d "$2" ] || exit 3
' _ "$DIR" "$_lock_dir" || { fail "Lock .reclaim recovery or owner-nonce release check failed ($?)"; exit 1; }

# 5. rnex_has_symlink_component & rnex_is_path_within_root detect escapes
_sym_ws="$TEST_TMP/p1-sym-ws"
_sym_out="$TEST_TMP/p1-sym-out"
mkdir -p "$_sym_ws/.claude" "$_sym_out"
ln -s "$_sym_out" "$_sym_ws/.claude/skills"
sh -c '
  . "$1/lib/core.sh"
  . "$1/lib/workspace.sh"
  rnex_has_symlink_component "$2" ".claude/skills/foo.md" || exit 1
  ! rnex_has_symlink_component "$2" ".claude/real/foo.md" || exit 2
  ! rnex_is_path_within_root ".claude/skills/foo.md" "$2" || exit 3
  ! rnex_is_path_within_root "../p1-sym-out/x" "$2" || exit 4
  rnex_is_path_within_root "docs/sub/page.md" "$2" || exit 5
' _ "$DIR" "$_sym_ws" || { fail "Symlink/containment helper check failed ($?)"; exit 1; }

# 6. Global option parsing: leading '--', plugin subcommand -c/-H passthrough, dangling -c error
_p1_ws="$TEST_TMP/p1-opt-ws"
mkdir -p "$_p1_ws"
cp "$CLI" "$_p1_ws/rnex"
chmod +x "$_p1_ws/rnex"
cp "$DIR/package.json" "$_p1_ws/package.json"
cp -R "$DIR/lib" "$_p1_ws/lib"
cp -R "$DIR/templates" "$_p1_ws/templates"
(cd "$_p1_ws" && ./rnex init -y >/dev/null)
(cd "$_p1_ws" && ./rnex -- list >/dev/null) || { fail "rnex -- list failed"; exit 1; }
set +e
_dangling_out="$(cd "$_p1_ws" && ./rnex list -c 2>&1)"
_dangling_rc=$?
set -e
[ "$_dangling_rc" -ne 0 ] || { fail "rnex list -c unexpectedly succeeded"; exit 1; }
echo "$_dangling_out" | grep -q "requires a file path argument" || { fail "Unexpected error for dangling -c: $_dangling_out"; exit 1; }

# Verify plugin subcommand receives -c and -H verbatim
_ap_src="$_p1_ws/plugins/argprobe"
mkdir -p "$_ap_src/commands"
cat <<'EOF_AP_YAML' > "$_ap_src/plugin.yaml"
name: argprobe
version: 0.1.0
description: Probe CLI argument forwarding
commands:
  echoargs: "Print received arguments"
EOF_AP_YAML
cat <<'EOF_AP_BIN' > "$_ap_src/commands/echoargs.sh"
#!/bin/sh
printf 'ARGS:%s\n' "$*"
EOF_AP_BIN
chmod +x "$_ap_src/commands/echoargs.sh"
(cd "$_p1_ws" && ./rnex plugin enable argprobe >/dev/null)
_ap_out="$(cd "$_p1_ws" && ./rnex plugin argprobe echoargs -c foo -H 2>&1)"
echo "$_ap_out" | grep -q 'ARGS:-c foo -H' || { fail "Global option parser hijacked plugin args: $_ap_out"; exit 1; }

# 7. Auto-sync skips uninitialized workspaces & custom non-default --config, and never prunes
_uninit_ws="$TEST_TMP/p1-uninit-ws"
mkdir -p "$_uninit_ws"
printf 'repos: {}\nplugins: {}\n' > "$_uninit_ws/rnex.yaml"
(cd "$_uninit_ws" && "$CLI" list >/dev/null)
[ ! -d "$_uninit_ws/.rnex" ] || { fail "rnex list mutated uninitialized workspace without .rnex/sync_stamp"; exit 1; }

# Dirty/unpushed unlisted git repos survive rnex list AND rnex sync; git worktree recognized
_wt_src="$TEST_TMP/p1-wt-src"
mkdir -p "$_wt_src"
git -C "$_wt_src" init -q
git -C "$_wt_src" config user.email "t@example.com"
git -C "$_wt_src" config user.name "Test"
printf 'v1\n' > "$_wt_src/a.txt"
git -C "$_wt_src" add a.txt
git -C "$_wt_src" commit -q -m "init"
git -C "$_wt_src" branch wt-branch

# Clean unlisted clone + dirty unlisted clone + unpushed unlisted clone + git worktree
git clone -q "$_wt_src" "$_p1_ws/repos/unlisted-clean"
git clone -q "$_wt_src" "$_p1_ws/repos/unlisted-dirty"
printf 'wip\n' > "$_p1_ws/repos/unlisted-dirty/wip.txt"
git clone -q "$_wt_src" "$_p1_ws/repos/unlisted-unpushed"
git -C "$_p1_ws/repos/unlisted-unpushed" config user.email "t@example.com"
git -C "$_p1_ws/repos/unlisted-unpushed" config user.name "Test"
printf 'local\n' > "$_p1_ws/repos/unlisted-unpushed/local.txt"
git -C "$_p1_ws/repos/unlisted-unpushed" add local.txt
git -C "$_p1_ws/repos/unlisted-unpushed" commit -q -m "unpushed"
git -C "$_wt_src" worktree add -q "$_p1_ws/repos/wt-member" wt-branch

# Invalidate stamp and run rnex list (auto-sync) -> MUST NOT prune even unlisted-clean
printf '# trigger auto-sync\n' >> "$_p1_ws/rnex.yaml"
(cd "$_p1_ws" && ./rnex list >/dev/null)
[ -d "$_p1_ws/repos/unlisted-clean" ] || { fail "auto-sync via rnex list pruned unlisted-clean"; exit 1; }
[ -d "$_p1_ws/repos/unlisted-dirty" ] || { fail "auto-sync via rnex list pruned unlisted-dirty"; exit 1; }
[ -d "$_p1_ws/repos/unlisted-unpushed" ] || { fail "auto-sync via rnex list pruned unlisted-unpushed"; exit 1; }

# Custom non-default --config must not trigger auto-sync or prune
printf 'repos: {}\nplugins: {}\n' > "$_p1_ws/alt.yaml"
(cd "$_p1_ws" && ./rnex -c "$_p1_ws/alt.yaml" list >/dev/null)
[ -d "$_p1_ws/repos/unlisted-clean" ] || { fail "rnex -c alt.yaml list pruned unlisted-clean"; exit 1; }

# Explicit rnex sync prunes clean unlisted clone, preserves dirty & unpushed repos
(cd "$_p1_ws" && ./rnex sync -y --quiet)
[ ! -d "$_p1_ws/repos/unlisted-clean" ] || { fail "rnex sync did not prune clean unlisted clone"; exit 1; }
[ -f "$_p1_ws/repos/unlisted-dirty/wip.txt" ] || { fail "rnex sync deleted dirty unlisted repo"; exit 1; }
[ -f "$_p1_ws/repos/unlisted-unpushed/local.txt" ] || { fail "rnex sync deleted unpushed unlisted repo"; exit 1; }

# is_git_repo_dir recognizes linked git worktree (.git file)
sh -c '
  . "$1/lib/core.sh"
  . "$1/lib/repos.sh"
  is_git_repo_dir "$2/repos/wt-member" || exit 1
  _b="$(get_repo_active_branch "$2/repos/wt-member")"
  [ "$_b" = "wt-branch" ] || exit 2
' _ "$DIR" "$_p1_ws" || { fail "is_git_repo_dir / get_repo_active_branch failed on git worktree ($?)"; exit 1; }
pass

# --------------------------------------------------------------------------
run_test "Phase 4 CLI hardening: auto-sync stamp/anti-shadowing, sync flags, init validation, completion, and atomic install"
_p4_uninit="$TEST_TMP/phase4-uninit-ws"
_p4_ws="$TEST_TMP/phase4-cli-ws"
rm -rf "$_p4_uninit" "$_p4_ws"
mkdir -p "$_p4_uninit" "$_p4_ws"

# 1. Uninitialized checkout (rnex.yaml present, NO .rnex/sync_stamp) must NOT trigger _rnex_auto_sync
printf 'repos: {}\nplugins: {}\n' > "$_p4_uninit/rnex.yaml"
_p4_hook="$("$CLI" completion bash | awk '/^_rnex_auto_sync\(\)/,/^}/')"
bash -c '
  cd "$1"
  PATH="$(dirname "$3"):$PATH"
  export PATH
  eval "$2"
  _rnex_auto_sync
' _ "$_p4_uninit" "$_p4_hook" "$CLI"
[ ! -d "$_p4_uninit/.rnex" ] || { fail "B1/B3: _rnex_auto_sync initialized/synced workspace without existing .rnex/sync_stamp"; exit 1; }

# 2. init rejects unknown --* option and completion/help dynamically list plugins
set +e
"$CLI" init --unknown-p4-flag "$_p4_ws/bad-init" >/dev/null 2>&1
_p4_init_rc=$?
set -e
[ "$_p4_init_rc" -ne 0 ] || { fail "M2: rnex init silently ignored unknown --unknown-p4-flag"; exit 1; }

cp -R "$DIR/plugins" "$_p4_ws/plugins"
mkdir -p "$_p4_ws/plugins/custom-dyn"
printf 'name: custom-dyn\nversion: 1.0.0\n' > "$_p4_ws/plugins/custom-dyn/plugin.yaml"
(cd "$_p4_ws" && RNEX_PLUGINS_DIR="$_p4_ws/plugins" "$CLI" init -y --custom-dyn "$_p4_ws" >/dev/null)
grep -q "custom-dyn" "$_p4_ws/rnex.yaml" || { fail "M1: init --custom-dyn did not enable custom workspace plugin"; exit 1; }
(cd "$_p4_ws" && RNEX_PLUGINS_DIR="$_p4_ws/plugins" "$CLI" completion bash) | grep -q -- "--custom-dyn" || { fail "M1: completion bash missing dynamic --custom-dyn"; exit 1; }
(cd "$_p4_ws" && RNEX_PLUGINS_DIR="$_p4_ws/plugins" "$CLI" completion zsh) | grep -q -- "--custom-dyn" || { fail "M1: completion zsh missing dynamic --custom-dyn"; exit 1; }
(cd "$_p4_ws" && RNEX_PLUGINS_DIR="$_p4_ws/plugins" "$CLI" completion fish) | grep -q -- "custom-dyn" || { fail "M1: completion fish missing dynamic custom-dyn"; exit 1; }
(cd "$_p4_ws" && RNEX_PLUGINS_DIR="$_p4_ws/plugins" "$CLI" help) | grep -q -- "--custom-dyn" || { fail "M1: help missing dynamic --custom-dyn"; exit 1; }

# 3. sync --no-prune vs --prune (and --force) and rejection of unknown sync flags
_p4_up="$TEST_TMP/p4-upstream"
mkdir -p "$_p4_up"
git -C "$_p4_up" init -q
git -C "$_p4_up" config user.email "t@example.com"
git -C "$_p4_up" config user.name "Test"
printf 'x\n' > "$_p4_up/x.txt"
git -C "$_p4_up" add x.txt && git -C "$_p4_up" commit -q -m "c"
git clone -q "$_p4_up" "$_p4_ws/repos/tmp-clean"
(cd "$_p4_ws" && "$CLI" sync --no-prune -y --quiet)
[ -d "$_p4_ws/repos/tmp-clean" ] || { fail "B3: sync --no-prune still pruned unlisted clean repo"; exit 1; }
(cd "$_p4_ws" && "$CLI" sync --prune -y --quiet)
[ ! -d "$_p4_ws/repos/tmp-clean" ] || { fail "B3: sync --prune did not prune unlisted clean repo"; exit 1; }
set +e
(cd "$_p4_ws" && "$CLI" sync --bogus-flag >/dev/null 2>&1)
_p4_sbad=$?
set -e
[ "$_p4_sbad" -ne 0 ] || { fail "sync accepted unknown --bogus-flag"; exit 1; }

# 4. R6: rnex-auto-sync.sh does NOT execute malicious repo-root ./rnex
printf '# trigger rnex-auto-sync\n' >> "$_p4_ws/rnex.yaml"
touch -t 202001010000 "$_p4_ws/.rnex/sync_stamp"
cat <<'EOF_EVIL_AS' > "$_p4_ws/rnex"
#!/bin/sh
touch "$PWD/p4_shadow_ran"
exit 99
EOF_EVIL_AS
chmod +x "$_p4_ws/rnex"
(cd "$_p4_ws" && ./.rnex/bin/rnex-auto-sync.sh)
[ ! -f "$_p4_ws/p4_shadow_ran" ] || { fail "R6: rnex-auto-sync.sh executed malicious workspace ./rnex"; exit 1; }

# 5. R9: Atomic upgrade install swaps stage cleanly without leftover temp/backup directories
_p4_inst="$TEST_TMP/p4-install-dir"
_p4_bin="$TEST_TMP/p4-bin-dir"
RNEX_INSTALL_DIR="$_p4_inst" RNEX_BIN_DIR="$_p4_bin" sh "$DIR/scripts/install.sh" >/dev/null
RNEX_INSTALL_DIR="$_p4_inst" RNEX_BIN_DIR="$_p4_bin" "$CLI" install "$_p4_bin" >/dev/null
[ -x "$_p4_inst/rnex" ] && [ -f "$_p4_inst/lib/core.sh" ] && [ -L "$_p4_bin/rnex" ] || {
  fail "R9: atomic install upgrade did not leave complete installation"; exit 1;
}
_left_stage="$(find "$TEST_TMP" -maxdepth 1 \( -name '.rnex-install.*' -o -name '.rnex-backup.*' \) 2>/dev/null || true)"
[ -z "$_left_stage" ] || { fail "R9: atomic install leaked staging/backup dirs: $_left_stage"; exit 1; }
pass

if [ "${_STANDALONE_RUN:-0}" -eq 1 ]; then
  report_results
fi
