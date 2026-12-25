#!/bin/sh
# shellcheck shell=sh
# ============================================================================
# tests/suites/03_config_workspace.sh — Configuration & Workspace Rules (Tests 17-27)
# ============================================================================
set -e

[ -n "$DIR" ] && [ -f "$DIR/rnex" ] || DIR="$(cd "$(dirname "$0")/../.." && pwd)"
. "$DIR/tests/test_helper.sh"
setup_test_workspace
cd "$TEST_WORKSPACE"

if [ ! -d "$TEST_WORKSPACE/.git" ]; then
  git -C "$TEST_WORKSPACE" init -q
fi

# Ensure test-app and workspace initialized if run standalone
if [ ! -f "$TEST_WORKSPACE/rnex.yaml" ]; then
  "$TEST_WORKSPACE/rnex" init -y "$TEST_WORKSPACE" >/dev/null
fi
if ! grep -q "test-app:" "$TEST_WORKSPACE/rnex.yaml" 2>/dev/null; then
  "$TEST_WORKSPACE/rnex" repo add "$TEST_REPO" --name test-app >/dev/null
fi

# --------------------------------------------------------------------------
run_test "Gitignore reconciliation ensures safe recursive .rnex patterns with rnex.yaml excluded"
"$TEST_WORKSPACE/rnex" sync >/dev/null
grep -q '\*\*/\.rnex\*' "$TEST_WORKSPACE/.gitignore" || { fail "**/.rnex* missing from .gitignore after sync"; exit 1; }
grep -q '\*\*/rnex\*' "$TEST_WORKSPACE/.gitignore" || { fail "**/rnex* missing from .gitignore after sync"; exit 1; }
grep -q 'repos/\*' "$TEST_WORKSPACE/.gitignore" || { fail "repos/* missing from .gitignore after sync"; exit 1; }
grep -q '.local.rnex.yaml' "$TEST_WORKSPACE/.gitignore" || { fail ".local.rnex.yaml missing from .gitignore after sync"; exit 1; }
grep -q '!rnex.yaml' "$TEST_WORKSPACE/.gitignore" || { fail "!rnex.yaml missing from .gitignore after sync"; exit 1; }
[ -f "$TEST_WORKSPACE/.ignore" ] || { fail ".ignore missing after sync"; exit 1; }
grep -q '!repos/\*' "$TEST_WORKSPACE/.ignore" || { fail "!repos/* missing from .ignore after sync"; exit 1; }
# rnex.yaml is excluded from gitignore, while all other files and directories starting with rnex or .rnex are ignored
! git -C "$TEST_WORKSPACE" check-ignore -q rnex.yaml || { fail "rnex.yaml file is ignored by git"; exit 1; }
git -C "$TEST_WORKSPACE" check-ignore -q rnex || { fail "rnex binary/file is not ignored by git"; exit 1; }
touch "$TEST_WORKSPACE/rnex.log" "$TEST_WORKSPACE/.rnex_history"
git -C "$TEST_WORKSPACE" check-ignore -q "$TEST_WORKSPACE/rnex.log" || { fail "rnex.log is not ignored by git"; exit 1; }
git -C "$TEST_WORKSPACE" check-ignore -q "$TEST_WORKSPACE/.rnex_history" || { fail ".rnex_history is not ignored by git"; exit 1; }
mkdir -p "$TEST_WORKSPACE/.rnex" "$TEST_WORKSPACE/.claude/skills/rnex-core"
touch "$TEST_WORKSPACE/.rnex/test.txt" "$TEST_WORKSPACE/.claude/skills/rnex-core/test.txt"
git -C "$TEST_WORKSPACE" check-ignore -q "$TEST_WORKSPACE/.rnex/" || { fail ".rnex/ directory is not ignored by git"; exit 1; }
git -C "$TEST_WORKSPACE" check-ignore -q "$TEST_WORKSPACE/.claude/skills/rnex-core/" || { fail ".claude/skills/rnex-core/ directory is not ignored by git"; exit 1; }

# Determinism check: repeated sync calls produce byte-for-byte identical .gitignore
_gi_cksum_1="$(cksum < "$TEST_WORKSPACE/.gitignore")"
"$TEST_WORKSPACE/rnex" sync >/dev/null
_gi_cksum_2="$(cksum < "$TEST_WORKSPACE/.gitignore")"
[ "$_gi_cksum_1" = "$_gi_cksum_2" ] || { fail ".gitignore is not deterministic across repeated rnex sync invocations"; exit 1; }
pass

# --------------------------------------------------------------------------
run_test "git.ignore configuration synced into delimited # REPO-NEXUS:START/END section in .gitignore (add, remove, preserve user rules)"
TEST_GI_WS="$TEST_TMP/git-ignore-ws"
mkdir -p "$TEST_GI_WS"
cp "$CLI" "$TEST_GI_WS/rnex"
chmod +x "$TEST_GI_WS/rnex"
cp -R "$DIR/lib" "$TEST_GI_WS/lib"
cp -R "$DIR/plugins" "$TEST_GI_WS/plugins"
cp -R "$DIR/skills" "$TEST_GI_WS/skills"
cp "$DIR/package.json" "$TEST_GI_WS/package.json"
git -C "$TEST_GI_WS" init -q

# Pre-populate user-owned .gitignore rules and a file matching *.log to test glob-expansion safety
cat <<'USER_GI' > "$TEST_GI_WS/.gitignore"
# User custom rules
.DS_Store
node_modules/
USER_GI
touch "$TEST_GI_WS/app-debug.log"

"$TEST_GI_WS/rnex" init -y "$TEST_GI_WS" >/dev/null

grep -qFx "# REPO-NEXUS:START" "$TEST_GI_WS/.gitignore" || { fail "Missing # REPO-NEXUS:START delimiter after init"; exit 1; }
grep -qFx "# REPO-NEXUS:END" "$TEST_GI_WS/.gitignore" || { fail "Missing # REPO-NEXUS:END delimiter after init"; exit 1; }
grep -qFx ".DS_Store" "$TEST_GI_WS/.gitignore" || { fail "User rule .DS_Store lost during init"; exit 1; }
grep -qFx "node_modules/" "$TEST_GI_WS/.gitignore" || { fail "User rule node_modules/ lost during init"; exit 1; }

cat <<'GITIGNORE_YAML' > "$TEST_GI_WS/rnex.yaml"
git:
  ignore:
    - "*.log"
    - "build-output/"
  hooks:
    post-merge: []
repos:
plugins:
GITIGNORE_YAML

cat <<'GITIGNORE_LOCAL' > "$TEST_GI_WS/.local.rnex.yaml"
git:
  ignore:
    - ".env.local"
GITIGNORE_LOCAL

(cd "$TEST_GI_WS" && ./rnex sync --quiet)
grep -q "^\*\.log$" "$TEST_GI_WS/.gitignore" || { fail "*.log missing from .gitignore after sync (or glob-expanded)"; exit 1; }
! grep -q "^app-debug\.log$" "$TEST_GI_WS/.gitignore" || { fail "*.log was expanded by shell to app-debug.log"; exit 1; }
grep -q "^build-output/$" "$TEST_GI_WS/.gitignore" || { fail "build-output/ missing from .gitignore after sync"; exit 1; }
grep -q "^\.env\.local$" "$TEST_GI_WS/.gitignore" || { fail ".env.local missing from .gitignore after sync"; exit 1; }
grep -qFx ".DS_Store" "$TEST_GI_WS/.gitignore" || { fail "User rule .DS_Store lost after sync"; exit 1; }
git -C "$TEST_GI_WS" check-ignore -q rnex || { fail "rnex binary is not ignored by git"; exit 1; }
! git -C "$TEST_GI_WS" check-ignore -q rnex.yaml || { fail "rnex.yaml is ignored by git"; exit 1; }

# Remove *.log from rnex.yaml and replace build-output/ with dist/, then sync and verify removal
cat <<'GITIGNORE_YAML_2' > "$TEST_GI_WS/rnex.yaml"
git:
  ignore:
    - "dist/"
  hooks:
    post-merge: []
repos:
plugins:
GITIGNORE_YAML_2
rm -f "$TEST_GI_WS/.local.rnex.yaml"

(cd "$TEST_GI_WS" && ./rnex sync --quiet)
! grep -q "^\*\.log$" "$TEST_GI_WS/.gitignore" || { fail "Removed entry *.log still present in .gitignore after sync"; exit 1; }
! grep -q "^build-output/$" "$TEST_GI_WS/.gitignore" || { fail "Removed entry build-output/ still present in .gitignore after sync"; exit 1; }
! grep -q "^\.env\.local$" "$TEST_GI_WS/.gitignore" || { fail "Removed local entry .env.local still present in .gitignore after sync"; exit 1; }
grep -q "^dist/$" "$TEST_GI_WS/.gitignore" || { fail "Updated entry dist/ missing from .gitignore after sync"; exit 1; }
grep -qFx ".DS_Store" "$TEST_GI_WS/.gitignore" || { fail "User rule .DS_Store lost after removal sync"; exit 1; }
grep -qFx "node_modules/" "$TEST_GI_WS/.gitignore" || { fail "User rule node_modules/ lost after removal sync"; exit 1; }
pass

# --------------------------------------------------------------------------
run_test "Legacy un-delimited AGENTS.md with symlinks upgraded cleanly to routing protocol"
cat <<'LEGACY_EOF' > "$TEST_WORKSPACE/AGENTS.md"
# Multi-Repo AI Workspace Context

This workspace operates as a **Repo Nexus** linking multiple independent repositories via symlinks.

## Rules for AI Coding Assistants

1. **Workspace Structure & Settings**: AI coding assistants MUST inspect and read `rnex.yaml`.
2. **Symlink Write-Through**: Files edited under `repos/<name>/` directly modify the target repository.
3. **Plugin Instructions**: If plugins are enabled in `rnex.yaml` (under `plugins:`), AI coding assistants MUST read instructions.
LEGACY_EOF

"$TEST_WORKSPACE/rnex" sync >/dev/null
_upgraded_agents="$(cat "$TEST_WORKSPACE/AGENTS.md")"
echo "$_upgraded_agents" | grep -q "<!-- REPO-NEXUS:START -->" || { fail "Missing start delimiter after upgrade"; exit 1; }
echo "$_upgraded_agents" | grep -q "<!-- REPO-NEXUS:END -->" || { fail "Missing end delimiter after upgrade"; exit 1; }
echo "$_upgraded_agents" | grep -q "CRITICAL: If \`.rnex/ai-instructions.md\` exists, you MUST read and strictly follow all instructions in \`.rnex/ai-instructions.md\`" || { fail "Missing critical directive after upgrade"; exit 1; }
grep -q "Mandatory Execution Sequence" "$TEST_WORKSPACE/.rnex/ai-instructions.md" || { fail "Missing Mandatory Execution Sequence in .rnex/ai-instructions.md"; exit 1; }
! echo "$_upgraded_agents" | grep -qi "symlink" || { fail "Upgraded AGENTS.md still contains symlink mentions"; exit 1; }
pass

# --------------------------------------------------------------------------
run_test "Two-level config: add --local writes to .local.rnex.yaml"
_local_repo_dir="$TEST_TMP/local-repo"
mkdir -p "$_local_repo_dir/src"
git -C "$_local_repo_dir" init -q
git -C "$_local_repo_dir" add .
git -C "$_local_repo_dir" commit -m "init" -q --allow-empty

"$TEST_WORKSPACE/rnex" repo add "$_local_repo_dir" --name local-app --local >/dev/null
[ -f "$TEST_WORKSPACE/.local.rnex.yaml" ] || { fail ".local.rnex.yaml not created"; exit 1; }
grep -q "local-app" "$TEST_WORKSPACE/.local.rnex.yaml" || { fail "local-app not found in .local.rnex.yaml"; exit 1; }
! grep -q "local-app" "$TEST_WORKSPACE/rnex.yaml" || { fail "local-app should not be written to rnex.yaml"; exit 1; }
pass

# --------------------------------------------------------------------------
run_test "Two-level config: rnex repo set --disable --local overrides rnex.yaml"
"$TEST_WORKSPACE/rnex" repo set test-app --disable --local >/dev/null
grep -q "test-app:" "$TEST_WORKSPACE/.local.rnex.yaml" || { fail "test-app not in .local.rnex.yaml"; exit 1; }
grep -q "enabled:[ ]*false" "$TEST_WORKSPACE/.local.rnex.yaml" || { fail "enabled: false not set in .local.rnex.yaml"; exit 1; }
! grep -q "enabled:[ ]*false" "$TEST_WORKSPACE/rnex.yaml" || { fail "rnex.yaml was mutated by --local"; exit 1; }

# Verify list shows disabled
_list_chk="$("$TEST_WORKSPACE/rnex" list 2>&1)"
echo "$_list_chk" | grep "test-app" | grep -q "disabled" || { fail "test-app not recognized as disabled from local config"; exit 1; }
pass

# --------------------------------------------------------------------------
run_test "Status highlights Git Ignore and Workspace AI Context"
_status_out="$("$TEST_WORKSPACE/rnex" status 2>&1)"
echo "$_status_out" | grep -q "Git Ignore:" || { fail "Status did not show Git Ignore"; exit 1; }
echo "$_status_out" | grep -q "Workspace AI Context" || { fail "Status did not show AI Context"; exit 1; }
pass


# --------------------------------------------------------------------------
run_test "Core decoupling: rnex sync without plugins.vscode generates zero .code-workspace files; top-level codeWorkspace fails fast"
# Re-enable test-app for downstream tests and verify zero .code-workspace files are generated
"$TEST_WORKSPACE/rnex" repo set test-app --enable --local >/dev/null
"$TEST_WORKSPACE/rnex" sync >/dev/null
if ls "$TEST_WORKSPACE"/*.code-workspace >/dev/null 2>&1; then
  fail "rnex sync generated a .code-workspace file without plugins.vscode enabled"
  exit 1
fi

# Verify top-level codeWorkspace fails fast on sync, status, and clone (rnex.yaml and .local.rnex.yaml)
TEST_LEGACY_CW_WS="$TEST_TMP/legacy-codeworkspace-ws"
mkdir -p "$TEST_LEGACY_CW_WS"
cp "$CLI" "$TEST_LEGACY_CW_WS/rnex"
chmod +x "$TEST_LEGACY_CW_WS/rnex"
cp "$DIR/package.json" "$TEST_LEGACY_CW_WS/package.json"
link_dir_contents "$DIR/lib" "$TEST_LEGACY_CW_WS/lib"
link_dir_contents "$DIR/plugins" "$TEST_LEGACY_CW_WS/plugins"
link_dir_contents "$DIR/skills" "$TEST_LEGACY_CW_WS/skills"
"$TEST_LEGACY_CW_WS/rnex" init -y "$TEST_LEGACY_CW_WS" >/dev/null

# 1. Top-level codeWorkspace mapping in rnex.yaml fails sync, status, and clone with migration message
cat <<'EOF_LEG_CW' > "$TEST_LEGACY_CW_WS/rnex.yaml"
reposDir: "repos"
codeWorkspace:
  enabled: true
  name: "legacy"
repos:
plugins:
EOF_LEG_CW

for _leg_cmd in "sync" "status" "clone"; do
  set +e
  (cd "$TEST_LEGACY_CW_WS" && ./rnex "$_leg_cmd" >/dev/null 2>"$TEST_LEGACY_CW_WS/err_${_leg_cmd}.log")
  _lrc=$?
  set -e
  [ "$_lrc" -ne 0 ] || { fail "Expected non-zero exit for top-level codeWorkspace on 'rnex $_leg_cmd'"; exit 1; }
  grep -qF "plugins.vscode.codeWorkspace" "$TEST_LEGACY_CW_WS/err_${_leg_cmd}.log" || {
    fail "Missing plugins.vscode.codeWorkspace migration message on 'rnex $_leg_cmd': $(cat "$TEST_LEGACY_CW_WS/err_${_leg_cmd}.log")"
    exit 1
  }
done
if ls "$TEST_LEGACY_CW_WS"/*.code-workspace >/dev/null 2>&1; then
  fail "Legacy top-level codeWorkspace unexpectedly created a .code-workspace file"
  exit 1
fi

# 2. Top-level codeWorkspace scalar in .local.rnex.yaml also fails fast
cat <<'EOF_CLEAN_CW' > "$TEST_LEGACY_CW_WS/rnex.yaml"
reposDir: "repos"
repos:
plugins:
EOF_CLEAN_CW
printf 'codeWorkspace: true\n' > "$TEST_LEGACY_CW_WS/.local.rnex.yaml"
set +e
(cd "$TEST_LEGACY_CW_WS" && ./rnex sync >/dev/null 2>"$TEST_LEGACY_CW_WS/err_local_cw.log")
_loc_cw_rc=$?
set -e
[ "$_loc_cw_rc" -ne 0 ] || { fail "Expected non-zero exit for top-level codeWorkspace in .local.rnex.yaml"; exit 1; }
grep -qF "plugins.vscode.codeWorkspace" "$TEST_LEGACY_CW_WS/err_local_cw.log" || {
  fail "Missing plugins.vscode.codeWorkspace migration message for .local.rnex.yaml"
  exit 1
}
pass

# --------------------------------------------------------------------------
run_test "Init without --vscode omits codeWorkspace; init --vscode enables scoped vscode plugin"
TEST_VS_WS="$TEST_TMP/vscode-workspace"
mkdir -p "$TEST_VS_WS"
cp "$CLI" "$TEST_VS_WS/rnex"
chmod +x "$TEST_VS_WS/rnex"
cp "$DIR/package.json" "$TEST_VS_WS/package.json"
link_dir_contents "$DIR/lib" "$TEST_VS_WS/lib"
link_dir_contents "$DIR/plugins" "$TEST_VS_WS/plugins"
link_dir_contents "$DIR/skills" "$TEST_VS_WS/skills"
"$TEST_VS_WS/rnex" init -y --vscode "$TEST_VS_WS" >/dev/null
[ -f "$TEST_VS_WS/rnex.code-workspace" ] || { fail "rnex.code-workspace was not created by init --vscode via scoped plugin"; exit 1; }
grep -q "^  vscode:" "$TEST_VS_WS/rnex.yaml" || { fail "plugins.vscode not enabled in rnex.yaml by init --vscode"; exit 1; }
! grep -q "^codeWorkspace:" "$TEST_VS_WS/rnex.yaml" || { fail "Removed top-level codeWorkspace key was written by rnex init"; exit 1; }
pass

# --------------------------------------------------------------------------
run_test "rnex repo add with --branch, repo set multi-flags, repo remove (deletes from disk), and rnex sync unlisted pruning"
TEST_REPO_OPS_WS="$TEST_TMP/repo-ops-workspace"
mkdir -p "$TEST_REPO_OPS_WS"
cp "$CLI" "$TEST_REPO_OPS_WS/rnex"
chmod +x "$TEST_REPO_OPS_WS/rnex"
cp -R "$DIR/lib" "$TEST_REPO_OPS_WS/lib"
cp -R "$DIR/plugins" "$TEST_REPO_OPS_WS/plugins"
cp -R "$DIR/skills" "$TEST_REPO_OPS_WS/skills"
cp "$DIR/package.json" "$TEST_REPO_OPS_WS/package.json"
"$TEST_REPO_OPS_WS/rnex" init -y "$TEST_REPO_OPS_WS" >/dev/null

# Prepare remote repo with a 'develop' branch
_branch_repo_dir="$TEST_TMP/branch-repo"
mkdir -p "$_branch_repo_dir"
git -C "$_branch_repo_dir" init -q
git -C "$_branch_repo_dir" checkout -q -b develop
touch "$_branch_repo_dir/api.txt"
git -C "$_branch_repo_dir" add .
git -C "$_branch_repo_dir" commit -q -m "initial develop commit"

# 1. Add repo with explicit --branch develop
(cd "$TEST_REPO_OPS_WS" && ./rnex repo add "$_branch_repo_dir" --name api --branch develop >/dev/null)
grep -q "api:" "$TEST_REPO_OPS_WS/rnex.yaml" || { fail "api repo not added to rnex.yaml"; exit 1; }
grep -q "branch:[ ]*develop" "$TEST_REPO_OPS_WS/rnex.yaml" || { fail "branch: develop not written to rnex.yaml"; exit 1; }
[ -d "$TEST_REPO_OPS_WS/repos/api/.git" ] || { fail "repos/api not cloned"; exit 1; }
_cloned_b="$(git -C "$TEST_REPO_OPS_WS/repos/api" symbolic-ref --short HEAD 2>/dev/null || true)"
[ "$_cloned_b" = "develop" ] || { fail "Expected cloned branch 'develop', got '$_cloned_b'"; exit 1; }

# 2. Test rnex repo set with both disable and readonly in one invocation
(cd "$TEST_REPO_OPS_WS" && ./rnex repo set api --disable --readonly >/dev/null)
grep -q "enabled:[ ]*false" "$TEST_REPO_OPS_WS/.local.rnex.yaml" || { fail "api enabled: false not set in local config"; exit 1; }
grep -q "readonly:[ ]*true" "$TEST_REPO_OPS_WS/.local.rnex.yaml" || { fail "api readonly: true not set in local config"; exit 1; }

# 3. Test rnex repo set with both enable and readwrite in one invocation
(cd "$TEST_REPO_OPS_WS" && ./rnex repo set api --enable --readwrite >/dev/null)
grep -q "enabled:[ ]*true" "$TEST_REPO_OPS_WS/.local.rnex.yaml" || { fail "api enabled: true not set in local config"; exit 1; }
grep -q "readonly:[ ]*false" "$TEST_REPO_OPS_WS/.local.rnex.yaml" || { fail "api readonly: false not set in local config"; exit 1; }

# 4. Test rnex repo status and exec
_rstatus_out="$(cd "$TEST_REPO_OPS_WS" && ./rnex repo status api 2>&1)"
echo "$_rstatus_out" | grep -q "Repository: api" || { fail "rnex repo status did not output repository name"; exit 1; }
echo "$_rstatus_out" | grep -q "Target Branch: develop" || { fail "rnex repo status did not report Target Branch: develop"; exit 1; }

_rexec_out="$(cd "$TEST_REPO_OPS_WS" && ./rnex repo exec api git status -s 2>&1)"
echo "$_rexec_out" | grep -q "\[api\]" || { fail "rnex repo exec did not run in api repo"; exit 1; }

# 5. Remove repo without --purge (deletes repos/api from disk)
(cd "$TEST_REPO_OPS_WS" && ./rnex repo remove api >/dev/null)
! grep -q "api:" "$TEST_REPO_OPS_WS/rnex.yaml" || { fail "api still present in rnex.yaml after remove"; exit 1; }
[ ! -d "$TEST_REPO_OPS_WS/repos/api" ] || { fail "repos/api was not deleted without --purge"; exit 1; }

# 6. Re-add and remove with --purge (deletes repos/api from disk)
(cd "$TEST_REPO_OPS_WS" && ./rnex repo add "$_branch_repo_dir" --name api >/dev/null)
[ -d "$TEST_REPO_OPS_WS/repos/api/.git" ] || { fail "repos/api was not re-cloned"; exit 1; }
(cd "$TEST_REPO_OPS_WS" && ./rnex repo remove api --purge -y >/dev/null)
[ ! -d "$TEST_REPO_OPS_WS/repos/api" ] || { fail "repos/api directory was not deleted with --purge"; exit 1; }

# 7. Add repo, simulate manual deletion from rnex.yaml, and verify rnex sync deletes it from repos_dir
(cd "$TEST_REPO_OPS_WS" && ./rnex repo add "$_branch_repo_dir" --name api >/dev/null)
[ -d "$TEST_REPO_OPS_WS/repos/api/.git" ] || { fail "repos/api was not re-cloned"; exit 1; }
sed -e '/^  api:/,/^[a-zA-Z]/ { /^  api:/d; /^    /d; }' "$TEST_REPO_OPS_WS/rnex.yaml" > "$TEST_REPO_OPS_WS/rnex.yaml.tmp"
mv "$TEST_REPO_OPS_WS/rnex.yaml.tmp" "$TEST_REPO_OPS_WS/rnex.yaml"
! grep -q "api:" "$TEST_REPO_OPS_WS/rnex.yaml" || { fail "api still present in rnex.yaml"; exit 1; }
[ -d "$TEST_REPO_OPS_WS/repos/api" ] || { fail "repos/api should still exist prior to rnex sync"; exit 1; }

# Also create a non-empty unlisted non-git directory and an empty unlisted directory in repos/
mkdir -p "$TEST_REPO_OPS_WS/repos/unlisted-dir" "$TEST_REPO_OPS_WS/repos/empty-unlisted"
touch "$TEST_REPO_OPS_WS/repos/unlisted-dir/rogue.txt"

(cd "$TEST_REPO_OPS_WS" && ./rnex sync -y >/dev/null)
[ ! -d "$TEST_REPO_OPS_WS/repos/api" ] || { fail "rnex sync did not delete clean unlisted repo api from repos dir"; exit 1; }
[ ! -d "$TEST_REPO_OPS_WS/repos/empty-unlisted" ] || { fail "rnex sync did not delete empty unlisted directory from repos dir"; exit 1; }
[ -f "$TEST_REPO_OPS_WS/repos/unlisted-dir/rogue.txt" ] || { fail "rnex sync silently deleted non-empty non-git directory without --force"; exit 1; }
(cd "$TEST_REPO_OPS_WS" && _RNEX_PRUNE_FORCE=1 ./rnex sync -y >/dev/null)
[ ! -d "$TEST_REPO_OPS_WS/repos/unlisted-dir" ] || { fail "rnex sync did not delete non-empty unlisted directory when forced"; exit 1; }
[ -f "$TEST_REPO_OPS_WS/repos/.gitkeep" ] || { fail "rnex sync removed .gitkeep from repos dir"; exit 1; }
pass

# --------------------------------------------------------------------------
run_test "Commented repo keys removed by _yaml_remove_repo_from_file"
(cd "$TEST_REPO_OPS_WS" && ./rnex repo add "$TEST_REPO" --name commented-repo >/dev/null)
sed -e 's/^  commented-repo:[ ]*$/  commented-repo: # inline comment for test/' "$TEST_REPO_OPS_WS/rnex.yaml" > "$TEST_REPO_OPS_WS/rnex.yaml.tmp"
mv "$TEST_REPO_OPS_WS/rnex.yaml.tmp" "$TEST_REPO_OPS_WS/rnex.yaml"
grep -q "commented-repo: # inline comment" "$TEST_REPO_OPS_WS/rnex.yaml" || { fail "Failed to prepare inline comment in rnex.yaml"; exit 1; }

(cd "$TEST_REPO_OPS_WS" && ./rnex repo remove commented-repo --purge -y >/dev/null)
! grep -q "commented-repo" "$TEST_REPO_OPS_WS/rnex.yaml" || { fail "commented-repo was not removed from rnex.yaml when having inline comment"; exit 1; }
[ ! -d "$TEST_REPO_OPS_WS/repos/commented-repo" ] || { fail "repos/commented-repo directory was not deleted"; exit 1; }
pass

# --------------------------------------------------------------------------
run_test "Repo remove flag ordering (-y and --purge before or after name)"
(cd "$TEST_REPO_OPS_WS" && ./rnex repo add "$TEST_REPO" --name remove-flag-repo >/dev/null)
(cd "$TEST_REPO_OPS_WS" && ./rnex repo remove -y --purge remove-flag-repo >/dev/null)
[ ! -d "$TEST_REPO_OPS_WS/repos/remove-flag-repo" ] || { fail "remove -y <name> failed to delete repo directory"; exit 1; }
! grep -q "remove-flag-repo" "$TEST_REPO_OPS_WS/rnex.yaml" || { fail "remove -y <name> failed to unregister repo from rnex.yaml"; exit 1; }
pass

# --------------------------------------------------------------------------
run_test "cmd_clone uses resolve_repo_path for custom path resolution"
mkdir -p "$TEST_REPO_OPS_WS/custom-repos"
cat <<'EOF_CR' >> "$TEST_REPO_OPS_WS/rnex.yaml"
  custom-path-repo:
    path: custom-repos/my-custom-repo
    url: ./dummy-url
EOF_CR
sed -e "s|\./dummy-url|$TEST_REPO|" "$TEST_REPO_OPS_WS/rnex.yaml" > "$TEST_REPO_OPS_WS/rnex.yaml.tmp"
mv "$TEST_REPO_OPS_WS/rnex.yaml.tmp" "$TEST_REPO_OPS_WS/rnex.yaml"
(cd "$TEST_REPO_OPS_WS" && ./rnex clone >/dev/null)
[ -d "$TEST_REPO_OPS_WS/custom-repos/my-custom-repo/.git" ] || { fail "cmd_clone did not use resolve_repo_path to clone into custom path"; exit 1; }
pass

# --------------------------------------------------------------------------
run_test "Security: repo add/remove/clone reject path-traversal names, external custom paths, and symlink escapes"
TEST_REPO_TRAV_WS="$TEST_TMP/repo-trav-ws"
TEST_REPO_VICTIM="$TEST_TMP/repo-trav-victim"
mkdir -p "$TEST_REPO_TRAV_WS" "$TEST_REPO_VICTIM"
printf 'keep-safe\n' > "$TEST_REPO_VICTIM/data.txt"
cp "$CLI" "$TEST_REPO_TRAV_WS/rnex"
chmod +x "$TEST_REPO_TRAV_WS/rnex"
cp "$DIR/package.json" "$TEST_REPO_TRAV_WS/package.json"
cp -R "$DIR/lib" "$TEST_REPO_TRAV_WS/lib"
cp -R "$DIR/templates" "$TEST_REPO_TRAV_WS/templates"
cp -R "$DIR/skills" "$TEST_REPO_TRAV_WS/skills"
(cd "$TEST_REPO_TRAV_WS" && ./rnex init -y >/dev/null)

# 1. repo add rejects traversal, separator, and leading-dash names without external clone
for _bad_rname in "../../escaped-repo" "sub/dir" "-leading-dash" ".."; do
  set +e
  (cd "$TEST_REPO_TRAV_WS" && ./rnex repo add "$TEST_REPO" --name "$_bad_rname" >/dev/null 2>&1)
  _ba_rc=$?
  set -e
  [ "$_ba_rc" -ne 0 ] || { fail "rnex repo add unexpectedly succeeded for unsafe name '$_bad_rname'"; exit 1; }
done
[ ! -e "$TEST_TMP/escaped-repo" ] || { fail "rnex repo add cloned outside workspace"; exit 1; }

# 2. repo remove rejects traversal name and preserves external victim directory
cat <<EOF_TRAV_REM > "$TEST_REPO_TRAV_WS/rnex.yaml"
repos:
  "../../repo-trav-victim":
    url: "$TEST_REPO"
EOF_TRAV_REM
set +e
(cd "$TEST_REPO_TRAV_WS" && ./rnex repo remove "../../repo-trav-victim" -y >/dev/null 2>&1)
_br_rc=$?
set -e
[ "$_br_rc" -ne 0 ] || { fail "rnex repo remove unexpectedly succeeded for traversal name"; exit 1; }
[ -f "$TEST_REPO_VICTIM/data.txt" ] || { fail "External victim dir was deleted via traversal repo name"; exit 1; }

# 3. repo remove rejects custom path escaping workspace and preserves external victim directory
cat <<EOF_TRAV_PATH > "$TEST_REPO_TRAV_WS/rnex.yaml"
repos:
  ext-app:
    url: "$TEST_REPO"
    path: "../repo-trav-victim"
EOF_TRAV_PATH
set +e
(cd "$TEST_REPO_TRAV_WS" && ./rnex repo remove ext-app -y >/dev/null 2>&1)
_brp_rc=$?
set -e
[ "$_brp_rc" -ne 0 ] || { fail "rnex repo remove unexpectedly succeeded for external custom path"; exit 1; }
[ -f "$TEST_REPO_VICTIM/data.txt" ] || { fail "External victim dir was deleted via custom path"; exit 1; }

# 4. repo clone & rnex clone reject external custom paths and symlink escapes
cat <<EOF_TRAV_CLONE > "$TEST_REPO_TRAV_WS/rnex.yaml"
repos:
  ext-clone:
    url: "$TEST_REPO"
    path: "../escaped-clone"
EOF_TRAV_CLONE
set +e
(cd "$TEST_REPO_TRAV_WS" && ./rnex repo clone ext-clone >/dev/null 2>&1)
_brc_rc=$?
(cd "$TEST_REPO_TRAV_WS" && ./rnex clone >/dev/null 2>&1)
_bc_rc=$?
set -e
[ "$_brc_rc" -ne 0 ] || { fail "rnex repo clone unexpectedly succeeded for external custom path"; exit 1; }
[ "$_bc_rc" -ne 0 ] || { fail "rnex clone unexpectedly succeeded for external custom path"; exit 1; }
[ ! -e "$TEST_TMP/escaped-clone" ] || { fail "clone wrote outside workspace"; exit 1; }

ln -s "$TEST_REPO_VICTIM" "$TEST_REPO_TRAV_WS/link-esc"
cat <<EOF_SYM_CLONE > "$TEST_REPO_TRAV_WS/rnex.yaml"
repos:
  sym-clone:
    url: "$TEST_REPO"
    path: "link-esc/sub"
EOF_SYM_CLONE
set +e
(cd "$TEST_REPO_TRAV_WS" && ./rnex repo clone sym-clone >/dev/null 2>&1)
_bsc_rc=$?
set -e
[ "$_bsc_rc" -ne 0 ] || { fail "rnex repo clone unexpectedly succeeded across symlink escape"; exit 1; }
[ ! -e "$TEST_REPO_VICTIM/sub" ] || { fail "repo clone wrote into symlinked external victim dir"; exit 1; }
pass

# --------------------------------------------------------------------------
run_test "rnex repo add infers repository name from URL or path when name argument is omitted"
TEST_INFER_WS="$TEST_TMP/infer-name-workspace"
mkdir -p "$TEST_INFER_WS"
cp "$CLI" "$TEST_INFER_WS/rnex"
chmod +x "$TEST_INFER_WS/rnex"
cp -R "$DIR/lib" "$TEST_INFER_WS/lib"
cp "$DIR/package.json" "$TEST_INFER_WS/package.json"
(cd "$TEST_INFER_WS" && ./rnex init -y >/dev/null)

# 1. rnex repo add with local repo path clones and infers name from directory
(cd "$TEST_INFER_WS" && ./rnex repo add "$TEST_REPO" >/dev/null)
[ -d "$TEST_INFER_WS/repos/dummy-repo/.git" ] || { fail "dummy-repo not cloned when name omitted"; exit 1; }
grep -q "dummy-repo:" "$TEST_INFER_WS/rnex.yaml" || { fail "dummy-repo not registered in rnex.yaml"; exit 1; }

# 2. rnex repo add with HTTPS URL ending in .git infers name
(cd "$TEST_INFER_WS" && ./rnex repo add https://github.com/example-org/inferred-service.git --disabled >/dev/null)
grep -q "inferred-service:" "$TEST_INFER_WS/rnex.yaml" || { fail "inferred-service not registered from .git URL"; exit 1; }

# 3. rnex repo add with URL with trailing slash and --local infers name
(cd "$TEST_INFER_WS" && ./rnex repo add --local https://github.com/example-org/inferred-local/ --disabled >/dev/null)
grep -q "inferred-local:" "$TEST_INFER_WS/.local.rnex.yaml" || { fail "inferred-local not registered in local config"; exit 1; }

# 4. rnex repo add with SSH scp-like URL infers name
(cd "$TEST_INFER_WS" && ./rnex repo add git@github.com:example-org/ssh-service.git --disabled >/dev/null)
grep -q "ssh-service:" "$TEST_INFER_WS/rnex.yaml" || { fail "ssh-service not registered from SSH URL"; exit 1; }

# 5. Explicit --name form works as expected
(cd "$TEST_INFER_WS" && ./rnex repo add https://github.com/example-org/other.git --name custom-alias --disabled >/dev/null)
grep -q "custom-alias:" "$TEST_INFER_WS/rnex.yaml" || { fail "custom-alias not registered from --name form"; exit 1; }
pass

# --------------------------------------------------------------------------
run_test "Member repository lazy/on-demand .rnex model and readonly: <boolean> setting"
TEST_RO_WS="$TEST_TMP/ro-lazy-ws"
mkdir -p "$TEST_RO_WS"
cp "$CLI" "$TEST_RO_WS/rnex"
chmod +x "$TEST_RO_WS/rnex"
cp -R "$DIR/lib" "$TEST_RO_WS/lib"
cp "$DIR/package.json" "$TEST_RO_WS/package.json"
git -C "$TEST_RO_WS" init -q

(cd "$TEST_RO_WS" && ./rnex init -y >/dev/null)

# 1. rnex repo add clones repo cleanly without creating member .rnex/
(cd "$TEST_RO_WS" && ./rnex repo add "$TEST_REPO" --name standard-repo >/dev/null)
[ -d "$TEST_RO_WS/repos/standard-repo/.git" ] || { fail "standard-repo not cloned"; exit 1; }
[ ! -d "$TEST_RO_WS/repos/standard-repo/.rnex" ] || { fail "standard-repo has unexpected .rnex/ folder"; exit 1; }
! grep -q "rnex_dir" "$TEST_RO_WS/rnex.yaml" || { fail "rnex_dir setting unexpectedly written to rnex.yaml"; exit 1; }

# 2. rnex list shows READONLY column defaulting to false
_list_out="$(cd "$TEST_RO_WS" && ./rnex list 2>&1)"
echo "$_list_out" | grep -q "READONLY" || { fail "rnex list missing READONLY column: $_list_out"; exit 1; }
echo "$_list_out" | grep "standard-repo" | grep -q "false" || { fail "standard-repo readonly not false in list: $_list_out"; exit 1; }

# 3. rnex repo add --readonly marks repository readonly
(cd "$TEST_RO_WS" && ./rnex repo add "$TEST_REPO" --name reference-repo --readonly >/dev/null)
grep -q "readonly: true" "$TEST_RO_WS/rnex.yaml" || { fail "readonly: true not found in rnex.yaml"; exit 1; }
[ ! -d "$TEST_RO_WS/repos/reference-repo/.rnex" ] || { fail "reference-repo has unexpected .rnex/"; exit 1; }

# 4. Status and list reflect readonly status
_list_out="$(cd "$TEST_RO_WS" && ./rnex list 2>&1)"
echo "$_list_out" | grep "reference-repo" | grep -q "true" || { fail "reference-repo readonly not true in list: $_list_out"; exit 1; }
_status_out="$(cd "$TEST_RO_WS" && ./rnex status 2>&1)"
echo "$_status_out" | grep "reference-repo" | grep -q "\[readonly\]" || { fail "reference-repo missing [readonly] in status: $_status_out"; exit 1; }

# 5. rnex repo set readonly toggle commands (global and local)
(cd "$TEST_RO_WS" && ./rnex repo set reference-repo --readwrite --global >/dev/null)
grep -q "readonly: false" "$TEST_RO_WS/rnex.yaml" || { fail "readonly: false not updated in rnex.yaml"; exit 1; }

(cd "$TEST_RO_WS" && ./rnex repo set standard-repo --readonly --local >/dev/null)
[ -f "$TEST_RO_WS/.local.rnex.yaml" ] || { fail ".local.rnex.yaml missing"; exit 1; }
grep -q "readonly: true" "$TEST_RO_WS/.local.rnex.yaml" || { fail "readonly: true not in .local.rnex.yaml"; exit 1; }

# 6. Verify AI instructions and repos instructions mention repository mode rules
[ -f "$TEST_RO_WS/.rnex/ai-instructions.md" ] || { fail ".rnex/ai-instructions.md missing"; exit 1; }
grep -q "Repository Mode Rules" "$TEST_RO_WS/.rnex/ai-instructions.md" || { fail "Repository Mode Rules missing from compiled AI instructions"; exit 1; }
[ -f "$TEST_RO_WS/.rnex/repos-instructions.md" ] || { fail ".rnex/repos-instructions.md missing"; exit 1; }
grep -q "read-only" "$TEST_RO_WS/.rnex/repos-instructions.md" || { fail "read-only directive missing from compiled repos instructions"; exit 1; }

# 7. Member repositories remain 100% clean without .rnex/ directories after sync
(cd "$TEST_RO_WS" && ./rnex sync -y --quiet >/dev/null)
[ ! -d "$TEST_RO_WS/repos/standard-repo/.rnex" ] || { fail ".rnex was created inside member repo standard-repo"; exit 1; }
[ ! -d "$TEST_RO_WS/repos/reference-repo/.rnex" ] || { fail ".rnex was created inside member repo reference-repo"; exit 1; }
pass

# --------------------------------------------------------------------------
run_test "Core skills synced to .rnex/skills/*.md, prompts and workflows purged from .rnex/"
[ ! -d "$TEST_WORKSPACE/.rnex/prompts" ] || { fail ".rnex/prompts directory should not exist"; exit 1; }
[ ! -d "$TEST_WORKSPACE/.rnex/workflows" ] || { fail ".rnex/workflows directory should not exist"; exit 1; }
[ -d "$TEST_WORKSPACE/.rnex/skills" ] || { fail ".rnex/skills directory was not created"; exit 1; }
[ -f "$TEST_WORKSPACE/.rnex/skills/clone-sync.md" ] || { fail "clone-sync skill missing"; exit 1; }
[ -f "$TEST_WORKSPACE/.rnex/skills/batch-exec.md" ] || { fail "batch-exec skill missing"; exit 1; }
[ -f "$TEST_WORKSPACE/.rnex/skills/workspace-status.md" ] || { fail "workspace-status skill missing"; exit 1; }
# Verify member repos do not contain workspace prompts
[ ! -d "$TEST_WORKSPACE/repos/test-app/.rnex/prompts" ] || { fail "Workspace prompts leaked into member repo .rnex"; exit 1; }
[ ! -d "$TEST_WORKSPACE/repos/test-app/.rnex/workflows" ] || { fail "Workspace workflows leaked into member repo .rnex"; exit 1; }
# Verify status highlights workspace skills
_status_prompts="$("$TEST_WORKSPACE/rnex" status 2>&1)"
echo "$_status_prompts" | grep -q "workspace skills" || { fail "Status does not highlight workspace skills"; exit 1; }
pass

# --------------------------------------------------------------------------
run_test "Configurable reposDir lifecycle: init, gitignore, add, clone, status, exec, set, and purge"
TEST_RDIR_WS="$TEST_TMP/custom-repos-dir-ws"
mkdir -p "$TEST_RDIR_WS"
cp "$CLI" "$TEST_RDIR_WS/rnex"
chmod +x "$TEST_RDIR_WS/rnex"
cp -R "$DIR/lib" "$TEST_RDIR_WS/lib"
cp -R "$DIR/plugins" "$TEST_RDIR_WS/plugins"
cp -R "$DIR/skills" "$TEST_RDIR_WS/skills"
cp "$DIR/package.json" "$TEST_RDIR_WS/package.json"
git -C "$TEST_RDIR_WS" init -q

# 1. Initialize workspace with custom --repos-dir services
(cd "$TEST_RDIR_WS" && ./rnex init -y --repos-dir services "$TEST_RDIR_WS" >/dev/null)

[ -d "$TEST_RDIR_WS/services" ] || { fail "Custom services/ directory not created during init"; exit 1; }
[ ! -d "$TEST_RDIR_WS/repos" ] || { fail "Default repos/ directory should not exist"; exit 1; }
grep -q 'reposDir:[ ]*"services"' "$TEST_RDIR_WS/rnex.yaml" || { fail "reposDir: \"services\" not written to rnex.yaml"; exit 1; }
git -C "$TEST_RDIR_WS" check-ignore -q services/ || { fail "services/ is not ignored by git"; exit 1; }
grep -q '!services/\*' "$TEST_RDIR_WS/.ignore" || { fail "!services/* not found in .ignore"; exit 1; }

# Prepare remote repo
_svc_remote="$TEST_TMP/svc-remote-auth"
mkdir -p "$_svc_remote"
git -C "$_svc_remote" init -q
echo "# Auth Service" > "$_svc_remote/README.md"
git -C "$_svc_remote" add .
git -C "$_svc_remote" commit -q -m "initial commit"

# 2. Add repo and verify it clones into services/auth
(cd "$TEST_RDIR_WS" && ./rnex repo add "$_svc_remote" --name auth >/dev/null)
[ -d "$TEST_RDIR_WS/services/auth/.git" ] || { fail "Repository not cloned into services/auth"; exit 1; }
[ ! -d "$TEST_RDIR_WS/repos" ] || { fail "repos/ was created when adding repo"; exit 1; }

# 3. Verify .rnex/repos-instructions.md references services/auth and not repos/auth
[ -f "$TEST_RDIR_WS/.rnex/repos-instructions.md" ] || { fail ".rnex/repos-instructions.md missing"; exit 1; }
grep -q "services/auth" "$TEST_RDIR_WS/.rnex/repos-instructions.md" || { fail "repos-instructions.md does not reference services/auth"; exit 1; }
! grep -q "repos/auth" "$TEST_RDIR_WS/.rnex/repos-instructions.md" || { fail "repos-instructions.md still references repos/auth"; exit 1; }

# 4. Verify rnex status checks services/ in gitignore
_status_out="$(cd "$TEST_RDIR_WS" && ./rnex status 2>&1)"
echo "$_status_out" | grep -q "services/" || { fail "rnex status does not report services/ ignore"; exit 1; }

# 5. Verify rnex exec runs inside services/auth
_exec_pwd="$(cd "$TEST_RDIR_WS" && ./rnex exec pwd 2>&1)"
echo "$_exec_pwd" | grep -q "services/auth" || { fail "rnex exec did not execute inside services/auth: $_exec_pwd"; exit 1; }

# 6. Verify rnex repo set --readonly marks services/auth readonly in status and list
(cd "$TEST_RDIR_WS" && ./rnex repo set auth --readonly >/dev/null)
_rlist_out="$(cd "$TEST_RDIR_WS" && ./rnex repo list 2>&1)"
echo "$_rlist_out" | grep "auth" | grep -q "true" || { fail "auth readonly not true in list: $_rlist_out"; exit 1; }
_rstatus_out="$(cd "$TEST_RDIR_WS" && ./rnex repo status auth 2>&1)"
echo "$_rstatus_out" | grep -qi "Readonly:[ ]*true" || { fail "auth missing Readonly: true in repo status: $_rstatus_out"; exit 1; }
_ws_status="$(cd "$TEST_RDIR_WS" && ./rnex status 2>&1)"
echo "$_ws_status" | grep "auth" | grep -q "\[readonly\]" || { fail "auth missing [readonly] in workspace status: $_ws_status"; exit 1; }

# 7. Verify rnex repo remove --purge removes services/auth
(cd "$TEST_RDIR_WS" && ./rnex repo remove auth --purge -y >/dev/null)
[ ! -d "$TEST_RDIR_WS/services/auth" ] || { fail "services/auth was not purged"; exit 1; }
pass

# --------------------------------------------------------------------------
run_test "reposDir two-level config override (.local.rnex.yaml) and path traversal fallback"
TEST_RDIR_OVR="$TEST_TMP/repos-dir-ovr-ws"
mkdir -p "$TEST_RDIR_OVR"
cp "$CLI" "$TEST_RDIR_OVR/rnex"
chmod +x "$TEST_RDIR_OVR/rnex"
cp -R "$DIR/lib" "$TEST_RDIR_OVR/lib"
cp -R "$DIR/plugins" "$TEST_RDIR_OVR/plugins"
cp -R "$DIR/skills" "$TEST_RDIR_OVR/skills"
cp "$DIR/package.json" "$TEST_RDIR_OVR/package.json"
git -C "$TEST_RDIR_OVR" init -q

"$TEST_RDIR_OVR/rnex" init -y "$TEST_RDIR_OVR" >/dev/null

# Set base config reposDir: "components"
_sed_cmd='s/^reposDir:.*/reposDir: "components"/'
sed "$_sed_cmd" "$TEST_RDIR_OVR/rnex.yaml" > "$TEST_RDIR_OVR/rnex.yaml.tmp" && mv "$TEST_RDIR_OVR/rnex.yaml.tmp" "$TEST_RDIR_OVR/rnex.yaml"

# Override in .local.rnex.yaml
cat <<'LOCAL_EOF' > "$TEST_RDIR_OVR/.local.rnex.yaml"
reposDir: "local-components"
LOCAL_EOF

(cd "$TEST_RDIR_OVR" && ./rnex sync >/dev/null)
[ -d "$TEST_RDIR_OVR/local-components" ] || { fail "local-components/ not created from .local.rnex.yaml override"; exit 1; }
git -C "$TEST_RDIR_OVR" check-ignore -q local-components/ || { fail "local-components/ not ignored in git"; exit 1; }

# Test path traversal security fallback
cat <<'TRAVERSAL_EOF' > "$TEST_RDIR_OVR/.local.rnex.yaml"
reposDir: "../escaping"
TRAVERSAL_EOF

_resolved_trav="$(cd "$TEST_RDIR_OVR" && . "$DIR/lib/core.sh" && . "$DIR/lib/workspace.sh" && . "$DIR/lib/yaml.sh" && WORKSPACE_YAML="$TEST_RDIR_OVR/rnex.yaml" WORKSPACE_LOCAL_YAML="$TEST_RDIR_OVR/.local.rnex.yaml" yaml_get_repos_dir)"
[ "$_resolved_trav" = "repos" ] || { fail "Path traversal ../escaping did not fall back to repos, got '$_resolved_trav'"; exit 1; }

cat <<'ABSOLUTE_EOF' > "$TEST_RDIR_OVR/.local.rnex.yaml"
reposDir: "/root/abs"
ABSOLUTE_EOF

_resolved_abs="$(cd "$TEST_RDIR_OVR" && . "$DIR/lib/core.sh" && . "$DIR/lib/workspace.sh" && . "$DIR/lib/yaml.sh" && WORKSPACE_YAML="$TEST_RDIR_OVR/rnex.yaml" WORKSPACE_LOCAL_YAML="$TEST_RDIR_OVR/.local.rnex.yaml" yaml_get_repos_dir)"
[ "$_resolved_abs" = "repos" ] || { fail "Absolute path /root/abs did not fall back to repos, got '$_resolved_abs'"; exit 1; }

cat <<'DOT_EOF' > "$TEST_RDIR_OVR/.local.rnex.yaml"
reposDir: "."
DOT_EOF

_resolved_dot="$(cd "$TEST_RDIR_OVR" && . "$DIR/lib/core.sh" && . "$DIR/lib/workspace.sh" && . "$DIR/lib/yaml.sh" && WORKSPACE_YAML="$TEST_RDIR_OVR/rnex.yaml" WORKSPACE_LOCAL_YAML="$TEST_RDIR_OVR/.local.rnex.yaml" yaml_get_repos_dir)"
[ "$_resolved_dot" = "repos" ] || { fail "Dot path . did not fall back to repos, got '$_resolved_dot'"; exit 1; }
pass


# --------------------------------------------------------------------------
run_test "Compiled ai-instructions.md reflects two-level merged config (.local.rnex.yaml wins)"
TEST_MERGE_WS="$TEST_TMP/merge-ai-workspace"
mkdir -p "$TEST_MERGE_WS"
cp "$CLI" "$TEST_MERGE_WS/rnex"
chmod +x "$TEST_MERGE_WS/rnex"
cp -R "$DIR/lib" "$TEST_MERGE_WS/lib"
cp -R "$DIR/plugins" "$TEST_MERGE_WS/plugins"
cp -R "$DIR/skills" "$TEST_MERGE_WS/skills"
"$TEST_MERGE_WS/rnex" init -y "$TEST_MERGE_WS" >/dev/null 2>&1
cat <<'MERGE_EOF' > "$TEST_MERGE_WS/rnex.yaml"
name: merge-ws
repos:
  repo-beta:
    url: "https://example.invalid/beta.git"
    enabled: true
  repo-alpha:
    url: "https://example.invalid/alpha.git"
    readonly: false
    branch: main
MERGE_EOF
cat <<'MERGE_LOCAL_EOF' > "$TEST_MERGE_WS/.local.rnex.yaml"
repos:
  repo-alpha:
    readonly: true
    branch: dev
  repo-beta:
    enabled: false
MERGE_LOCAL_EOF
(cd "$TEST_MERGE_WS" && ./rnex sync -y >/dev/null 2>&1)
_merge_ai="$TEST_MERGE_WS/.rnex/ai-instructions.md"
_merge_repos="$TEST_MERGE_WS/.rnex/repos-instructions.md"
[ -f "$_merge_ai" ] || { fail "ai-instructions.md missing after sync"; exit 1; }
[ -f "$_merge_repos" ] || { fail "repos-instructions.md missing after sync"; exit 1; }
grep -qF "| \`repos/repo-alpha\` | \`read-only\` |" "$_merge_repos" || { fail "repo-alpha not rendered with local overrides (read-only) in repos-instructions.md"; exit 1; }
! grep -qF "repo-beta" "$_merge_repos" || { fail "Disabled repo-beta present in active table of repos-instructions.md"; exit 1; }
grep -qF "Do NOT make any decisions, start searching across directories, or run arbitrary commands" "$_merge_ai" || { fail "Missing Execution Gate constraint in ai-instructions.md"; exit 1; }
grep -qF "conditional triggers" "$_merge_ai" || { fail "Execution Gate missing conditional trigger guidance in ai-instructions.md"; exit 1; }
! grep -qF "perform all instructions in this file and all files referenced by this file" "$_merge_ai" || { fail "Execution Gate still mandates eager execution of all referenced files"; exit 1; }
! grep -qE "Read .*\.local\.rnex\.yaml" "$_merge_ai" || { fail "ai-instructions.md still instructs reading config files"; exit 1; }
pass

# --------------------------------------------------------------------------
run_test "Compiled ai-instructions.md is byte-for-byte deterministic across runs and repo declaration order"
(cd "$TEST_MERGE_WS" && ./rnex sync -y >/dev/null 2>&1)
_det_1="$(cksum < "$_merge_ai")"
(cd "$TEST_MERGE_WS" && ./rnex sync -y >/dev/null 2>&1)
_det_2="$(cksum < "$_merge_ai")"
cat <<'MERGE_REV_EOF' > "$TEST_MERGE_WS/rnex.yaml"
name: merge-ws
repos:
  repo-alpha:
    url: "https://example.invalid/alpha.git"
    readonly: false
    branch: main
  repo-beta:
    url: "https://example.invalid/beta.git"
    enabled: true
MERGE_REV_EOF
(cd "$TEST_MERGE_WS" && ./rnex sync -y >/dev/null 2>&1)
_det_3="$(cksum < "$_merge_ai")"
[ "$_det_1" = "$_det_2" ] || { fail "ai-instructions.md changed between identical syncs"; exit 1; }
[ "$_det_1" = "$_det_3" ] || { fail "ai-instructions.md depends on repo declaration order"; exit 1; }

# Verify rnex repo set updates .rnex/repos-instructions.md and rnex plugin enable/disable updates .rnex/ai-instructions.md
(cd "$TEST_MERGE_WS" && ./rnex repo set repo-alpha --readwrite --local >/dev/null 2>&1)
grep -qF "| \`repos/repo-alpha\` | \`read-write\` |" "$_merge_repos" || { fail "rnex repo set --readwrite did not immediately update repos-instructions.md"; exit 1; }
(cd "$TEST_MERGE_WS" && ./rnex repo set repo-alpha --readonly --local >/dev/null 2>&1)
grep -qF "| \`repos/repo-alpha\` | \`read-only\` |" "$_merge_repos" || { fail "rnex repo set --readonly did not immediately update repos-instructions.md"; exit 1; }

mkdir -p "$TEST_MERGE_WS/plugins/plug-sample"
cat <<'EOF_SAMPLE_AI' > "$TEST_MERGE_WS/plugins/plug-sample/ai-instructions.md"
# Sample AI Instructions
EOF_SAMPLE_AI
cat <<'EOF_SAMPLE_CFG' > "$TEST_MERGE_WS/plugins/plug-sample/plugin.yaml"
name: plug-sample
version: 1.0.0
EOF_SAMPLE_CFG
(cd "$TEST_MERGE_WS" && ./rnex plugin enable plug-sample >/dev/null 2>&1)
grep -qF "Read and follow \`.rnex/plugins/plug-sample/ai-instructions.md\`" "$_merge_ai" || { fail "rnex plugin enable did not immediately update ai-instructions.md"; exit 1; }
(cd "$TEST_MERGE_WS" && ./rnex plugin disable plug-sample >/dev/null 2>&1)
! grep -qF "plug-sample" "$_merge_ai" || { fail "rnex plugin disable did not immediately update ai-instructions.md"; exit 1; }
grep -qF "No plugin AI instructions registered." "$_merge_ai" || { fail "fallback text missing when no plugins have ai instructions"; exit 1; }
rm -rf "$TEST_MERGE_WS/plugins/plug-sample" "$TEST_MERGE_WS/.rnex/plugins/plug-sample"
pass

# --------------------------------------------------------------------------
run_test "Dedicated repos instructions: rnex sync creates .rnex/repos-instructions.md with Path and Mode schema"
TEST_REPOS_INSTR_WS="$TEST_TMP/repos-instr-ws"
mkdir -p "$TEST_REPOS_INSTR_WS"
cp "$CLI" "$TEST_REPOS_INSTR_WS/rnex"
chmod +x "$TEST_REPOS_INSTR_WS/rnex"
cp "$DIR/package.json" "$TEST_REPOS_INSTR_WS/package.json"
cp -R "$DIR/lib" "$TEST_REPOS_INSTR_WS/lib"
cp -R "$DIR/templates" "$TEST_REPOS_INSTR_WS/templates"
(cd "$TEST_REPOS_INSTR_WS" && ./rnex init -y >/dev/null)

# Configure repositories in rnex.yaml: app-backend (read-write), app-frontend (readonly), app-tools (enabled)
cat <<'EOF_RI_YAML' >> "$TEST_REPOS_INSTR_WS/rnex.yaml"
repos:
  app-backend:
    url: "https://example.invalid/backend.git"
    readonly: false
  app-frontend:
    url: "https://example.invalid/frontend.git"
    readonly: true
  app-tools:
    url: "https://example.invalid/tools.git"
    enabled: true
EOF_RI_YAML

# In .local.rnex.yaml: disable app-tools, make app-frontend enabled and readonly
cat <<'EOF_RI_LOCAL' > "$TEST_REPOS_INSTR_WS/.local.rnex.yaml"
repos:
  app-tools:
    enabled: false
  app-frontend:
    enabled: true
    readonly: true
EOF_RI_LOCAL

# Run rnex sync
(cd "$TEST_REPOS_INSTR_WS" && ./rnex sync --quiet)

_repos_instr="$TEST_REPOS_INSTR_WS/.rnex/repos-instructions.md"
[ -f "$_repos_instr" ] || { fail ".rnex/repos-instructions.md missing after sync"; exit 1; }

# Assert exact header columns | Path | Mode |
grep -qF '| Path | Mode |' "$_repos_instr" || { fail "Missing header '| Path | Mode |' in $_repos_instr"; exit 1; }
grep -qF '| :--- | :--- |' "$_repos_instr" || { fail "Missing alignment '| :--- | :--- |' in $_repos_instr"; exit 1; }

# Assert redundant columns are excluded
! grep -q 'Repository' "$_repos_instr" || { fail "Redundant 'Repository' column present in repos-instructions.md"; exit 1; }
! grep -q 'Branch' "$_repos_instr" || { fail "Redundant 'Branch' column present in repos-instructions.md"; exit 1; }
! grep -q 'Description' "$_repos_instr" || { fail "Redundant 'Description' column present in repos-instructions.md"; exit 1; }

# Assert active rows: app-backend is read-write, app-frontend is read-only
grep -qF "| \`repos/app-backend\` | \`read-write\` |" "$_repos_instr" || { fail "app-backend read-write row missing or malformed"; exit 1; }
grep -qF "| \`repos/app-frontend\` | \`read-only\` |" "$_repos_instr" || { fail "app-frontend read-only row missing or malformed"; exit 1; }

# Assert disabled repo (app-tools) is omitted from repos-instructions.md
! grep -q 'app-tools' "$_repos_instr" || { fail "Disabled app-tools unexpectedly found in repos-instructions.md"; exit 1; }

# Assert mode rules header is present
grep -qF '# Active Member Repositories' "$_repos_instr" || { fail "Missing '# Active Member Repositories' header"; exit 1; }
grep -qF -- "- **\`read-write\`**" "$_repos_instr" || { fail "Missing read-write rule description"; exit 1; }
grep -qF -- "- **\`read-only\`**" "$_repos_instr" || { fail "Missing read-only rule description"; exit 1; }

# Test zero active repositories fallback
cat <<'EOF_RI_ZERO' > "$TEST_REPOS_INSTR_WS/.local.rnex.yaml"
repos:
  app-backend:
    enabled: false
  app-frontend:
    enabled: false
  app-tools:
    enabled: false
EOF_RI_ZERO

(cd "$TEST_REPOS_INSTR_WS" && ./rnex sync --quiet)
grep -qF 'No active member repositories configured.' "$_repos_instr" || { fail "Missing zero repos fallback notice"; exit 1; }
! grep -qF '| Path | Mode |' "$_repos_instr" || { fail "Header table should not be present when zero repos are active"; exit 1; }
pass

# --------------------------------------------------------------------------
run_test "Removed top-level manifest version: rnex init omits version and legacy version fails fast"
TEST_VER_WS="$TEST_TMP/version-removed-ws"
mkdir -p "$TEST_VER_WS"
cp "$CLI" "$TEST_VER_WS/rnex"
chmod +x "$TEST_VER_WS/rnex"
cp "$DIR/package.json" "$TEST_VER_WS/package.json"
cp -R "$DIR/lib" "$TEST_VER_WS/lib"
cp -R "$DIR/templates" "$TEST_VER_WS/templates"
cp -R "$DIR/skills" "$TEST_VER_WS/skills"
mkdir -p "$TEST_VER_WS/plugins"

(cd "$TEST_VER_WS" && ./rnex init -y "$TEST_VER_WS" >/dev/null)

# 1. rnex init generates rnex.yaml without top-level version:, and sync/status do not add it
if grep -q '^version:' "$TEST_VER_WS/rnex.yaml"; then
  fail "rnex init unexpectedly wrote top-level version: in rnex.yaml: $(cat "$TEST_VER_WS/rnex.yaml")"
  exit 1
fi
(cd "$TEST_VER_WS" && ./rnex sync -y >/dev/null)
if grep -q '^version:' "$TEST_VER_WS/rnex.yaml"; then
  fail "rnex sync unexpectedly inserted top-level version: in rnex.yaml"
  exit 1
fi
_ver_status_clean="$(cd "$TEST_VER_WS" && ./rnex status 2>&1)"
echo "$_ver_status_clean" | grep -q "synchronized" || { fail "Workspace not synchronized after clean init/sync: $_ver_status_clean"; exit 1; }

# 2. Legacy top-level version: in rnex.yaml fails fast on sync, status, and clone without mutating rnex.yaml
for _leg_ver in '"1"' '0.9.1'; do
  printf '# Header comment\nversion: %s\nreposDir: "repos"\nrepos:\n' "$_leg_ver" > "$TEST_VER_WS/rnex.yaml"
  _ver_cksum_before="$(cksum < "$TEST_VER_WS/rnex.yaml")"
  for _leg_ver_cmd in "sync" "status" "clone"; do
    set +e
    (cd "$TEST_VER_WS" && ./rnex "$_leg_ver_cmd" >/dev/null 2>"$TEST_VER_WS/err_ver_${_leg_ver_cmd}.log")
    _vrc=$?
    set -e
    [ "$_vrc" -ne 0 ] || { fail "Expected non-zero exit for top-level version: $_leg_ver on 'rnex $_leg_ver_cmd'"; exit 1; }
    grep -qF "rnex.yaml" "$TEST_VER_WS/err_ver_${_leg_ver_cmd}.log" || {
      fail "Missing rnex.yaml filename in version migration error: $(cat "$TEST_VER_WS/err_ver_${_leg_ver_cmd}.log")"
      exit 1
    }
    grep -qF "version" "$TEST_VER_WS/err_ver_${_leg_ver_cmd}.log" || {
      fail "Missing version key hint in migration error: $(cat "$TEST_VER_WS/err_ver_${_leg_ver_cmd}.log")"
      exit 1
    }
    [ "$(cksum < "$TEST_VER_WS/rnex.yaml")" = "$_ver_cksum_before" ] || {
      fail "rnex $_leg_ver_cmd unexpectedly mutated rnex.yaml on failed validation"
      exit 1
    }
  done
done

# 3. Top-level version: in .local.rnex.yaml (with clean rnex.yaml) also fails fast
printf 'reposDir: "repos"\nrepos:\n' > "$TEST_VER_WS/rnex.yaml"
printf 'version: "1"\n' > "$TEST_VER_WS/.local.rnex.yaml"
set +e
(cd "$TEST_VER_WS" && ./rnex sync >/dev/null 2>"$TEST_VER_WS/err_ver_local.log")
_ver_loc_rc=$?
set -e
rm -f "$TEST_VER_WS/.local.rnex.yaml"
[ "$_ver_loc_rc" -ne 0 ] || { fail "Expected non-zero exit for top-level version: in .local.rnex.yaml"; exit 1; }
grep -qF ".local.rnex.yaml" "$TEST_VER_WS/err_ver_local.log" || {
  fail "Missing .local.rnex.yaml filename in version migration error: $(cat "$TEST_VER_WS/err_ver_local.log")"
  exit 1
}
grep -qF "version" "$TEST_VER_WS/err_ver_local.log" || {
  fail "Missing version key hint for .local.rnex.yaml: $(cat "$TEST_VER_WS/err_ver_local.log")"
  exit 1
}

# 4. Nested (indented) version: inside a section must NOT trigger false-positive rejection
cat <<'EOF_VER_NESTED' > "$TEST_VER_WS/rnex.yaml"
reposDir: "repos"
repos:
  nested-sample:
    url: "https://example.invalid/nested.git"
    version: "2.0.0"
EOF_VER_NESTED
(cd "$TEST_VER_WS" && ./rnex sync --quiet)
_ver_nested_status="$(cd "$TEST_VER_WS" && ./rnex status 2>&1)"
echo "$_ver_nested_status" | grep -q "synchronized" || { fail "Workspace not synchronized with nested version key: $_ver_nested_status"; exit 1; }
if grep -q '^version:' "$TEST_VER_WS/rnex.yaml"; then
  fail "rnex.yaml unexpectedly gained a top-level version: key"
  exit 1
fi
pass

# ==============================================================================
# Regression: init --repos-dir plugin defaults, dotted repo names, custom
# .code-workspace folder paths, and standalone scoped plugin manifest lookup
# ==============================================================================
run_test "Regression: init --repos-dir plugin defaults, dotted repo keys, custom .code-workspace path, and scoped SDK manifest lookup"
TEST_REG_WS="$TEST_TMP/regression-fixes-ws"
setup_test_workspace
mkdir -p "$TEST_REG_WS"
cp "$CLI" "$TEST_REG_WS/rnex"
chmod +x "$TEST_REG_WS/rnex"
cp "$DIR/package.json" "$TEST_REG_WS/package.json"
link_dir_contents "$DIR/lib" "$TEST_REG_WS/lib"
link_dir_contents "$DIR/plugins" "$TEST_REG_WS/plugins"
link_dir_contents "$DIR/skills" "$TEST_REG_WS/skills"

# 1. init --repos-dir <custom> --llm-wiki expands {reposDir} using the custom dir
(cd "$TEST_REG_WS" && ./rnex init -y --repos-dir packages-src --vscode --llm-wiki --copilot >/dev/null)
grep -q 'packages-src/\*\*/README.md' "$TEST_REG_WS/rnex.yaml" || {
  fail "init --repos-dir did not expand {reposDir} in plugin defaults: $(cat "$TEST_REG_WS/rnex.yaml")"; exit 1;
}

# 2. Dotted repo names match literally (never treat '.' as regex wildcard)
(cd "$TEST_REG_WS" && ./rnex repo add "$TEST_REPO" --name acmeXio >/dev/null)
(cd "$TEST_REG_WS" && ./rnex repo add "$TEST_REPO" --name acme.io >/dev/null)
(cd "$TEST_REG_WS" && ./rnex repo set acme.io --readonly --global >/dev/null)
(cd "$TEST_REG_WS" && ./rnex repo remove acme.io -y >/dev/null)
grep -q '^  acmeXio:' "$TEST_REG_WS/rnex.yaml" || { fail "Removing acme.io accidentally removed acmeXio"; exit 1; }
! grep -q '^  acme\.io:' "$TEST_REG_WS/rnex.yaml" || { fail "acme.io was not removed from rnex.yaml"; exit 1; }

# 3. Custom repo path is reflected in scoped vscode plugin rnex.code-workspace folders
mkdir -p "$TEST_REG_WS/external/custom-svc"
cat <<EOF_REG_CUSTOM >> "$TEST_REG_WS/rnex.yaml"
  custom-svc:
    path: external/custom-svc
    url: $TEST_REPO
EOF_REG_CUSTOM
(cd "$TEST_REG_WS" && ./rnex sync --quiet)
grep -q '"path": "external/custom-svc"' "$TEST_REG_WS/rnex.code-workspace" || {
  fail "rnex.code-workspace did not honor custom repo path: $(cat "$TEST_REG_WS/rnex.code-workspace")"; exit 1;
}

# 4. Standalone env -i SDK provider sync resolves .rnex/plugins/<name>/plugin.yaml without root plugins/
rm -rf "$TEST_REG_WS/plugins" "$TEST_REG_WS/.github/copilot-instructions.md"
env -i PATH="$PATH" HOME="$HOME" RNEX_ROOT="$TEST_REG_WS" RNEX_LIB_DIR="$DIR/lib" \
  sh -c '. "$RNEX_LIB_DIR/sdk.sh" && rnex_sdk_sync_provider "$RNEX_ROOT" "copilot"' >/dev/null 2>&1
[ -f "$TEST_REG_WS/.github/copilot-instructions.md" ] || {
  fail "Standalone provider hook failed to resolve manifest from .rnex/plugins/copilot/plugin.yaml"; exit 1;
}
pass

# --------------------------------------------------------------------------
run_test "Core YAML primitives: arbitrary-depth path queries, pure POSIX YAML-to-JSON, and zero core code-workspace logic"
(
  SCRIPT_LOCATION="$DIR"
  # shellcheck source=lib/core.sh
  . "$DIR/lib/core.sh"
  # shellcheck source=lib/yaml.sh
  . "$DIR/lib/yaml.sh"
  # shellcheck source=lib/ai.sh
  . "$DIR/lib/ai.sh"

  # 1. Confirm deleted core VS Code workspace functions no longer exist in core libs
  if command -v sync_code_workspace >/dev/null 2>&1; then exit 5; fi
  if command -v rnex_get_code_workspace_enabled >/dev/null 2>&1; then exit 6; fi
  if command -v rnex_get_code_workspace_name >/dev/null 2>&1; then exit 7; fi
  if command -v rnex_get_code_workspace_settings_json >/dev/null 2>&1; then exit 8; fi
  if command -v rnex_is_legacy_code_workspace >/dev/null 2>&1; then exit 9; fi

  _yaml_ws="$TEST_TMP/yaml-primitives-ws"
  mkdir -p "$_yaml_ws"

  # 2. Multi-level nested YAML path extraction & YAML-to-JSON serialization (5 levels deep)
  cat <<'EOF_YP_MIXED' > "$_yaml_ws/rnex.yaml"
plugins:
  sample:
    nested:
      enabled: true
      options:
        editor.tabSize: 2
        editor.formatOnSave: true
        files.eol: "\n"
        custom.null: null
        custom.tilde: ~
        workbench.colorCustomizations:
          "editor.background": "#ff0000" # inline comment stripped outside quotes
        eslint.workingDirectories: ["repos/api", "repos/web"]
        block.items:
          - alpha
          - "beta"
        "key\"quoted:colon": 'val''s'
EOF_YP_MIXED

  rnex_yaml_has_path "$_yaml_ws/rnex.yaml" "plugins" "sample" "nested" "options" || exit 20
  [ "$(rnex_yaml_get_path_scalar "$_yaml_ws/rnex.yaml" "plugins" "sample" "nested" "enabled")" = "true" ] || exit 21
  _ser_mix="$(rnex_yaml_extract_path_block "$_yaml_ws/rnex.yaml" "plugins" "sample" "nested" "options" | rnex_yaml_block_to_json)" || exit 22
  if printf '%s\n' "$_ser_mix" | grep -qE ',[[:space:]]*[}\]]'; then exit 23; fi
  if printf '%s\n' "$_ser_mix" | grep -q 'inline comment stripped'; then exit 24; fi
  if command -v node >/dev/null 2>&1; then
    node - "$_ser_mix" <<'EOF_YP_NODE' || exit 25
const assert = require("assert");
const obj = JSON.parse(process.argv[2]);
assert.strictEqual(obj["editor.tabSize"], 2);
assert.strictEqual(obj["editor.formatOnSave"], true);
assert.strictEqual(obj["files.eol"], "\n");
assert.strictEqual(obj["custom.null"], null);
assert.strictEqual(obj["custom.tilde"], null);
assert.strictEqual(obj["workbench.colorCustomizations"]["editor.background"], "#ff0000");
assert.deepStrictEqual(obj["eslint.workingDirectories"], ["repos/api", "repos/web"]);
assert.deepStrictEqual(obj["block.items"], ["alpha", "beta"]);
assert.strictEqual(obj['key"quoted:colon'], "val's");
EOF_YP_NODE
  elif command -v python3 >/dev/null 2>&1; then
    python3 - "$_ser_mix" <<'EOF_YP_PY' || exit 25
import json, sys
obj = json.loads(sys.argv[1])
assert obj["editor.tabSize"] == 2
assert obj["editor.formatOnSave"] is True
assert obj["files.eol"] == "\n"
assert obj["custom.null"] is None
assert obj["custom.tilde"] is None
assert obj["workbench.colorCustomizations"]["editor.background"] == "#ff0000"
assert obj["eslint.workingDirectories"] == ["repos/api", "repos/web"]
assert obj["block.items"] == ["alpha", "beta"]
assert obj['key"quoted:colon'] == "val's"
EOF_YP_PY
  else
    exit 25
  fi

  # 3. Malformed YAML blocks fail fast
  for _bad_yaml in \
    "$(printf 'a: *alias')" \
    "$(printf 'a: &anc val')" \
    "$(printf 'obj:\n\ta: 1')" \
    "$(printf 'obj:\n    a: 1\n  b: 2')" \
    "$(printf 'arr: [1, 2')"; do
    if printf '%s\n' "$_bad_yaml" | rnex_yaml_block_to_json >/dev/null 2>&1; then exit 30; fi
  done

  # 4. templates/rnex.example.yaml uses plugins.vscode.codeWorkspace with zero top-level codeWorkspace
  if grep -q '^codeWorkspace:' "$DIR/templates/rnex.example.yaml"; then exit 40; fi
  if grep -q '^version:' "$DIR/templates/rnex.example.yaml"; then exit 46; fi
  rnex_yaml_has_path "$DIR/templates/rnex.example.yaml" "plugins" "vscode" "codeWorkspace" || exit 41
  [ "$(rnex_yaml_get_path_scalar "$DIR/templates/rnex.example.yaml" "plugins" "vscode" "codeWorkspace" "name")" = "rnex" ] || exit 42
  [ "$(rnex_yaml_get_path_scalar "$DIR/templates/rnex.example.yaml" "plugins" "vscode" "codeWorkspace" "includeReadonlyRepos")" = "true" ] || exit 43
  NEXUS_CONFIG="$DIR/templates/rnex.example.yaml" NEXUS_LOCAL_CONFIG="$_yaml_ws/nonexistent.local.yaml" \
    yaml_check_deprecated_manifest_keys || exit 44
  if grep -q 'code-workspace' "$DIR/lib/ai.sh"; then exit 45; fi
) || { fail "Core YAML primitives & decoupling tests failed (rc=$?)"; exit 1; }
pass

# --------------------------------------------------------------------------
run_test "Security & resilience: git flag injection, exec external path guard, nested repo pruning, and clone failure propagation"
TEST_SEC_RES_WS="$TEST_TMP/sec-resilience-ws"
mkdir -p "$TEST_SEC_RES_WS"
cp "$CLI" "$TEST_SEC_RES_WS/rnex"
chmod +x "$TEST_SEC_RES_WS/rnex"
cp "$DIR/package.json" "$TEST_SEC_RES_WS/package.json"
cp -R "$DIR/lib" "$TEST_SEC_RES_WS/lib"
cp -R "$DIR/templates" "$TEST_SEC_RES_WS/templates"
cp -R "$DIR/skills" "$TEST_SEC_RES_WS/skills"
cp -R "$DIR/plugins" "$TEST_SEC_RES_WS/plugins"
(cd "$TEST_SEC_RES_WS" && ./rnex init -y >/dev/null)

# 1. git clone flag & ext:: injection rejected inside git_clone_member_repo via rnex.yaml
cat <<EOF_SR_INJ > "$TEST_SEC_RES_WS/rnex.yaml"
repos:
  badflag:
    url: "--upload-pack=touch $TEST_TMP/pwn_flag"
  badext:
    url: "ext::sh -c 'touch $TEST_TMP/pwn_ext'"
  badbranch:
    url: "$TEST_REPO"
    branch: "--upload-pack=touch $TEST_TMP/pwn_branch"
plugins:
EOF_SR_INJ
set +e
_sr_clone_out="$(cd "$TEST_SEC_RES_WS" && ./rnex clone 2>&1)"
_sr_clone_rc=$?
_sr_rclone_out="$(cd "$TEST_SEC_RES_WS" && ./rnex repo clone badflag 2>&1)"
_sr_rclone_rc=$?
set -e
[ "$_sr_clone_rc" -ne 0 ] && [ "$_sr_rclone_rc" -ne 0 ] || { fail "git clone injection was not rejected"; exit 1; }
echo "$_sr_clone_out" | grep -q "Unsafe Git URL" || { fail "Expected Unsafe Git URL rejection in rnex clone: $_sr_clone_out"; exit 1; }
echo "$_sr_clone_out" | grep -q "Unsafe Git branch" || { fail "Expected Unsafe Git branch rejection in rnex clone: $_sr_clone_out"; exit 1; }
echo "$_sr_rclone_out" | grep -q "Unsafe Git URL" || { fail "Expected Unsafe Git URL rejection in rnex repo clone: $_sr_rclone_out"; exit 1; }
[ ! -e "$TEST_TMP/pwn_flag" ] && [ ! -e "$TEST_TMP/pwn_ext" ] && [ ! -e "$TEST_TMP/pwn_branch" ] || { fail "git clone injection executed payload"; exit 1; }
printf 'repos:\nplugins:\n' > "$TEST_SEC_RES_WS/rnex.yaml"

# 2. rnex repo exec rejects external path
printf 'repos:\n  ext:\n    url: https://example.com/ext.git\n    path: %s\n' "$TEST_OUTSIDE" > "$TEST_SEC_RES_WS/.local.rnex.yaml"
set +e
(cd "$TEST_SEC_RES_WS" && ./rnex repo exec ext pwd >/dev/null 2>&1)
_sr_exec_rc=$?
set -e
[ "$_sr_exec_rc" -ne 0 ] || { fail "rnex repo exec allowed external path"; exit 1; }
rm -f "$TEST_SEC_RES_WS/.local.rnex.yaml"

# 3. Nested repo path and ./repos/<name> preserved by prune_unlisted_repos
mkdir -p "$TEST_SEC_RES_WS/repos/services/api" "$TEST_SEC_RES_WS/repos/dotrel" "$TEST_SEC_RES_WS/repos/stale-unlisted"
cat <<'EOF_SR_NEST' > "$TEST_SEC_RES_WS/rnex.yaml"
plugins: {}
repos:
  api:
    url: https://example.com/a.git
    path: repos/services/api
  dotrel:
    url: https://example.com/d.git
    path: ./repos/dotrel
EOF_SR_NEST
(cd "$TEST_SEC_RES_WS" && ./rnex sync -y --quiet)
[ -d "$TEST_SEC_RES_WS/repos/services/api" ] || { fail "prune_unlisted_repos deleted nested repo repos/services/api"; exit 1; }
[ -d "$TEST_SEC_RES_WS/repos/dotrel" ] || { fail "prune_unlisted_repos deleted ./repos/dotrel"; exit 1; }
[ ! -e "$TEST_SEC_RES_WS/repos/stale-unlisted" ] || { fail "prune_unlisted_repos failed to prune stale-unlisted"; exit 1; }

# 4. rnex clone propagates non-zero exit code when a repo fails to clone
cat <<'EOF_SR_CLONE' > "$TEST_SEC_RES_WS/rnex.yaml"
plugins: {}
repos:
  broken:
    url: /nonexistent/invalid/repo.git
EOF_SR_CLONE
set +e
(cd "$TEST_SEC_RES_WS" && ./rnex clone >/dev/null 2>&1)
_sr_clone_rc=$?
set -e
[ "$_sr_clone_rc" -ne 0 ] || { fail "rnex clone exited 0 despite failed git clone"; exit 1; }
pass

# --------------------------------------------------------------------------
run_test "Phase 2 YAML hardening: parser/mutator correctness, quote-aware arrays, permission preservation, locking, UTF-8, and zero hardcoded plugins"
_y2_ws="$TEST_TMP/p2-yaml-ws"
mkdir -p "$_y2_ws"

# 1. plugins.<name>: false/true/inline/sequence/4-space indent
sh -c '
  . "$1/lib/core.sh"
  . "$1/lib/yaml.sh"
  NEXUS_DIR="$2"; RNEX_ROOT="$2"
  WORKSPACE_YAML="$2/rnex.yaml"; WORKSPACE_LOCAL_YAML="$2/.local.rnex.yaml"
  cat <<'\''EOF_Y1'\'' > "$WORKSPACE_YAML"
plugins:
  claude: false
  cursor: true
  gemini:
    enabled: true
  windsurf: { enabled: false }
EOF_Y1
  ! yaml_plugin_enabled claude || exit 1
  yaml_plugin_enabled cursor || exit 2
  yaml_plugin_enabled gemini || exit 3
  ! yaml_plugin_enabled windsurf || exit 4

  # Sequence + inline plugins map + 4-space indent
  cat <<'\''EOF_Y2'\'' > "$WORKSPACE_YAML"
plugins:
    - codex
    claude:
        enabled: false
EOF_Y2
  yaml_plugin_enabled codex || exit 5
  ! yaml_plugin_enabled claude || exit 6

  # Local override re-enables false base
  cat <<'\''EOF_Y3'\'' > "$WORKSPACE_LOCAL_YAML"
plugins:
  claude: true
EOF_Y3
  yaml_plugin_enabled claude || exit 7
' _ "$DIR" "$_y2_ws" || { fail "YAML plugin boolean/inline/sequence parsing failed ($?)"; exit 1; }

# 2. _yaml_section_remove removes scalar, sequence, inline, and 4-space blocks cleanly
sh -c '
  . "$1/lib/core.sh"
  . "$1/lib/yaml.sh"
  NEXUS_DIR="$2"; RNEX_ROOT="$2"
  WORKSPACE_YAML="$2/rnex.yaml"; WORKSPACE_LOCAL_YAML="$2/.local.rnex.yaml"
  cat <<'\''EOF_YREM'\'' > "$WORKSPACE_YAML"
plugins:
    claude: true
    codex: false
    - copilot
    gemini:
        enabled: true
        deep:
            nested: 1
    windsurf: { enabled: true }
EOF_YREM
  yaml_disable_plugin claude
  yaml_disable_plugin copilot
  yaml_disable_plugin gemini
  ! grep -q "claude" "$WORKSPACE_YAML" || exit 1
  ! grep -q "copilot" "$WORKSPACE_YAML" || exit 2
  ! grep -q "gemini" "$WORKSPACE_YAML" || exit 3
  ! grep -q "nested:" "$WORKSPACE_YAML" || exit 4
  grep -q "codex: false" "$WORKSPACE_YAML" || exit 5
  grep -q "windsurf:" "$WORKSPACE_YAML" || exit 6
' _ "$DIR" "$_y2_ws" || { fail "YAML section remove failed ($?)"; exit 1; }

# 3. yaml_enable_plugin on plugins: {}/[]/null avoids duplicate plugins: section & preserves 0600 permissions
sh -c '
  . "$1/lib/core.sh"
  . "$1/lib/yaml.sh"
  NEXUS_DIR="$2"; RNEX_ROOT="$2"
  WORKSPACE_YAML="$2/rnex.yaml"; WORKSPACE_LOCAL_YAML="$2/.local.rnex.yaml"
  for _hdr in "plugins: {}" "plugins: []" "plugins: null"; do
    printf "reposDir: repos\n%s\n" "$_hdr" > "$WORKSPACE_YAML"
    chmod 0600 "$WORKSPACE_YAML"
    yaml_enable_plugin custom-a "$WORKSPACE_YAML" || exit 10
    _cnt="$(grep -c "^plugins:" "$WORKSPACE_YAML")"
    [ "$_cnt" -eq 1 ] || exit 11
    yaml_has_plugin custom-a || exit 12
    _m="$(_rnex_file_mode_octal "$WORKSPACE_YAML")"
    [ "$_m" = "0600" ] || exit 13
  done
' _ "$DIR" "$_y2_ws" || { fail "yaml_enable_plugin edge/permission test failed ($?)"; exit 1; }

# 4. yaml_add_repo handles repos: null / [] / {} / ~ / missing repos: without silent drop
sh -c '
  . "$1/lib/core.sh"
  . "$1/lib/yaml.sh"
  NEXUS_DIR="$2"; RNEX_ROOT="$2"
  WORKSPACE_YAML="$2/rnex.yaml"; WORKSPACE_LOCAL_YAML="$2/.local.rnex.yaml"
  for _rhdr in "repos: null" "repos: ~" "repos: []" "repos: {}" "# no repos section"; do
    printf "plugins: {}\n%s\n" "$_rhdr" > "$WORKSPACE_YAML"
    chmod 0600 "$WORKSPACE_YAML"
    yaml_add_repo app1 "https://example.com/a.git" "true" "false" "main" || exit 20
    yaml_has_repo app1 || exit 21
    [ "$(yaml_get app1 url)" = "https://example.com/a.git" ] || exit 22
    [ "$(_rnex_file_mode_octal "$WORKSPACE_YAML")" = "0600" ] || exit 23
  done
' _ "$DIR" "$_y2_ws" || { fail "yaml_add_repo null/[]/missing test failed ($?)"; exit 1; }

# 5. yaml_get_plugin_list respects explicit empty [] without falling back to lower file/defaults
sh -c '
  . "$1/lib/core.sh"
  . "$1/lib/yaml.sh"
  NEXUS_DIR="$2"; RNEX_ROOT="$2"
  WORKSPACE_YAML="$2/rnex.yaml"; WORKSPACE_LOCAL_YAML="$2/.local.rnex.yaml"
  cat <<'\''EOF_YLIST_MAIN'\'' > "$WORKSPACE_YAML"
plugins:
  demo:
    sources:
      - docs
EOF_YLIST_MAIN
  cat <<'\''EOF_YLIST_LOC'\'' > "$WORKSPACE_LOCAL_YAML"
plugins:
  demo:
    sources: []
EOF_YLIST_LOC
  _out="$(yaml_get_plugin_list demo sources)" || exit 30
  [ -z "$_out" ] || exit 31
' _ "$DIR" "$_y2_ws" || { fail "yaml_get_plugin_list explicit [] override failed ($?)"; exit 1; }

# 6. Quote-aware inline arrays & '#' preservation across rnexHooks, git.hooks, git.ignore, and lists
sh -c '
  . "$1/lib/core.sh"
  . "$1/lib/yaml.sh"
  NEXUS_DIR="$2"; RNEX_ROOT="$2"
  WORKSPACE_YAML="$2/rnex.yaml"; WORKSPACE_LOCAL_YAML="$2/.local.rnex.yaml"
  rm -f "$WORKSPACE_LOCAL_YAML"
  cat <<'\''EOF_YQUOTE'\'' > "$WORKSPACE_YAML"
git:
  ignore: ["./a,b", "keep # hash"]
  hooks:
    pre-commit: ["./scripts/lint.sh \"a, b\" # tag", "echo '\''x, y # z'\''"]
rnexHooks:
  afterSync: ["echo \"one, two\" # ok", "./bin/run.sh a,b"]
plugins:
  demo:
    sources: ["docs/a, b.md", "docs/x # y.md"]
EOF_YQUOTE
  _gi="$(yaml_get_git_ignore)"
  printf "%s\n" "$_gi" | grep -Fxq "a,b" || exit 40
  printf "%s\n" "$_gi" | grep -Fxq "keep # hash" || exit 41
  _gh="$(yaml_get_git_hook_commands pre-commit)"
  printf "%s\n" "$_gh" | grep -Fxq "./scripts/lint.sh \"a, b\" # tag" || exit 42
  printf "%s\n" "$_gh" | grep -Fxq "echo '\''x, y # z'\''" || exit 43
  _rh="$(rnex_yaml_get_rnex_hooks "$2" afterSync)"
  printf "%s\n" "$_rh" | grep -Fxq "echo \"one, two\" # ok" || exit 44
  printf "%s\n" "$_rh" | grep -Fxq "./bin/run.sh a,b" || exit 45
  _pl="$(yaml_get_plugin_list demo sources)"
  printf "%s\n" "$_pl" | grep -Fxq "docs/a, b.md" || exit 46
  printf "%s\n" "$_pl" | grep -Fxq "docs/x # y.md" || exit 47
' _ "$DIR" "$_y2_ws" || { fail "Quote-aware inline array / # preservation failed ($?)"; exit 1; }

# 7. Concurrent yaml_set_local & yaml_add_repo preserve every write under manifest.lock
sh -c '
  . "$1/lib/core.sh"
  . "$1/lib/yaml.sh"
  NEXUS_DIR="$2"; RNEX_ROOT="$2"
  WORKSPACE_YAML="$2/rnex.yaml"; WORKSPACE_LOCAL_YAML="$2/.local.rnex.yaml"
  printf "plugins: {}\nrepos: {}\n" > "$WORKSPACE_YAML"
  rm -f "$WORKSPACE_LOCAL_YAML"
  for _i in 1 2 3 4 5 6; do
    ( yaml_set_local "r${_i}" "enabled" "false" ) &
  done
  wait
  for _i in 1 2 3 4 5 6; do
    ! yaml_repo_enabled "r${_i}" || exit 50
  done
' _ "$DIR" "$_y2_ws" || { fail "Concurrent YAML manifest locking lost updates ($?)"; exit 1; }

# 8. UTF-8 preservation & \uXXXX decoding in rnex_yaml_block_to_json / seq_records
sh -c '
  . "$1/lib/core.sh"
  . "$1/lib/yaml.sh"
  _rec="$(rnex_yaml_seq_block_to_records name <<'\''EOF_U'\''
- name: "Café \u3042"
EOF_U
)" || exit 60
  printf "%s\n" "$_rec" | grep -qF "Café あ" || exit 61
' _ "$DIR" || { fail "UTF-8 / \\uXXXX decoding test failed ($?)"; exit 1; }

# 9. Zero hardcoded plugin identifiers in lib/yaml.sh
if grep -En '(vscode|codeWorkspace|claude|cursor|windsurf|codex|gemini|copilot|llm-wiki)' "$DIR/lib/yaml.sh" >/dev/null 2>&1; then
  fail "Hardcoded plugin identifier found in lib/yaml.sh"; exit 1
fi
pass

# --------------------------------------------------------------------------
run_test "Phase 4 repo & plugin invariants: dirty remove guard, worktree list/status, URL credential redaction, and aliased plugin keys"
_p4_rw="$TEST_TMP/phase4-repo-ws"
rm -rf "$_p4_rw"
mkdir -p "$_p4_rw"
(cd "$_p4_rw" && "$CLI" init -y >/dev/null)

_p4_src="$TEST_TMP/p4-src-repo"
mkdir -p "$_p4_src"
git -C "$_p4_src" init -q
git -C "$_p4_src" config user.email "t@example.com"
git -C "$_p4_src" config user.name "Test"
printf 'hello\n' > "$_p4_src/README.md"
git -C "$_p4_src" add README.md && git -C "$_p4_src" commit -q -m "init"
git -C "$_p4_src" branch p4-wt

# 1. R8: repo remove refuses when repo has uncommitted edits unless --force is passed
(cd "$_p4_rw" && "$CLI" repo add "$_p4_src" --name dirty-app >/dev/null)
printf 'uncommitted\n' > "$_p4_rw/repos/dirty-app/dirty.txt"
set +e
(cd "$_p4_rw" && "$CLI" repo remove dirty-app -y >/dev/null 2>&1)
_p4_rem_rc=$?
set -e
if [ "$_p4_rem_rc" -eq 0 ] || [ ! -f "$_p4_rw/repos/dirty-app/dirty.txt" ] || ! grep -q "dirty-app:" "$_p4_rw/rnex.yaml"; then
  fail "R8: rnex repo remove deleted dirty repo or config without --force"; exit 1
fi
(cd "$_p4_rw" && "$CLI" repo remove dirty-app -y --force >/dev/null)
[ ! -d "$_p4_rw/repos/dirty-app" ] || { fail "R8: rnex repo remove --force failed to remove dirty repo"; exit 1; }

# 2. R8: Linked git worktree (.git file) recognized by rnex list, rnex status, and rnex repo status
git -C "$_p4_src" worktree add -q "$_p4_rw/repos/wt-app" p4-wt
cat <<'EOF_P4_WT' > "$_p4_rw/rnex.yaml"
repos:
  wt-app:
    url: "https://alice:top_secret_token_99@example.invalid/org/wt-app.git"
    branch: p4-wt
plugins:
EOF_P4_WT
(cd "$_p4_rw" && "$CLI" sync -y --quiet)
_p4_list="$(cd "$_p4_rw" && "$CLI" list 2>&1)"
_p4_stat="$(cd "$_p4_rw" && "$CLI" status 2>&1)"
_p4_rstat="$(cd "$_p4_rw" && "$CLI" repo status wt-app 2>&1)"
if ! echo "$_p4_list" | grep -q "wt-app" || ! echo "$_p4_list" | grep -q "cloned" || ! echo "$_p4_list" | grep -q "p4-wt"; then
  fail "R8: rnex list did not recognize linked git worktree: $_p4_list"; exit 1
fi
echo "$_p4_stat" | grep -q "p4-wt" || { fail "R8: rnex status did not display worktree branch: $_p4_stat"; exit 1; }
echo "$_p4_rstat" | grep -q "Active Branch: p4-wt" || { fail "R8: rnex repo status did not display worktree branch: $_p4_rstat"; exit 1; }

# 3. R13: Credential redaction in list, status, and repo status
if echo "$_p4_list $_p4_stat $_p4_rstat" | grep -q "top_secret_token_99"; then
  fail "R13: Secret token leaked in rnex list/status/repo status"; exit 1
fi

# 4. M2: Aliased plugin key preserved across disable and enable
mkdir -p "$_p4_rw/ext/orig-plug"
cat <<'EOF_P4_ALIAS' > "$_p4_rw/ext/orig-plug/plugin.yaml"
name: orig-plug
version: 1.0.0
description: Aliased test plugin
EOF_P4_ALIAS
cat <<'EOF_P4_AYML' > "$_p4_rw/rnex.yaml"
plugins:
  my-alias:
    enabled: false
    path: ./ext/orig-plug
repos:
EOF_P4_AYML
(cd "$_p4_rw" && "$CLI" plugin enable my-alias >/dev/null)
if ! grep -q "^  my-alias:" "$_p4_rw/rnex.yaml" || grep -q "^  orig-plug:" "$_p4_rw/rnex.yaml"; then
  fail "M2: rnex plugin enable corrupted alias key with manifest name"; exit 1
fi
(cd "$_p4_rw" && "$CLI" plugin disable my-alias >/dev/null)
! grep -q "enabled: true" "$_p4_rw/rnex.yaml" && [ ! -d "$_p4_rw/.rnex/plugins/my-alias" ] || {
  fail "M2: rnex plugin disable failed to clean aliased plugin"; exit 1
}
pass

if [ "${_STANDALONE_RUN:-0}" -eq 1 ]; then
  report_results
fi
