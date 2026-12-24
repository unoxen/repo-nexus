#!/bin/sh
# shellcheck shell=sh
# ============================================================================
# tests/suites/04_git_hooks.sh — Automated Git Hooks Lifecycle Tests (Tests 28-31)
# ============================================================================
set -e

[ -n "$DIR" ] && [ -f "$DIR/rnex" ] || DIR="$(cd "$(dirname "$0")/../.." && pwd)"
. "$DIR/tests/test_helper.sh"

# --------------------------------------------------------------------------
run_test "Git hooks configuration, wrapper installation, status, and command execution"
TEST_HOOKS_WS="$TEST_TMP/hooks-workspace"
mkdir -p "$TEST_HOOKS_WS"
cp "$CLI" "$TEST_HOOKS_WS/rnex"
chmod +x "$TEST_HOOKS_WS/rnex"
link_dir_contents "$DIR/lib" "$TEST_HOOKS_WS/lib"
link_dir_contents "$DIR/plugins" "$TEST_HOOKS_WS/plugins"
link_dir_contents "$DIR/skills" "$TEST_HOOKS_WS/skills"
cp "$DIR/package.json" "$TEST_HOOKS_WS/package.json"
git -C "$TEST_HOOKS_WS" init -q

# Initialize workspace
(cd "$TEST_HOOKS_WS" && ./rnex init -y >/dev/null)
grep -q "git:" "$TEST_HOOKS_WS/rnex.yaml" || { fail "init -y did not record git: in rnex.yaml"; exit 1; }
grep -q "rnexHooks:" "$TEST_HOOKS_WS/rnex.yaml" || { fail "init -y did not record rnexHooks: in rnex.yaml"; exit 1; }
grep -q "afterSync:" "$TEST_HOOKS_WS/rnex.yaml" || { fail "init -y did not record rnexHooks.afterSync in rnex.yaml"; exit 1; }
grep -q "post-merge:" "$TEST_HOOKS_WS/rnex.yaml" || { fail "init -y did not record git.hooks.post-merge in rnex.yaml"; exit 1; }
! grep -q "git_hooks:" "$TEST_HOOKS_WS/rnex.yaml" || { fail "legacy git_hooks was written to rnex.yaml"; exit 1; }
! grep -q "rnex-hooks:" "$TEST_HOOKS_WS/rnex.yaml" || { fail "legacy rnex-hooks was written to rnex.yaml"; exit 1; }

# Wrappers in .git/hooks must be installed and executable
[ -x "$TEST_HOOKS_WS/.git/hooks/post-merge" ] || { fail "post-merge hook missing or not executable in .git/hooks"; exit 1; }
[ -x "$TEST_HOOKS_WS/.git/hooks/post-commit" ] || { fail "post-commit hook missing or not executable in .git/hooks"; exit 1; }
[ -x "$TEST_HOOKS_WS/.git/hooks/pre-commit" ] || { fail "pre-commit hook missing or not executable in .git/hooks"; exit 1; }
[ -x "$TEST_HOOKS_WS/.git/hooks/pre-push" ] || { fail "pre-push hook missing or not executable in .git/hooks"; exit 1; }

# Verify status reports active git hooks
_h_status="$(cd "$TEST_HOOKS_WS" && ./rnex status 2>&1)"
echo "$_h_status" | grep -q "Git Hooks:[ ]*active" || { fail "hooks status did not report active hooks"; exit 1; }
echo "$_h_status" | grep -q "Git Ignore:" || { fail "status did not report git ignore"; exit 1; }

# Verify deleted public rnex hooks command fails with unknown command
! (cd "$TEST_HOOKS_WS" && ./rnex hooks >/dev/null 2>&1) || { fail "rnex hooks succeeded but should be removed"; exit 1; }

# Test hooks run via _hook post-merge quietly
(cd "$TEST_HOOKS_WS" && ./rnex _hook post-merge >/dev/null)

# Test blocking hook execution on failure
cat <<'EOF' > "$TEST_HOOKS_WS/rnex.yaml"
git:
  hooks:
    pre-commit:
      - "exit 42"
repos:
plugins:
EOF
_exit_code=0
(cd "$TEST_HOOKS_WS" && ./rnex _hook pre-commit >/dev/null 2>&1) || _exit_code=$?
[ "$_exit_code" -eq 42 ] || { fail "pre-commit hook did not exit with code 42 (got: $_exit_code)"; exit 1; }
pass

# --------------------------------------------------------------------------
run_test "Init with --no-hooks disables hook commands"
TEST_INIT_HOOKS="$TEST_TMP/init-hooks-ws"
mkdir -p "$TEST_INIT_HOOKS"
cp "$CLI" "$TEST_INIT_HOOKS/rnex"
chmod +x "$TEST_INIT_HOOKS/rnex"
link_dir_contents "$DIR/lib" "$TEST_INIT_HOOKS/lib"
link_dir_contents "$DIR/plugins" "$TEST_INIT_HOOKS/plugins"
link_dir_contents "$DIR/skills" "$TEST_INIT_HOOKS/skills"
cp "$DIR/package.json" "$TEST_INIT_HOOKS/package.json"
git -C "$TEST_INIT_HOOKS" init -q

"$TEST_INIT_HOOKS/rnex" init -y --no-hooks "$TEST_INIT_HOOKS" >/dev/null
grep -q "post-merge:[ ]*\[\]" "$TEST_INIT_HOOKS/rnex.yaml" || { fail "init --no-hooks did not record post-merge: [] in rnex.yaml"; exit 1; }
[ -x "$TEST_INIT_HOOKS/.git/hooks/post-merge" ] || { fail "init -y did not create hook wrappers in .git/hooks"; exit 1; }
pass

# --------------------------------------------------------------------------
run_test "Two-level git.hooks configuration (.local.rnex.yaml) and override priority"
TEST_LOCAL_HOOKS="$TEST_TMP/local-hooks-ws"
mkdir -p "$TEST_LOCAL_HOOKS"
cp "$CLI" "$TEST_LOCAL_HOOKS/rnex"
chmod +x "$TEST_LOCAL_HOOKS/rnex"
link_dir_contents "$DIR/lib" "$TEST_LOCAL_HOOKS/lib"
link_dir_contents "$DIR/plugins" "$TEST_LOCAL_HOOKS/plugins"
link_dir_contents "$DIR/skills" "$TEST_LOCAL_HOOKS/skills"
cp "$DIR/package.json" "$TEST_LOCAL_HOOKS/package.json"
git -C "$TEST_LOCAL_HOOKS" init -q

"$TEST_LOCAL_HOOKS/rnex" init -y "$TEST_LOCAL_HOOKS" >/dev/null

# Configure a failing pre-commit in rnex.yaml
cat <<'EOF' > "$TEST_LOCAL_HOOKS/rnex.yaml"
git:
  hooks:
    pre-commit:
      - "exit 42"
    post-merge:
      - "echo 'BASE_HOOK' > base_marker"
repos:
plugins:
EOF

# Override pre-commit in .local.rnex.yaml to empty list [] (should override failure)
cat <<'EOF' > "$TEST_LOCAL_HOOKS/.local.rnex.yaml"
git:
  hooks:
    pre-commit: []
    post-merge:
      - "echo 'LOCAL_HOOK_RAN' > local_marker"
EOF

# Pre-commit should succeed because .local.rnex.yaml overrides to empty []
(cd "$TEST_LOCAL_HOOKS" && ./rnex _hook pre-commit >/dev/null)

# Post-merge should execute local hook
(cd "$TEST_LOCAL_HOOKS" && ./rnex _hook post-merge >/dev/null)
[ -f "$TEST_LOCAL_HOOKS/local_marker" ] || { fail "local hook did not create local_marker"; exit 1; }
grep -q "LOCAL_HOOK_RAN" "$TEST_LOCAL_HOOKS/local_marker" || { fail "local_marker did not contain LOCAL_HOOK_RAN"; exit 1; }
pass

# --------------------------------------------------------------------------
run_test "Git hooks: custom wrapper preservation, self-rewrite avoidance, and scripts/githooks chaining"
TEST_WRAPPER_WS="$TEST_TMP/wrapper-hooks-ws"
mkdir -p "$TEST_WRAPPER_WS"
cp "$CLI" "$TEST_WRAPPER_WS/rnex"
chmod +x "$TEST_WRAPPER_WS/rnex"
link_dir_contents "$DIR/lib" "$TEST_WRAPPER_WS/lib"
link_dir_contents "$DIR/plugins" "$TEST_WRAPPER_WS/plugins"
link_dir_contents "$DIR/skills" "$TEST_WRAPPER_WS/skills"
cp "$DIR/package.json" "$TEST_WRAPPER_WS/package.json"
git -C "$TEST_WRAPPER_WS" init -q

"$TEST_WRAPPER_WS/rnex" init -y "$TEST_WRAPPER_WS" >/dev/null

# 1. Custom wrapper in .git/hooks/post-commit must not be overwritten
cat <<'WRAPPER_EOF' > "$TEST_WRAPPER_WS/.git/hooks/post-commit"
#!/bin/sh
# Custom tested team wrapper (not managed by rnex)
echo "CUSTOM_WRAPPER_ACTIVE"
WRAPPER_EOF
chmod +x "$TEST_WRAPPER_WS/.git/hooks/post-commit"

# Run sync to ensure custom wrapper is preserved
(cd "$TEST_WRAPPER_WS" && ./rnex sync --quiet >/dev/null)
grep -q "CUSTOM_WRAPPER_ACTIVE" "$TEST_WRAPPER_WS/.git/hooks/post-commit" || { fail "rnex sync overwrote custom wrapper in .git/hooks/post-commit"; exit 1; }

# 2. Existing scripts/githooks chaining
mkdir -p "$TEST_WRAPPER_WS/scripts/githooks"
cat <<GITHOOKS_EOF > "$TEST_WRAPPER_WS/scripts/githooks/pre-commit"
#!/bin/sh
echo "CHAINED_SCRIPTS_GITHOOKS_PRE_COMMIT" > "$TEST_WRAPPER_WS/githooks_marker"
GITHOOKS_EOF
chmod +x "$TEST_WRAPPER_WS/scripts/githooks/pre-commit"

(cd "$TEST_WRAPPER_WS" && ./rnex _hook pre-commit >/dev/null)
[ -f "$TEST_WRAPPER_WS/githooks_marker" ] || { fail "rnex _hook pre-commit did not chain to scripts/githooks/pre-commit"; exit 1; }
grep -q "CHAINED_SCRIPTS_GITHOOKS_PRE_COMMIT" "$TEST_WRAPPER_WS/githooks_marker" || { fail "Chained scripts/githooks/pre-commit did not execute properly"; exit 1; }

# 3. Avoidance of self-rewrite during hooks run post-merge
# shellcheck disable=SC2012
_inode_before="$(ls -i "$TEST_WRAPPER_WS/.git/hooks/post-merge" | awk '{print $1}')"
(cd "$TEST_WRAPPER_WS" && ./rnex _hook post-merge >/dev/null)
# shellcheck disable=SC2012
_inode_after="$(ls -i "$TEST_WRAPPER_WS/.git/hooks/post-merge" | awk '{print $1}')"
[ "$_inode_before" = "$_inode_after" ] || { fail "post-merge hook was rewritten/replaced during hook execution (self-rewrite bug)"; exit 1; }
pass

# --------------------------------------------------------------------------
run_test "rnexHooks lifecycle command execution across workspace events"
TEST_RNEX_HOOKS_WS="$TEST_TMP/rnex-hooks-lifecycle-ws"
mkdir -p "$TEST_RNEX_HOOKS_WS"
cp "$CLI" "$TEST_RNEX_HOOKS_WS/rnex"
chmod +x "$TEST_RNEX_HOOKS_WS/rnex"
link_dir_contents "$DIR/lib" "$TEST_RNEX_HOOKS_WS/lib"
link_dir_contents "$DIR/plugins" "$TEST_RNEX_HOOKS_WS/plugins"
link_dir_contents "$DIR/skills" "$TEST_RNEX_HOOKS_WS/skills"
cp "$DIR/package.json" "$TEST_RNEX_HOOKS_WS/package.json"
git -C "$TEST_RNEX_HOOKS_WS" init -q

"$TEST_RNEX_HOOKS_WS/rnex" init -y "$TEST_RNEX_HOOKS_WS" >/dev/null

# Create a local dummy bare repo to use for cloning
TEST_DUMMY_REMOTE="$TEST_TMP/dummy-remote-repo.git"
mkdir -p "$TEST_TMP/dummy-src"
git -C "$TEST_TMP/dummy-src" init -q
git -C "$TEST_TMP/dummy-src" symbolic-ref HEAD refs/heads/master
git -C "$TEST_TMP/dummy-src" config user.email "test@example.com"
git -C "$TEST_TMP/dummy-src" config user.name "Test"
echo "# Dummy" > "$TEST_TMP/dummy-src/README.md"
git -C "$TEST_TMP/dummy-src" add .
git -C "$TEST_TMP/dummy-src" commit -q -m "initial"
git clone --bare -q "$TEST_TMP/dummy-src" "$TEST_DUMMY_REMOTE"

cat <<'HOOKS_YAML' > "$TEST_RNEX_HOOKS_WS/rnex.yaml"
git:
  hooks:
    post-merge: []
rnexHooks:
  beforeSync:
    - "echo 'BEFORE_SYNC' >> hook_log"
  afterSync:
    - "echo \"AFTER_SYNC:$RNEX_HOOK_EVENT\" >> hook_log"
  beforeRepoAdd:
    - "echo 'BEFORE_REPO_ADD' >> hook_log"
  afterRepoAdd:
    - "echo 'AFTER_REPO_ADD' >> hook_log"
  beforeRepoSet:
    - "echo 'BEFORE_REPO_SET' >> hook_log"
  afterRepoSet:
    - "echo 'AFTER_REPO_SET' >> hook_log"
  beforeClone:
    - "echo 'BEFORE_CLONE' >> hook_log"
  afterClone:
    - "echo 'AFTER_CLONE' >> hook_log"
  beforeExec:
    - "echo 'BEFORE_EXEC' >> hook_log"
  afterExec:
    - "echo 'AFTER_EXEC' >> hook_log"
  beforeRepoRemove:
    - "echo 'BEFORE_REPO_REMOVE' >> hook_log"
  afterRepoRemove:
    - "echo 'AFTER_REPO_REMOVE' >> hook_log"
  beforePluginEnable:
    - "echo 'BEFORE_PLUGIN_ENABLE' >> hook_log"
  afterPluginEnable:
    - "echo 'AFTER_PLUGIN_ENABLE' >> hook_log"
  beforePluginDisable:
    - "echo 'BEFORE_PLUGIN_DISABLE' >> hook_log"
  afterPluginDisable:
    - "echo 'AFTER_PLUGIN_DISABLE' >> hook_log"
repos:
plugins:
HOOKS_YAML

rm -f "$TEST_RNEX_HOOKS_WS/hook_log"

# 1. Sync
(cd "$TEST_RNEX_HOOKS_WS" && ./rnex sync --quiet)
grep -q "BEFORE_SYNC" "$TEST_RNEX_HOOKS_WS/hook_log" || { fail "beforeSync hook did not execute"; exit 1; }
grep -q "AFTER_SYNC:afterSync" "$TEST_RNEX_HOOKS_WS/hook_log" || { fail "afterSync hook or RNEX_HOOK_EVENT=afterSync did not execute"; exit 1; }

# 2. Repo add
(cd "$TEST_RNEX_HOOKS_WS" && ./rnex repo add "$TEST_DUMMY_REMOTE" --name dummy --branch master >/dev/null)
grep -q "BEFORE_REPO_ADD" "$TEST_RNEX_HOOKS_WS/hook_log" || { fail "before_repo_add hook did not execute"; exit 1; }
grep -q "AFTER_REPO_ADD" "$TEST_RNEX_HOOKS_WS/hook_log" || { fail "after_repo_add hook did not execute"; exit 1; }

# 3. Repo set
(cd "$TEST_RNEX_HOOKS_WS" && ./rnex repo set dummy --disable >/dev/null)
grep -q "BEFORE_REPO_SET" "$TEST_RNEX_HOOKS_WS/hook_log" || { fail "before_repo_set hook did not execute"; exit 1; }
grep -q "AFTER_REPO_SET" "$TEST_RNEX_HOOKS_WS/hook_log" || { fail "after_repo_set hook did not execute"; exit 1; }

# 4. Repo clone
(cd "$TEST_RNEX_HOOKS_WS" && ./rnex repo clone dummy >/dev/null)
grep -q "BEFORE_CLONE" "$TEST_RNEX_HOOKS_WS/hook_log" || { fail "before_clone hook did not execute"; exit 1; }
grep -q "AFTER_CLONE" "$TEST_RNEX_HOOKS_WS/hook_log" || { fail "after_clone hook did not execute"; exit 1; }

# 5. Repo exec
(cd "$TEST_RNEX_HOOKS_WS" && ./rnex repo exec dummy echo hi >/dev/null)
grep -q "BEFORE_EXEC" "$TEST_RNEX_HOOKS_WS/hook_log" || { fail "before_exec hook did not execute"; exit 1; }
grep -q "AFTER_EXEC" "$TEST_RNEX_HOOKS_WS/hook_log" || { fail "after_exec hook did not execute"; exit 1; }

# 6. Plugin enable
mkdir -p "$TEST_RNEX_HOOKS_WS/plugins/dummy-plugin"
cat <<'EOF_DUMMY_PL' > "$TEST_RNEX_HOOKS_WS/plugins/dummy-plugin/plugin.yaml"
name: dummy-plugin
version: 1.0.0
description: Synthetic plugin for hook testing
EOF_DUMMY_PL
(cd "$TEST_RNEX_HOOKS_WS" && ./rnex plugin enable dummy-plugin >/dev/null)
grep -q "BEFORE_PLUGIN_ENABLE" "$TEST_RNEX_HOOKS_WS/hook_log" || { fail "before_plugin_enable hook did not execute"; exit 1; }
grep -q "AFTER_PLUGIN_ENABLE" "$TEST_RNEX_HOOKS_WS/hook_log" || { fail "after_plugin_enable hook did not execute"; exit 1; }

# 7. Plugin disable
(cd "$TEST_RNEX_HOOKS_WS" && ./rnex plugin disable dummy-plugin >/dev/null)
grep -q "BEFORE_PLUGIN_DISABLE" "$TEST_RNEX_HOOKS_WS/hook_log" || { fail "before_plugin_disable hook did not execute"; exit 1; }
grep -q "AFTER_PLUGIN_DISABLE" "$TEST_RNEX_HOOKS_WS/hook_log" || { fail "after_plugin_disable hook did not execute"; exit 1; }

# 8. Repo remove
(cd "$TEST_RNEX_HOOKS_WS" && ./rnex repo remove dummy -y >/dev/null)
grep -q "BEFORE_REPO_REMOVE" "$TEST_RNEX_HOOKS_WS/hook_log" || { fail "before_repo_remove hook did not execute"; exit 1; }
grep -q "AFTER_REPO_REMOVE" "$TEST_RNEX_HOOKS_WS/hook_log" || { fail "after_repo_remove hook did not execute"; exit 1; }
pass

# --------------------------------------------------------------------------
run_test "Two-level rnexHooks config (.local.rnex.yaml priority & camelCase overrides)"
TEST_RNEX_LOCAL_WS="$TEST_TMP/rnex-hooks-local-ws"
mkdir -p "$TEST_RNEX_LOCAL_WS"
cp "$CLI" "$TEST_RNEX_LOCAL_WS/rnex"
chmod +x "$TEST_RNEX_LOCAL_WS/rnex"
link_dir_contents "$DIR/lib" "$TEST_RNEX_LOCAL_WS/lib"
link_dir_contents "$DIR/plugins" "$TEST_RNEX_LOCAL_WS/plugins"
link_dir_contents "$DIR/skills" "$TEST_RNEX_LOCAL_WS/skills"
cp "$DIR/package.json" "$TEST_RNEX_LOCAL_WS/package.json"
git -C "$TEST_RNEX_LOCAL_WS" init -q

"$TEST_RNEX_LOCAL_WS/rnex" init -y "$TEST_RNEX_LOCAL_WS" >/dev/null

cat <<'BASE_YAML' > "$TEST_RNEX_LOCAL_WS/rnex.yaml"
git:
  hooks:
    post-merge: []
rnexHooks:
  beforeSync:
    - "exit 42"
  afterSync:
    - "echo 'BASE_HOOK' > override_test_marker"
repos:
plugins:
BASE_YAML

cat <<'LOCAL_YAML' > "$TEST_RNEX_LOCAL_WS/.local.rnex.yaml"
rnexHooks:
  beforeSync: []
  afterSync:
    - "echo 'LOCAL_OVERRIDE_RAN' > override_test_marker"
LOCAL_YAML

# beforeSync was exit 42 in rnex.yaml, but .local.rnex.yaml overrides beforeSync to []
(cd "$TEST_RNEX_LOCAL_WS" && ./rnex sync --quiet)
[ -f "$TEST_RNEX_LOCAL_WS/override_test_marker" ] || { fail "override_test_marker was not created"; exit 1; }
grep -q "LOCAL_OVERRIDE_RAN" "$TEST_RNEX_LOCAL_WS/override_test_marker" || { fail "local override did not execute or did not override rnex.yaml"; exit 1; }
pass

# --------------------------------------------------------------------------
run_test "Blocking before* hook failure aborts action with exit code"
TEST_RNEX_BLOCK_WS="$TEST_TMP/rnex-hooks-block-ws"
mkdir -p "$TEST_RNEX_BLOCK_WS"
cp "$CLI" "$TEST_RNEX_BLOCK_WS/rnex"
chmod +x "$TEST_RNEX_BLOCK_WS/rnex"
link_dir_contents "$DIR/lib" "$TEST_RNEX_BLOCK_WS/lib"
link_dir_contents "$DIR/plugins" "$TEST_RNEX_BLOCK_WS/plugins"
link_dir_contents "$DIR/skills" "$TEST_RNEX_BLOCK_WS/skills"
cp "$DIR/package.json" "$TEST_RNEX_BLOCK_WS/package.json"
git -C "$TEST_RNEX_BLOCK_WS" init -q

"$TEST_RNEX_BLOCK_WS/rnex" init -y "$TEST_RNEX_BLOCK_WS" >/dev/null

cat <<'BLOCK_YAML' > "$TEST_RNEX_BLOCK_WS/rnex.yaml"
git:
  hooks:
    post-merge: []
rnexHooks:
  beforeSync:
    - "exit 37"
repos:
plugins:
BLOCK_YAML

_block_rc=0
(cd "$TEST_RNEX_BLOCK_WS" && ./rnex sync --quiet >/dev/null 2>&1) || _block_rc=$?
[ "$_block_rc" -eq 37 ] || { fail "beforeSync hook did not block with exit code 37 (got: $_block_rc)"; exit 1; }
pass

# --------------------------------------------------------------------------
run_test "Re-entrant loop guard in rnexHooks prevents infinite recursion"
TEST_RNEX_RECURSE_WS="$TEST_TMP/rnex-hooks-recurse-ws"
mkdir -p "$TEST_RNEX_RECURSE_WS"
cp "$CLI" "$TEST_RNEX_RECURSE_WS/rnex"
chmod +x "$TEST_RNEX_RECURSE_WS/rnex"
link_dir_contents "$DIR/lib" "$TEST_RNEX_RECURSE_WS/lib"
link_dir_contents "$DIR/plugins" "$TEST_RNEX_RECURSE_WS/plugins"
link_dir_contents "$DIR/skills" "$TEST_RNEX_RECURSE_WS/skills"
cp "$DIR/package.json" "$TEST_RNEX_RECURSE_WS/package.json"
git -C "$TEST_RNEX_RECURSE_WS" init -q

"$TEST_RNEX_RECURSE_WS/rnex" init -y "$TEST_RNEX_RECURSE_WS" >/dev/null

cat <<'RECURSE_YAML' > "$TEST_RNEX_RECURSE_WS/rnex.yaml"
git:
  hooks:
    post-merge: []
rnexHooks:
  afterSync:
    - "echo 'REENTRANT_RUN' >> reentrant_log"
    - "./rnex sync --quiet"
repos:
plugins:
RECURSE_YAML

rm -f "$TEST_RNEX_RECURSE_WS/reentrant_log"
(cd "$TEST_RNEX_RECURSE_WS" && ./rnex sync --quiet)
[ -f "$TEST_RNEX_RECURSE_WS/reentrant_log" ] || { fail "reentrant_log was not created"; exit 1; }
_run_count="$(wc -l < "$TEST_RNEX_RECURSE_WS/reentrant_log" | tr -d ' ')"
[ "$_run_count" -eq 1 ] || { fail "reentrant hook executed $_run_count times instead of exactly 1"; exit 1; }
pass

# --------------------------------------------------------------------------
run_test "Missing wrappers warning in rnex status resolved deterministically by rnex sync"
TEST_SYNC_HOOKS_WS="$TEST_TMP/sync-hooks-resolution-ws"
mkdir -p "$TEST_SYNC_HOOKS_WS"
cp "$CLI" "$TEST_SYNC_HOOKS_WS/rnex"
chmod +x "$TEST_SYNC_HOOKS_WS/rnex"
link_dir_contents "$DIR/lib" "$TEST_SYNC_HOOKS_WS/lib"
link_dir_contents "$DIR/plugins" "$TEST_SYNC_HOOKS_WS/plugins"
link_dir_contents "$DIR/skills" "$TEST_SYNC_HOOKS_WS/skills"
cp "$DIR/package.json" "$TEST_SYNC_HOOKS_WS/package.json"
git -C "$TEST_SYNC_HOOKS_WS" init -q

"$TEST_SYNC_HOOKS_WS/rnex" init -y "$TEST_SYNC_HOOKS_WS" >/dev/null

cat <<'SYNC_YAML' > "$TEST_SYNC_HOOKS_WS/rnex.yaml"
git:
  hooks:
    pre-commit:
      - "echo 'sync-check' > /dev/null"
    post-merge: []
repos:
plugins:
SYNC_YAML

# Remove all installed wrappers to trigger missing wrappers condition
rm -rf "$TEST_SYNC_HOOKS_WS/.git/hooks"/*

# rnex status must detect missing wrappers and output explicit warning
_status_out="$(cd "$TEST_SYNC_HOOKS_WS" && ./rnex status 2>&1)"
echo "$_status_out" | grep -q "Git Hooks:[ ]*configured in git.hooks, but wrappers missing" || {
  fail "rnex status did not report missing wrappers warning when .git/hooks was cleared"; exit 1;
}

# Run rnex sync to reconcile and restore wrappers
(cd "$TEST_SYNC_HOOKS_WS" && ./rnex sync --quiet)

# Verify wrappers are restored and executable
[ -x "$TEST_SYNC_HOOKS_WS/.git/hooks/pre-commit" ] || { fail "pre-commit wrapper missing after rnex sync"; exit 1; }
[ -x "$TEST_SYNC_HOOKS_WS/.git/hooks/post-merge" ] || { fail "post-merge wrapper missing after rnex sync"; exit 1; }

# rnex status must now report active wrappers without warning
_status_clean="$(cd "$TEST_SYNC_HOOKS_WS" && ./rnex status 2>&1)"
echo "$_status_clean" | grep -q "Git Hooks:[ ]*active" || {
  fail "rnex status did not report active hooks after rnex sync"; exit 1;
}
! echo "$_status_clean" | grep -q "wrappers missing" || {
  fail "rnex status still reports wrappers missing after rnex sync"; exit 1;
}
pass

# --------------------------------------------------------------------------
run_test "YAML format coverage: block sequence, inline array, and .local.rnex.yaml disabling"
TEST_YAML_HOOKS_WS="$TEST_TMP/yaml-formats-hooks-ws"
mkdir -p "$TEST_YAML_HOOKS_WS"
cp "$CLI" "$TEST_YAML_HOOKS_WS/rnex"
chmod +x "$TEST_YAML_HOOKS_WS/rnex"
link_dir_contents "$DIR/lib" "$TEST_YAML_HOOKS_WS/lib"
link_dir_contents "$DIR/plugins" "$TEST_YAML_HOOKS_WS/plugins"
link_dir_contents "$DIR/skills" "$TEST_YAML_HOOKS_WS/skills"
cp "$DIR/package.json" "$TEST_YAML_HOOKS_WS/package.json"
git -C "$TEST_YAML_HOOKS_WS" init -q

"$TEST_YAML_HOOKS_WS/rnex" init -y "$TEST_YAML_HOOKS_WS" >/dev/null

# 1. Test block sequence (- pre-commit)
cat <<'SEQ_YAML' > "$TEST_YAML_HOOKS_WS/rnex.yaml"
git:
  hooks:
    - pre-commit
    - pre-push
repos:
plugins:
SEQ_YAML

rm -rf "$TEST_YAML_HOOKS_WS/.git/hooks"/*
(cd "$TEST_YAML_HOOKS_WS" && ./rnex sync --quiet)
[ -x "$TEST_YAML_HOOKS_WS/.git/hooks/pre-commit" ] || { fail "pre-commit wrapper missing from block sequence config"; exit 1; }
[ -x "$TEST_YAML_HOOKS_WS/.git/hooks/pre-push" ] || { fail "pre-push wrapper missing from block sequence config"; exit 1; }
_seq_status="$(cd "$TEST_YAML_HOOKS_WS" && ./rnex status 2>&1)"
echo "$_seq_status" | grep -q "Git Hooks:[ ]*active" || { fail "status did not report active for block sequence"; exit 1; }

# 2. Test inline array (hooks: [pre-commit, post-checkout])
cat <<'INLINE_YAML' > "$TEST_YAML_HOOKS_WS/rnex.yaml"
git:
  hooks: [pre-commit, post-checkout]
repos:
plugins:
INLINE_YAML

(cd "$TEST_YAML_HOOKS_WS" && ./rnex sync --quiet)
[ -x "$TEST_YAML_HOOKS_WS/.git/hooks/pre-commit" ] || { fail "pre-commit wrapper missing from inline array config"; exit 1; }
[ -x "$TEST_YAML_HOOKS_WS/.git/hooks/post-checkout" ] || { fail "post-checkout wrapper missing from inline array config"; exit 1; }
_inline_status="$(cd "$TEST_YAML_HOOKS_WS" && ./rnex status 2>&1)"
echo "$_inline_status" | grep -q "Git Hooks:[ ]*active" || { fail "status did not report active for inline array"; exit 1; }

# 3. Test .local.rnex.yaml explicitly disabling a hook (pre-commit: false)
cat <<'FAIL_PRECOMMIT_YAML' > "$TEST_YAML_HOOKS_WS/rnex.yaml"
git:
  hooks:
    pre-commit: ["exit 42"]
    post-checkout: ["echo POST_CHECKOUT_OK"]
repos:
plugins:
FAIL_PRECOMMIT_YAML
(cd "$TEST_YAML_HOOKS_WS" && ./rnex sync --quiet)
[ -x "$TEST_YAML_HOOKS_WS/.git/hooks/pre-commit" ] || { fail "pre-commit wrapper missing before local disable"; exit 1; }
set +e
(cd "$TEST_YAML_HOOKS_WS" && ./.git/hooks/pre-commit >/dev/null 2>&1)
_pre_fail_rc=$?
set -e
[ "$_pre_fail_rc" -eq 42 ] || { fail "Expected pre-commit hook to fail with exit 42 before local disable (got $_pre_fail_rc)"; exit 1; }

cat <<'LOCAL_DISABLE_YAML' > "$TEST_YAML_HOOKS_WS/.local.rnex.yaml"
git:
  hooks:
    pre-commit: false
LOCAL_DISABLE_YAML

(cd "$TEST_YAML_HOOKS_WS" && ./rnex sync --quiet)
[ ! -f "$TEST_YAML_HOOKS_WS/.git/hooks/pre-commit" ] || { fail "pre-commit wrapper was not removed after local pre-commit: false"; exit 1; }
[ -x "$TEST_YAML_HOOKS_WS/.git/hooks/post-checkout" ] || { fail "post-checkout wrapper was unexpectedly removed"; exit 1; }
_disable_status="$(cd "$TEST_YAML_HOOKS_WS" && ./rnex status 2>&1)"
echo "$_disable_status" | grep -q "Git Hooks:[ ]*active" || { fail "status did not report active after local disable"; exit 1; }
! echo "$_disable_status" | grep -q "wrappers missing" || { fail "status reported missing wrapper for locally disabled hook"; exit 1; }
pass

# --------------------------------------------------------------------------
run_test "Custom user hook preservation (.user), chaining, and cleanup on unconfigure"
TEST_USER_HOOKS_WS="$TEST_TMP/user-hook-ws"
mkdir -p "$TEST_USER_HOOKS_WS"
cp "$CLI" "$TEST_USER_HOOKS_WS/rnex"
chmod +x "$TEST_USER_HOOKS_WS/rnex"
link_dir_contents "$DIR/lib" "$TEST_USER_HOOKS_WS/lib"
link_dir_contents "$DIR/plugins" "$TEST_USER_HOOKS_WS/plugins"
link_dir_contents "$DIR/skills" "$TEST_USER_HOOKS_WS/skills"
cp "$DIR/package.json" "$TEST_USER_HOOKS_WS/package.json"
git -C "$TEST_USER_HOOKS_WS" init -q

"$TEST_USER_HOOKS_WS/rnex" init -y "$TEST_USER_HOOKS_WS" >/dev/null

# Create a pre-existing custom user pre-commit hook before configuring rnex
cat <<'USER_HOOK_EOF' > "$TEST_USER_HOOKS_WS/.git/hooks/pre-commit"
#!/bin/sh
echo "USER_HOOK_EXECUTED" >> hook_execution.log
USER_HOOK_EOF
chmod +x "$TEST_USER_HOOKS_WS/.git/hooks/pre-commit"

# Configure pre-commit in rnex.yaml
cat <<'CONFIG_YAML' > "$TEST_USER_HOOKS_WS/rnex.yaml"
git:
  hooks:
    pre-commit:
      - "echo 'RNEX_HOOK_EXECUTED' >> hook_execution.log"
repos:
plugins:
CONFIG_YAML

# Sync workspace: rnex sync should preserve custom hook as pre-commit.user
(cd "$TEST_USER_HOOKS_WS" && ./rnex sync --quiet)

[ -f "$TEST_USER_HOOKS_WS/.git/hooks/pre-commit.user" ] || {
  fail "custom user hook was not preserved as .git/hooks/pre-commit.user"; exit 1;
}
grep -q "USER_HOOK_EXECUTED" "$TEST_USER_HOOKS_WS/.git/hooks/pre-commit.user" || {
  fail "pre-commit.user did not contain user hook content"; exit 1;
}
grep -q "REPO-NEXUS-HOOK-WRAPPER" "$TEST_USER_HOOKS_WS/.git/hooks/pre-commit" || {
  fail ".git/hooks/pre-commit was not replaced with Repo Nexus wrapper"; exit 1;
}

# Execute hook wrapper and verify both rnex commands and user hook run
rm -f "$TEST_USER_HOOKS_WS/hook_execution.log"
(cd "$TEST_USER_HOOKS_WS" && .git/hooks/pre-commit)

[ -f "$TEST_USER_HOOKS_WS/hook_execution.log" ] || { fail "hook execution log was not created"; exit 1; }
grep -q "RNEX_HOOK_EXECUTED" "$TEST_USER_HOOKS_WS/hook_execution.log" || {
  fail "rnex hook command did not execute"; exit 1;
}
grep -q "USER_HOOK_EXECUTED" "$TEST_USER_HOOKS_WS/hook_execution.log" || {
  fail "preserved user hook was not chained/executed"; exit 1;
}

# Unconfigure pre-commit from rnex.yaml
cat <<'CLEAN_YAML' > "$TEST_USER_HOOKS_WS/rnex.yaml"
git:
  hooks:
    post-merge: []
repos:
plugins:
CLEAN_YAML

# Run rnex sync: stale pre-commit wrapper should be removed and pre-commit.user restored!
(cd "$TEST_USER_HOOKS_WS" && ./rnex sync --quiet)

[ ! -f "$TEST_USER_HOOKS_WS/.git/hooks/pre-commit.user" ] || {
  fail "pre-commit.user was not removed/restored after unconfiguring"; exit 1;
}
[ -x "$TEST_USER_HOOKS_WS/.git/hooks/pre-commit" ] || {
  fail ".git/hooks/pre-commit was not restored as executable"; exit 1;
}
grep -q "USER_HOOK_EXECUTED" "$TEST_USER_HOOKS_WS/.git/hooks/pre-commit" || {
  fail ".git/hooks/pre-commit does not contain original user hook content after restore"; exit 1;
}
! grep -q "REPO-NEXUS-HOOK-WRAPPER" "$TEST_USER_HOOKS_WS/.git/hooks/pre-commit" || {
  fail ".git/hooks/pre-commit still has wrapper marker after restore"; exit 1;
}
pass

# --------------------------------------------------------------------------
run_test "Lifecycle hooks: afterClone with bare 'rnex plugin llm-wiki ingest'"
TEST_AFTER_CLONE_WS="$TEST_TMP/after-clone-hook-ws"
mkdir -p "$TEST_AFTER_CLONE_WS"
cp "$CLI" "$TEST_AFTER_CLONE_WS/rnex"
chmod +x "$TEST_AFTER_CLONE_WS/rnex"
link_dir_contents "$DIR/lib" "$TEST_AFTER_CLONE_WS/lib"
link_dir_contents "$DIR/plugins" "$TEST_AFTER_CLONE_WS/plugins"
link_dir_contents "$DIR/skills" "$TEST_AFTER_CLONE_WS/skills"
cp "$DIR/package.json" "$TEST_AFTER_CLONE_WS/package.json"
git -C "$TEST_AFTER_CLONE_WS" init -q

"$TEST_AFTER_CLONE_WS/rnex" init -y --llm-wiki "$TEST_AFTER_CLONE_WS" >/dev/null

cat <<AFTER_CLONE_YAML > "$TEST_AFTER_CLONE_WS/rnex.yaml"
git:
  hooks:
    post-merge: []
rnexHooks:
  afterClone:
    - "rnex plugin llm-wiki ingest --quiet"
    - "echo 'AFTER_CLONE_INGEST_RAN' >> clone_hook_marker"
plugins:
  llm-wiki:
repos:
  dummy-svc:
    url: $TEST_DUMMY_REMOTE
    branch: master
AFTER_CLONE_YAML

# 1. Test rnex clone triggers after_clone with bare 'rnex' command
(cd "$TEST_AFTER_CLONE_WS" && ./rnex clone >/dev/null)
[ -f "$TEST_AFTER_CLONE_WS/clone_hook_marker" ] || { fail "after_clone did not run on rnex clone"; exit 1; }
[ -f "$TEST_AFTER_CLONE_WS/.rnex/wiki/repos-dummy-svc.md" ] || { fail "rnex plugin llm-wiki ingest did not run on after_clone"; exit 1; }
[ -f "$TEST_AFTER_CLONE_WS/.rnex/wiki/index.md" ] || { fail "wiki/index.md missing on after_clone"; exit 1; }
[ -f "$TEST_AFTER_CLONE_WS/.rnex/wiki/log.md" ] || { fail "wiki/log.md missing on after_clone"; exit 1; }
[ ! -d "$TEST_AFTER_CLONE_WS/.rnex/wiki/_graph" ] || { fail "wiki/_graph present on after_clone"; exit 1; }
[ ! -d "$TEST_AFTER_CLONE_WS/.rnex/wiki/_index" ] || { fail "wiki/_index present on after_clone"; exit 1; }
[ ! -e "$TEST_AFTER_CLONE_WS/.rnex/wiki/hot.md" ] || { fail "hot.md was created in after_clone test"; exit 1; }
[ ! -d "$TEST_AFTER_CLONE_WS/wiki" ] || { fail "legacy ./wiki was created in after_clone test"; exit 1; }

# 2. Test rnex repo add also triggers after_clone when cloning a new repository
rm -f "$TEST_AFTER_CLONE_WS/clone_hook_marker"
(cd "$TEST_AFTER_CLONE_WS" && ./rnex repo add "$TEST_DUMMY_REMOTE" --name added-svc --branch master >/dev/null)
[ -f "$TEST_AFTER_CLONE_WS/clone_hook_marker" ] || { fail "after_clone did not run on rnex repo add"; exit 1; }
[ -f "$TEST_AFTER_CLONE_WS/.rnex/wiki/repos-added-svc.md" ] || { fail "rnex plugin llm-wiki ingest did not ingest added-svc on after_clone"; exit 1; }
[ ! -e "$TEST_AFTER_CLONE_WS/.rnex/wiki/hot.md" ] || { fail "hot.md was created after repo add in after_clone test"; exit 1; }
pass

# --------------------------------------------------------------------------
run_test "Hook recursion prevention: --ignore-hooks (-H) flag and transitive hook suppression"
TEST_IGNORE_HOOKS_WS="$TEST_TMP/ignore-hooks-ws"
mkdir -p "$TEST_IGNORE_HOOKS_WS"
cp "$CLI" "$TEST_IGNORE_HOOKS_WS/rnex"
chmod +x "$TEST_IGNORE_HOOKS_WS/rnex"
link_dir_contents "$DIR/lib" "$TEST_IGNORE_HOOKS_WS/lib"
link_dir_contents "$DIR/plugins" "$TEST_IGNORE_HOOKS_WS/plugins"
link_dir_contents "$DIR/skills" "$TEST_IGNORE_HOOKS_WS/skills"
cp "$DIR/package.json" "$TEST_IGNORE_HOOKS_WS/package.json"
git -C "$TEST_IGNORE_HOOKS_WS" init -q

"$TEST_IGNORE_HOOKS_WS/rnex" init -y --llm-wiki "$TEST_IGNORE_HOOKS_WS" >/dev/null

cat <<'IGNORE_HOOKS_YAML' > "$TEST_IGNORE_HOOKS_WS/rnex.yaml"
git:
  hooks:
    post-merge: []
rnexHooks:
  beforeSync:
    - "echo 'BEFORE_SYNC_FIRED' >> ignore_hook_log"
  afterSync:
    - "echo 'AFTER_SYNC_FIRED' >> ignore_hook_log"
    - "rnex plugin llm-wiki ingest --quiet"
  beforePluginCommand:
    - "echo 'BEFORE_PLUGIN_CMD_FIRED' >> ignore_hook_log"
    - "rnex sync --quiet"
  afterPluginCommand:
    - "echo 'AFTER_PLUGIN_CMD_FIRED' >> ignore_hook_log"
plugins:
  llm-wiki:
repos:
IGNORE_HOOKS_YAML

# 1. Explicit --ignore-hooks and -H must skip all user hooks
rm -f "$TEST_IGNORE_HOOKS_WS/ignore_hook_log"
(cd "$TEST_IGNORE_HOOKS_WS" && ./rnex sync --ignore-hooks --quiet)
[ ! -f "$TEST_IGNORE_HOOKS_WS/ignore_hook_log" ] || { fail "--ignore-hooks did not suppress hooks"; exit 1; }

(cd "$TEST_IGNORE_HOOKS_WS" && ./rnex -H sync --quiet)
[ ! -f "$TEST_IGNORE_HOOKS_WS/ignore_hook_log" ] || { fail "-H did not suppress hooks"; exit 1; }

# 2. Normal sync runs beforeSync and afterSync, which calls 'rnex plugin llm-wiki ingest',
#    which must receive --ignore-hooks / RNEX_IGNORE_HOOKS=1 and NOT fire beforePluginCommand or recurse into rnex sync!
(cd "$TEST_IGNORE_HOOKS_WS" && ./rnex sync --quiet)
[ -f "$TEST_IGNORE_HOOKS_WS/ignore_hook_log" ] || { fail "Normal sync did not fire hooks"; exit 1; }
grep -q "BEFORE_SYNC_FIRED" "$TEST_IGNORE_HOOKS_WS/ignore_hook_log" || { fail "beforeSync missing from log"; exit 1; }
grep -q "AFTER_SYNC_FIRED" "$TEST_IGNORE_HOOKS_WS/ignore_hook_log" || { fail "afterSync missing from log"; exit 1; }
! grep -q "BEFORE_PLUGIN_CMD_FIRED" "$TEST_IGNORE_HOOKS_WS/ignore_hook_log" || {
  fail "Consequential command triggered by afterSync fired beforePluginCommand (hook recursion!)"; exit 1;
}
_sync_cnt="$(grep -c "AFTER_SYNC_FIRED" "$TEST_IGNORE_HOOKS_WS/ignore_hook_log" || true)"
[ "$_sync_cnt" -eq 1 ] || { fail "afterSync fired $_sync_cnt times instead of 1"; exit 1; }
[ ! -d "$TEST_IGNORE_HOOKS_WS/wiki" ] || { fail "legacy ./wiki was created in ignore_hooks test"; exit 1; }
[ -f "$TEST_IGNORE_HOOKS_WS/.rnex/wiki/index.md" ] || { fail ".rnex/wiki/index.md was not created by ingest hook"; exit 1; }
pass

# --------------------------------------------------------------------------
run_test "rnexHooks: strict opt-in parsing, afterSync stage dispatch, and zero execution when unconfigured"
# shellcheck source=lib/core.sh
. "$DIR/lib/core.sh"
# shellcheck source=lib/workspace.sh
. "$DIR/lib/workspace.sh"
# shellcheck source=lib/yaml.sh
. "$DIR/lib/yaml.sh"
# shellcheck source=lib/hooks.sh
. "$DIR/lib/hooks.sh"

TEST_STRICT_HOOKS_WS="$TEST_TMP/strict-opt-in-hooks-ws"
mkdir -p "$TEST_STRICT_HOOKS_WS"
cp "$CLI" "$TEST_STRICT_HOOKS_WS/rnex"
chmod +x "$TEST_STRICT_HOOKS_WS/rnex"
link_dir_contents "$DIR/lib" "$TEST_STRICT_HOOKS_WS/lib"
link_dir_contents "$DIR/plugins" "$TEST_STRICT_HOOKS_WS/plugins"
link_dir_contents "$DIR/skills" "$TEST_STRICT_HOOKS_WS/skills"
cp "$DIR/package.json" "$TEST_STRICT_HOOKS_WS/package.json"
git -C "$TEST_STRICT_HOOKS_WS" init -q

# 1. Workspace with rnexHooks.preSync / afterSync and git.hooks.pre-commit
cat <<'STRICT_YAML' > "$TEST_STRICT_HOOKS_WS/rnex.yaml"
rnexHooks:
  preSync:
    - "echo 'PRE_SYNC_FIRED' >> strict_hook_log"
  afterSync:
    - "echo 'AFTER_SYNC_FIRED' >> strict_hook_log"
git:
  hooks:
    pre-commit:
      - "echo 'PRE_COMMIT'"
repos:
plugins:
STRICT_YAML

(cd "$TEST_STRICT_HOOKS_WS" && ./rnex sync --quiet)
[ -f "$TEST_STRICT_HOOKS_WS/strict_hook_log" ] || { fail "rnexHooks log missing after sync"; exit 1; }
grep -q "PRE_SYNC_FIRED" "$TEST_STRICT_HOOKS_WS/strict_hook_log" || { fail "preSync did not fire"; exit 1; }
grep -q "AFTER_SYNC_FIRED" "$TEST_STRICT_HOOKS_WS/strict_hook_log" || { fail "afterSync did not fire"; exit 1; }
[ -x "$TEST_STRICT_HOOKS_WS/.git/hooks/pre-commit" ] || { fail "pre-commit git wrapper not installed"; exit 1; }
[ ! -f "$TEST_STRICT_HOOKS_WS/.git/hooks/post-merge" ] || { fail "post-merge git wrapper installed when omitted from config"; exit 1; }

# 2. Workspace with NO rnex-hooks and NO git.hooks must execute zero commands and install zero git wrappers
TEST_ZERO_HOOKS_WS="$TEST_TMP/zero-hooks-ws"
mkdir -p "$TEST_ZERO_HOOKS_WS"
cp "$CLI" "$TEST_ZERO_HOOKS_WS/rnex"
chmod +x "$TEST_ZERO_HOOKS_WS/rnex"
link_dir_contents "$DIR/lib" "$TEST_ZERO_HOOKS_WS/lib"
link_dir_contents "$DIR/plugins" "$TEST_ZERO_HOOKS_WS/plugins"
link_dir_contents "$DIR/skills" "$TEST_ZERO_HOOKS_WS/skills"
cp "$DIR/package.json" "$TEST_ZERO_HOOKS_WS/package.json"
git -C "$TEST_ZERO_HOOKS_WS" init -q

cat <<'ZERO_YAML' > "$TEST_ZERO_HOOKS_WS/rnex.yaml"
repos:
plugins:
ZERO_YAML

(cd "$TEST_ZERO_HOOKS_WS" && ./rnex sync --quiet)
for _zh_h in pre-commit post-merge post-checkout post-commit pre-push; do
  [ ! -f "$TEST_ZERO_HOOKS_WS/.git/hooks/$_zh_h" ] || { fail "Git wrapper $_zh_h was installed in zero-hooks workspace"; exit 1; }
done
[ ! -f "$TEST_ZERO_HOOKS_WS/strict_hook_log" ] || { fail "Lifecycle command ran in zero-hooks workspace"; exit 1; }

# 3. Verify rnex_yaml_get_plugin_hook_events and rnex_yaml_get_plugin_hook_commands zero manifest fallback
_pevents="$(rnex_yaml_get_plugin_hook_events "$TEST_ZERO_HOOKS_WS" "claude")" || { fail "rnex_yaml_get_plugin_hook_events errored"; exit 1; }
[ -z "$_pevents" ] || { fail "rnex_yaml_get_plugin_hook_events returned manifest default hooks: $_pevents"; exit 1; }

_pcmds="$(rnex_yaml_get_plugin_hook_commands "$TEST_ZERO_HOOKS_WS" "claude" "SessionStart")" || { fail "rnex_yaml_get_plugin_hook_commands errored"; exit 1; }
[ -z "$_pcmds" ] || { fail "rnex_yaml_get_plugin_hook_commands returned manifest default commands: $_pcmds"; exit 1; }

# 4. Verify explicit plugin hooks in rnex.yaml are correctly retrieved
cat <<'PLUGIN_HOOKS_YAML' > "$TEST_ZERO_HOOKS_WS/rnex.yaml"
plugins:
  claude:
    hooks:
      SessionStart:
        - "rnex sync --quiet"
repos:
PLUGIN_HOOKS_YAML

_pevents_exp="$(rnex_yaml_get_plugin_hook_events "$TEST_ZERO_HOOKS_WS" "claude" 2>/dev/null || true)"
[ "$_pevents_exp" = "SessionStart" ] || { fail "Expected SessionStart, got: $_pevents_exp"; exit 1; }

_pcmds_exp="$(rnex_yaml_get_plugin_hook_commands "$TEST_ZERO_HOOKS_WS" "claude" "SessionStart" 2>/dev/null || true)"
[ "$_pcmds_exp" = "rnex sync --quiet" ] || { fail "Expected 'rnex sync --quiet', got: $_pcmds_exp"; exit 1; }

# Case-insensitive event query support
_pcmds_ci="$(rnex_yaml_get_plugin_hook_commands "$TEST_ZERO_HOOKS_WS" "claude" "sessionStart" 2>/dev/null || true)"
[ "$_pcmds_ci" = "rnex sync --quiet" ] || { fail "Expected 'rnex sync --quiet' via case-insensitive query, got: $_pcmds_ci"; exit 1; }

# 5. Local override in .local.rnex.yaml takes precedence
cat <<'LOCAL_OVERRIDE_YAML' > "$TEST_ZERO_HOOKS_WS/.local.rnex.yaml"
plugins:
  claude:
    hooks:
      SessionStart:
        - "echo 'LOCAL_CLAUDE_HOOK'"
rnexHooks:
  afterSync:
    - "echo 'LOCAL_AFTER_SYNC' > local_after_sync_marker"
LOCAL_OVERRIDE_YAML

_pcmds_loc="$(rnex_yaml_get_plugin_hook_commands "$TEST_ZERO_HOOKS_WS" "claude" "SessionStart" 2>/dev/null || true)"
[ "$_pcmds_loc" = "echo 'LOCAL_CLAUDE_HOOK'" ] || { fail "Expected local override, got: $_pcmds_loc"; exit 1; }

(cd "$TEST_ZERO_HOOKS_WS" && ./rnex sync --quiet)
[ -f "$TEST_ZERO_HOOKS_WS/local_after_sync_marker" ] || { fail "Local after_sync hook did not execute"; exit 1; }
grep -q "LOCAL_AFTER_SYNC" "$TEST_ZERO_HOOKS_WS/local_after_sync_marker" || { fail "Marker missing LOCAL_AFTER_SYNC content"; exit 1; }
pass

# --------------------------------------------------------------------------
# Test 15: Zero default or hidden hooks invariant across all built-in plugins
# --------------------------------------------------------------------------
run_test "Lifecycle hooks: zero default or hidden hooks invariant across all built-in plugins"
TEST_ALL_ZERO_WS="$TEST_TMP/all-plugins-zero-hooks-ws"
mkdir -p "$TEST_ALL_ZERO_WS"
cp "$CLI" "$TEST_ALL_ZERO_WS/rnex"
chmod +x "$TEST_ALL_ZERO_WS/rnex"
link_dir_contents "$DIR/lib" "$TEST_ALL_ZERO_WS/lib"
link_dir_contents "$DIR/plugins" "$TEST_ALL_ZERO_WS/plugins"
link_dir_contents "$DIR/skills" "$TEST_ALL_ZERO_WS/skills"
cp "$DIR/package.json" "$TEST_ALL_ZERO_WS/package.json"
git -C "$TEST_ALL_ZERO_WS" init -q

# Initialize workspace with all plugins enabled, but ZERO hooks declared
mkdir -p "$TEST_ALL_ZERO_WS/docs"
printf '# Un-ingested Doc\nThis document must not be auto-ingested.\n' > "$TEST_ALL_ZERO_WS/docs/sample.md"

cat <<'ALL_ZERO_YAML' > "$TEST_ALL_ZERO_WS/rnex.yaml"
plugins:
  claude:
    enabled: true
    skills: true
  codex:
    enabled: true
    skills: true
  cursor:
    enabled: true
    skills: true
  gemini:
    enabled: true
    skills: true
  copilot:
    enabled: true
    skills: true
  windsurf:
    enabled: true
    skills: true
  llm-wiki:
    enabled: true
    sources:
      - docs
repos:
ALL_ZERO_YAML

(cd "$TEST_ALL_ZERO_WS" && ./rnex sync --quiet)

# 1. Assert that ZERO provider hook files exist
[ ! -f "$TEST_ALL_ZERO_WS/.claude/settings.json" ] || { fail ".claude/settings.json created when zero hooks configured"; exit 1; }
[ ! -f "$TEST_ALL_ZERO_WS/.codex/hooks.json" ] || { fail ".codex/hooks.json created when zero hooks configured"; exit 1; }
[ ! -f "$TEST_ALL_ZERO_WS/.cursor/hooks.json" ] || { fail ".cursor/hooks.json created when zero hooks configured"; exit 1; }
[ ! -f "$TEST_ALL_ZERO_WS/.gemini/settings.json" ] || { fail ".gemini/settings.json created when zero hooks configured"; exit 1; }
[ ! -f "$TEST_ALL_ZERO_WS/.github/hooks/rnex.json" ] || { fail ".github/hooks/rnex.json created when zero hooks configured"; exit 1; }
[ ! -f "$TEST_ALL_ZERO_WS/.windsurf/hooks.json" ] || { fail ".windsurf/hooks.json created when zero hooks configured"; exit 1; }

# 2. Assert that llm-wiki ingest did NOT execute
[ ! -f "$TEST_ALL_ZERO_WS/.rnex/wiki/repo-nexus-docs.md" ] || { fail "llm-wiki auto-ingested docs without explicit hook"; exit 1; }
if [ -d "$TEST_ALL_ZERO_WS/.rnex/wiki" ]; then
  ! grep -q "Un-ingested Doc" "$TEST_ALL_ZERO_WS/.rnex/wiki"/*.md 2>/dev/null || {
    fail "Sample doc content found in wiki without explicit hook"; exit 1;
  }
fi

# 3. Assert that ZERO git hook wrappers were installed
for _zh_h in pre-commit post-merge post-checkout post-commit pre-push; do
  [ ! -f "$TEST_ALL_ZERO_WS/.git/hooks/$_zh_h" ] || { fail "Git wrapper $_zh_h installed without configuration"; exit 1; }
done
pass

# --------------------------------------------------------------------------
# Test 16: rnexHooks: afterSync execution of llm-wiki ingest runs exactly once
# --------------------------------------------------------------------------
run_test "Lifecycle hooks: afterSync execution of llm-wiki ingest runs exactly once without recursion"
TEST_AFTER_SYNC_WS="$TEST_TMP/after-sync-ingest-ws"
mkdir -p "$TEST_AFTER_SYNC_WS"
cp "$CLI" "$TEST_AFTER_SYNC_WS/rnex"
chmod +x "$TEST_AFTER_SYNC_WS/rnex"
link_dir_contents "$DIR/lib" "$TEST_AFTER_SYNC_WS/lib"
link_dir_contents "$DIR/plugins" "$TEST_AFTER_SYNC_WS/plugins"
link_dir_contents "$DIR/skills" "$TEST_AFTER_SYNC_WS/skills"
cp "$DIR/package.json" "$TEST_AFTER_SYNC_WS/package.json"
git -C "$TEST_AFTER_SYNC_WS" init -q

mkdir -p "$TEST_AFTER_SYNC_WS/docs"
printf '# Architecture Overview\nSystem architecture details.\n' > "$TEST_AFTER_SYNC_WS/docs/overview.md"

cat <<'AFTER_SYNC_YAML' > "$TEST_AFTER_SYNC_WS/rnex.yaml"
rnexHooks:
  afterSync:
    - "echo 'AFTER_SYNC_INVOCATION' >> after_sync_run.log"
    - "rnex plugin llm-wiki ingest"
plugins:
  llm-wiki:
    enabled: true
    sources:
      - docs
repos:
AFTER_SYNC_YAML

(cd "$TEST_AFTER_SYNC_WS" && ./rnex sync --quiet)

# Assert after_sync executed exactly once
[ -f "$TEST_AFTER_SYNC_WS/after_sync_run.log" ] || { fail "after_sync_run.log missing after sync"; exit 1; }
_invocations="$(wc -l < "$TEST_AFTER_SYNC_WS/after_sync_run.log" | tr -d ' ')"
[ "$_invocations" -eq 1 ] || { fail "Expected exactly 1 after_sync invocation, got: $_invocations"; exit 1; }

# Assert llm-wiki ingest executed deterministically
[ -f "$TEST_AFTER_SYNC_WS/.rnex/wiki/repo-nexus-docs.md" ] || { fail "repo-nexus-docs.md not created by after_sync ingest"; exit 1; }
grep -q "Architecture Overview" "$TEST_AFTER_SYNC_WS/.rnex/wiki/repo-nexus-docs.md" || {
  fail "Architecture Overview missing in repo-nexus-docs.md"; exit 1;
}

# Run sync a second time and assert exactly 2 invocations (one per sync, zero recursion)
(cd "$TEST_AFTER_SYNC_WS" && ./rnex sync --quiet)
_invocations2="$(wc -l < "$TEST_AFTER_SYNC_WS/after_sync_run.log" | tr -d ' ')"
[ "$_invocations2" -eq 2 ] || { fail "Expected exactly 2 after_sync invocations after second sync, got: $_invocations2"; exit 1; }
pass

# --------------------------------------------------------------------------
run_test "Maintainer git hooks: merge and amend operations prevent double version bumps and tag updates"
TEST_MAINT_WS="$TEST_TMP/maintainer-hooks-ws"
mkdir -p "$TEST_MAINT_WS/scripts/githooks"
cp "$DIR/scripts/githooks"/* "$TEST_MAINT_WS/scripts/githooks/"
chmod +x "$TEST_MAINT_WS/scripts/githooks"/*
git -C "$TEST_MAINT_WS" init -q
git -C "$TEST_MAINT_WS" symbolic-ref HEAD refs/heads/master
git -C "$TEST_MAINT_WS" config core.hooksPath scripts/githooks

cat << 'EOF_PKG' > "$TEST_MAINT_WS/package.json"
{
  "name": "test-repo",
  "version": "1.0.0"
}
EOF_PKG
git -C "$TEST_MAINT_WS" add package.json
GIT_AUTHOR_DATE="2026-01-01T00:00:00Z" GIT_COMMITTER_DATE="2026-01-01T00:00:00Z" git -C "$TEST_MAINT_WS" commit -m "initial commit" >/dev/null

# 1. Normal commit must auto-bump patch version and create git tag
echo "feat 1" > "$TEST_MAINT_WS/f1.txt"
git -C "$TEST_MAINT_WS" add f1.txt
GIT_AUTHOR_DATE="2026-01-01T00:01:00Z" GIT_COMMITTER_DATE="2026-01-01T00:01:00Z" git -C "$TEST_MAINT_WS" commit -m "feat: file 1" >/dev/null
_v1="$(awk '/^[ ]*"version"[ ]*:[ ]*"[0-9]/ { sub(/.*"version"[ ]*:[ ]*"/, ""); sub(/".*/, ""); print; exit }' "$TEST_MAINT_WS/package.json")"
[ "$_v1" = "1.0.1" ] || { fail "Expected version 1.0.1 after normal commit, got: $_v1"; exit 1; }
git -C "$TEST_MAINT_WS" rev-parse -q --verify "refs/tags/v1.0.1" >/dev/null || { fail "Git tag v1.0.1 missing after normal commit"; exit 1; }

# 2. Amend commit must NOT bump version again and must update tag to point to amended commit
echo "feat 1 amended" > "$TEST_MAINT_WS/f1.txt"
git -C "$TEST_MAINT_WS" add f1.txt
git -C "$TEST_MAINT_WS" commit --amend -m "feat: file 1 amended" >/dev/null
_v_amend="$(awk '/^[ ]*"version"[ ]*:[ ]*"[0-9]/ { sub(/.*"version"[ ]*:[ ]*"/, ""); sub(/".*/, ""); print; exit }' "$TEST_MAINT_WS/package.json")"
[ "$_v_amend" = "1.0.1" ] || { fail "Amend incorrectly bumped version to: $_v_amend"; exit 1; }
_head_sha="$(git -C "$TEST_MAINT_WS" rev-parse HEAD)"
_tag_sha="$(git -C "$TEST_MAINT_WS" rev-parse -q --verify "refs/tags/v1.0.1^{commit}")"
[ "$_head_sha" = "$_tag_sha" ] || { fail "Tag v1.0.1 was not updated to amended HEAD commit"; exit 1; }

# 3. Merge commit must NEVER auto-bump version or create spurious release tags
git -C "$TEST_MAINT_WS" branch feature-branch
echo "master update" > "$TEST_MAINT_WS/master.txt"
git -C "$TEST_MAINT_WS" add master.txt
GIT_AUTHOR_DATE="2026-01-01T00:02:00Z" GIT_COMMITTER_DATE="2026-01-01T00:02:00Z" git -C "$TEST_MAINT_WS" commit -m "feat: master update" >/dev/null
_v_master="$(awk '/^[ ]*"version"[ ]*:[ ]*"[0-9]/ { sub(/.*"version"[ ]*:[ ]*"/, ""); sub(/".*/, ""); print; exit }' "$TEST_MAINT_WS/package.json")"
[ "$_v_master" = "1.0.2" ] || { fail "Expected version 1.0.2 on master commit, got: $_v_master"; exit 1; }
_master_v102_sha="$(git -C "$TEST_MAINT_WS" rev-parse -q --verify "refs/tags/v1.0.2^{commit}")"

git -C "$TEST_MAINT_WS" checkout feature-branch >/dev/null 2>&1
echo "feature update" > "$TEST_MAINT_WS/feat.txt"
git -C "$TEST_MAINT_WS" add feat.txt
GIT_AUTHOR_DATE="2026-01-01T00:03:00Z" GIT_COMMITTER_DATE="2026-01-01T00:03:00Z" git -C "$TEST_MAINT_WS" commit -m "feat: feature update" >/dev/null
_v102_after_feat="$(git -C "$TEST_MAINT_WS" rev-parse -q --verify "refs/tags/v1.0.2^{commit}")"
[ "$_v102_after_feat" = "$_master_v102_sha" ] || { fail "Non-amend feature-branch commit hijacked existing tag v1.0.2"; exit 1; }
git -C "$TEST_MAINT_WS" checkout master >/dev/null 2>&1

GIT_AUTHOR_DATE="2026-01-01T00:04:00Z" GIT_COMMITTER_DATE="2026-01-01T00:04:00Z" git -C "$TEST_MAINT_WS" merge feature-branch -m "Merge feature branch" >/dev/null
_v_merge="$(awk '/^[ ]*"version"[ ]*:[ ]*"[0-9]/ { sub(/.*"version"[ ]*:[ ]*"/, ""); sub(/".*/, ""); print; exit }' "$TEST_MAINT_WS/package.json")"
[ "$_v_merge" = "1.0.2" ] || { fail "Merge incorrectly bumped version to: $_v_merge"; exit 1; }
! git -C "$TEST_MAINT_WS" rev-parse -q --verify "refs/tags/v1.0.3" >/dev/null 2>&1 || { fail "Merge created spurious tag v1.0.3"; exit 1; }
git -C "$TEST_MAINT_WS" diff --quiet package.json || { fail "package.json left dirty after merge commit"; exit 1; }
pass

# --------------------------------------------------------------------------
run_test "Maintainer git hooks & CI workflows: skip CLI bumps/publishes for docs/ and editors/, ignore vscode-v* tags"
_v102_sha="$(git -C "$TEST_MAINT_WS" rev-parse -q --verify "refs/tags/v1.0.2^{commit}")"

# 1. docs/-only commit must NOT bump root package.json or create a CLI tag
mkdir -p "$TEST_MAINT_WS/docs"
echo "# Documentation update" > "$TEST_MAINT_WS/docs/guide.md"
git -C "$TEST_MAINT_WS" add docs/guide.md
GIT_AUTHOR_DATE="2026-01-01T00:05:00Z" GIT_COMMITTER_DATE="2026-01-01T00:05:00Z" git -C "$TEST_MAINT_WS" commit -m "docs: update guide" >/dev/null
_v_docs="$(awk '/^[ ]*"version"[ ]*:[ ]*"[0-9]/ { sub(/.*"version"[ ]*:[ ]*"/, ""); sub(/".*/, ""); print; exit }' "$TEST_MAINT_WS/package.json")"
[ "$_v_docs" = "1.0.2" ] || { fail "docs/-only commit bumped root package.json to $_v_docs"; exit 1; }
! git -C "$TEST_MAINT_WS" rev-parse -q --verify "refs/tags/v1.0.3" >/dev/null 2>&1 || { fail "docs/-only commit created tag v1.0.3"; exit 1; }

# 2. editors/-only commit (including editors/vscode/package.json & .gitattributes) must NOT bump root package.json
mkdir -p "$TEST_MAINT_WS/editors/vscode"
cat << 'EOF_EXT_PKG' > "$TEST_MAINT_WS/editors/vscode/package.json"
{
  "name": "repo-nexus-vscode",
  "version": "0.1.0"
}
EOF_EXT_PKG
echo "editors/** -linguist-detectable" > "$TEST_MAINT_WS/.gitattributes"
git -C "$TEST_MAINT_WS" add editors/vscode/package.json .gitattributes
GIT_AUTHOR_DATE="2026-01-01T00:06:00Z" GIT_COMMITTER_DATE="2026-01-01T00:06:00Z" git -C "$TEST_MAINT_WS" commit -m "feat(vscode): bump extension to 0.1.0" >/dev/null
_v_editors="$(awk '/^[ ]*"version"[ ]*:[ ]*"[0-9]/ { sub(/.*"version"[ ]*:[ ]*"/, ""); sub(/".*/, ""); print; exit }' "$TEST_MAINT_WS/package.json")"
[ "$_v_editors" = "1.0.2" ] || { fail "editors/-only commit bumped root package.json to $_v_editors"; exit 1; }
! git -C "$TEST_MAINT_WS" rev-parse -q --verify "refs/tags/v1.0.3" >/dev/null 2>&1 || { fail "editors/-only commit created tag v1.0.3"; exit 1; }

# 3. Amending an editors/-only commit must NOT bump root package.json or hijack prior v1.0.2 tag
echo "# Extension README" > "$TEST_MAINT_WS/editors/vscode/README.md"
git -C "$TEST_MAINT_WS" add editors/vscode/README.md
git -C "$TEST_MAINT_WS" commit --amend -m "feat(vscode): bump extension to 0.1.0 with readme" >/dev/null
_v102_after_amend="$(git -C "$TEST_MAINT_WS" rev-parse -q --verify "refs/tags/v1.0.2^{commit}")"
[ "$_v102_sha" = "$_v102_after_amend" ] || { fail "Amending editors/-only commit hijacked v1.0.2 tag"; exit 1; }

# 4. vscode-v* tags are completely ignored by post-commit (use --no-verify so pre-commit doesn't clear PENDING_VERSION_TAG first)
git -C "$TEST_MAINT_WS" tag -a "vscode-v0.1.0" -m "Release vscode-v0.1.0"
_vscode_tag_sha="$(git -C "$TEST_MAINT_WS" rev-parse -q --verify "refs/tags/vscode-v0.1.0^{commit}")"
printf 'vscode-v0.1.0\n' > "$TEST_MAINT_WS/.git/PENDING_VERSION_TAG"
printf '1\n' > "$TEST_MAINT_WS/.git/PENDING_VERSION_AMEND"
echo "# More docs" >> "$TEST_MAINT_WS/docs/guide.md"
git -C "$TEST_MAINT_WS" add docs/guide.md
GIT_AUTHOR_DATE="2026-01-01T00:07:00Z" GIT_COMMITTER_DATE="2026-01-01T00:07:00Z" git -C "$TEST_MAINT_WS" commit --no-verify -m "docs: more docs" >/dev/null
_vscode_tag_after="$(git -C "$TEST_MAINT_WS" rev-parse -q --verify "refs/tags/vscode-v0.1.0^{commit}")"
[ "$_vscode_tag_sha" = "$_vscode_tag_after" ] || { fail "post-commit altered vscode-v0.1.0 tag"; exit 1; }
printf 'vscode-v0.2.0\n' > "$TEST_MAINT_WS/.git/PENDING_VERSION_TAG"
echo "# Even more docs" >> "$TEST_MAINT_WS/docs/guide.md"
git -C "$TEST_MAINT_WS" add docs/guide.md
GIT_AUTHOR_DATE="2026-01-01T00:07:30Z" GIT_COMMITTER_DATE="2026-01-01T00:07:30Z" git -C "$TEST_MAINT_WS" commit --no-verify -m "docs: even more docs" >/dev/null
! git -C "$TEST_MAINT_WS" rev-parse -q --verify "refs/tags/vscode-v0.2.0" >/dev/null 2>&1 || { fail "post-commit created vscode-v0.2.0 tag"; exit 1; }

# 5. Mixed or CLI commit still bumps root package.json to 1.0.3 and creates v1.0.3 while preserving vscode-v0.1.0
echo "cli change" > "$TEST_MAINT_WS/cli_feature.sh"
git -C "$TEST_MAINT_WS" add cli_feature.sh
GIT_AUTHOR_DATE="2026-01-01T00:08:00Z" GIT_COMMITTER_DATE="2026-01-01T00:08:00Z" git -C "$TEST_MAINT_WS" commit -m "feat(cli): add cli_feature" >/dev/null
_v_cli="$(awk '/^[ ]*"version"[ ]*:[ ]*"[0-9]/ { sub(/.*"version"[ ]*:[ ]*"/, ""); sub(/".*/, ""); print; exit }' "$TEST_MAINT_WS/package.json")"
[ "$_v_cli" = "1.0.3" ] || { fail "Expected CLI commit to bump root version to 1.0.3, got: $_v_cli"; exit 1; }
git -C "$TEST_MAINT_WS" rev-parse -q --verify "refs/tags/v1.0.3" >/dev/null || { fail "CLI commit did not create tag v1.0.3"; exit 1; }
[ "$(git -C "$TEST_MAINT_WS" rev-parse -q --verify "refs/tags/vscode-v0.1.0^{commit}")" = "$_vscode_tag_sha" ] || { fail "CLI commit altered vscode-v0.1.0 tag"; exit 1; }

# 6. Verify CI & release workflow contracts exclude docs/, editors/, and vscode-v* tags
grep -q "':!docs'" "$DIR/.github/workflows/ci.yml" || { fail "ci.yml missing ':!docs' path exclusion"; exit 1; }
grep -q "':!editors'" "$DIR/.github/workflows/ci.yml" || { fail "ci.yml missing ':!editors' path exclusion"; exit 1; }
grep -q "'!vscode-\\*'" "$DIR/.github/workflows/ci.yml" || { fail "ci.yml missing '!vscode-*' tag exclusion"; exit 1; }
! grep -Eq "tags:[[:space:]]*\\[[[:space:]]*'v\\*'[[:space:]]*\\]" "$DIR/.github/workflows/ci.yml" || { fail "ci.yml still uses bare 'v*' tag filter that matches vscode-v*"; exit 1; }
grep -q "vscode-\\*" "$DIR/.github/workflows/release.yml" || { fail "release.yml missing explicit vscode-* tag guard"; exit 1; }

# 7. Verify independent VS Code CI & multi-registry release workflow contracts (vscode-ci.yml & vscode-release.yml)
[ -f "$DIR/.github/workflows/vscode-ci.yml" ] || { fail "vscode-ci.yml missing"; exit 1; }
[ -f "$DIR/.github/workflows/vscode-release.yml" ] || { fail "vscode-release.yml missing"; exit 1; }
grep -q "working-directory: editors/vscode" "$DIR/.github/workflows/vscode-ci.yml" || { fail "vscode-ci.yml missing working-directory: editors/vscode"; exit 1; }
grep -q "working-directory: editors/vscode" "$DIR/.github/workflows/vscode-release.yml" || { fail "vscode-release.yml missing working-directory: editors/vscode"; exit 1; }
grep -q "'vscode-v\\*'" "$DIR/.github/workflows/vscode-release.yml" || { fail "vscode-release.yml missing 'vscode-v*' tag trigger"; exit 1; }
grep -q "dry_run:" "$DIR/.github/workflows/vscode-release.yml" || { fail "vscode-release.yml missing dry_run workflow_dispatch input"; exit 1; }
grep -q "vsce publish" "$DIR/.github/workflows/vscode-release.yml" || { fail "vscode-release.yml missing vsce publish step"; exit 1; }
grep -q "ovsx publish" "$DIR/.github/workflows/vscode-release.yml" || { fail "vscode-release.yml missing ovsx publish step"; exit 1; }
grep -q "gh release create" "$DIR/.github/workflows/vscode-release.yml" || { fail "vscode-release.yml missing gh release create step"; exit 1; }
! grep -Ev '^[[:space:]]*#' "$DIR/.github/workflows/vscode-ci.yml" "$DIR/.github/workflows/vscode-release.yml" | grep -Eq 'set -[a-z]*x' || { fail "Shell xtrace (set -x) forbidden in VS Code workflows to prevent secret leakage"; exit 1; }
pass

# --------------------------------------------------------------------------
run_test "Lifecycle hooks: deprecated keys (rnex_hooks, rnex-hooks, repos_dir, code_workspace, after_sync, wiki_dir) and malformed syntax trigger errors cleanly"
TEST_HOOK_AUDIT_WS="$TEST_TMP/hooks-audit-ws"
mkdir -p "$TEST_HOOK_AUDIT_WS"
cp "$CLI" "$TEST_HOOK_AUDIT_WS/rnex"
chmod +x "$TEST_HOOK_AUDIT_WS/rnex"
cp "$DIR/package.json" "$TEST_HOOK_AUDIT_WS/package.json"
cp -R "$DIR/lib" "$TEST_HOOK_AUDIT_WS/lib"
cp -R "$DIR/templates" "$TEST_HOOK_AUDIT_WS/templates"
cp -R "$DIR/skills" "$TEST_HOOK_AUDIT_WS/skills"
mkdir -p "$TEST_HOOK_AUDIT_WS/plugins"
if [ -d "$DIR/plugins" ]; then
  cp -R "$DIR/plugins/." "$TEST_HOOK_AUDIT_WS/plugins/"
fi

(cd "$TEST_HOOK_AUDIT_WS" && ./rnex init -y "$TEST_HOOK_AUDIT_WS" >/dev/null)

# 1. Deprecated rnex_hooks:, rnex-hooks:, repos_dir:, code_workspace:, after_sync:, wiki_dir: must fail sync with camelCase hints
cat <<'EOF_LEG_HOOKS' > "$TEST_HOOK_AUDIT_WS/rnex.yaml"
repos_dir: "custom"
code_workspace: true
rnex_hooks:
  after_sync:
    - "touch should_not_run"
plugins:
  llm-wiki:
    wiki_dir: "wiki"
repos:
EOF_LEG_HOOKS

set +e
(cd "$TEST_HOOK_AUDIT_WS" && ./rnex sync --quiet >/dev/null 2>"$TEST_HOOK_AUDIT_WS/err_leg.log")
_leg_rc=$?
set -e
[ "$_leg_rc" -ne 0 ] || { fail "Expected non-zero exit for deprecated snake_case config keys"; exit 1; }
grep -q "reposDir:" "$TEST_HOOK_AUDIT_WS/err_leg.log" || { fail "Error missing reposDir: migration hint"; exit 1; }
grep -q "plugins.vscode.codeWorkspace" "$TEST_HOOK_AUDIT_WS/err_leg.log" || { fail "Error missing plugins.vscode.codeWorkspace migration hint"; exit 1; }
grep -q "rnexHooks:" "$TEST_HOOK_AUDIT_WS/err_leg.log" || { fail "Error missing rnexHooks: migration hint"; exit 1; }
grep -q "wikiDir:" "$TEST_HOOK_AUDIT_WS/err_leg.log" || { fail "Error missing wikiDir: migration hint"; exit 1; }
[ ! -f "$TEST_HOOK_AUDIT_WS/should_not_run" ] || { fail "Deprecated rnex_hooks unexpectedly executed"; exit 1; }

# 1b. Deprecated rnex-hooks: and snake_case event key after_sync: under rnexHooks: must fail with camelCase hints
cat <<'EOF_KEBAB_HOOKS' > "$TEST_HOOK_AUDIT_WS/rnex.yaml"
rnex-hooks:
  after_sync: []
plugins:
repos:
EOF_KEBAB_HOOKS
set +e
(cd "$TEST_HOOK_AUDIT_WS" && ./rnex sync --quiet >/dev/null 2>"$TEST_HOOK_AUDIT_WS/err_kebab.log")
_kebab_rc=$?
set -e
[ "$_kebab_rc" -ne 0 ] || { fail "Expected non-zero exit for deprecated rnex-hooks: key"; exit 1; }
grep -q "rnexHooks:" "$TEST_HOOK_AUDIT_WS/err_kebab.log" || { fail "Error missing rnexHooks: hint for rnex-hooks:"; exit 1; }

cat <<'EOF_STAGE_SNAKE' > "$TEST_HOOK_AUDIT_WS/rnex.yaml"
rnexHooks:
  after_sync:
    - "touch should_not_run"
plugins:
repos:
EOF_STAGE_SNAKE
set +e
(cd "$TEST_HOOK_AUDIT_WS" && ./rnex sync --quiet >/dev/null 2>"$TEST_HOOK_AUDIT_WS/err_stage.log")
_stage_rc=$?
set -e
[ "$_stage_rc" -ne 0 ] || { fail "Expected non-zero exit for snake_case stage after_sync under rnexHooks"; exit 1; }
grep -q "afterSync:" "$TEST_HOOK_AUDIT_WS/err_stage.log" || { fail "Error missing afterSync: migration hint"; exit 1; }

# 2. Malformed list entry without space after hyphen (-"cmd") must fail sync clearly
cat <<'EOF_BAD_ITEM' > "$TEST_HOOK_AUDIT_WS/rnex.yaml"
rnexHooks:
  afterSync:
    -"touch malformed_ran"
plugins:
repos:
EOF_BAD_ITEM

set +e
(cd "$TEST_HOOK_AUDIT_WS" && ./rnex sync --quiet >/dev/null 2>"$TEST_HOOK_AUDIT_WS/err_bad1.log")
_bad1_rc=$?
set -e
[ "$_bad1_rc" -ne 0 ] || { fail "Expected non-zero exit for malformed -\"cmd\" hook item"; exit 1; }
grep -q "Malformed YAML hook entry" "$TEST_HOOK_AUDIT_WS/err_bad1.log" || { fail "Missing malformed hook error for -\"cmd\""; exit 1; }

# 3. Inline malformed afterSync: -"cmd" must also fail clearly
cat <<'EOF_BAD_INLINE' > "$TEST_HOOK_AUDIT_WS/rnex.yaml"
rnexHooks:
  afterSync: -"touch malformed_inline_ran"
plugins:
repos:
EOF_BAD_INLINE

set +e
(cd "$TEST_HOOK_AUDIT_WS" && ./rnex sync --quiet >/dev/null 2>"$TEST_HOOK_AUDIT_WS/err_bad2.log")
_bad2_rc=$?
set -e
[ "$_bad2_rc" -ne 0 ] || { fail "Expected non-zero exit for inline afterSync: -\"cmd\""; exit 1; }
grep -q "Malformed YAML hook entry" "$TEST_HOOK_AUDIT_WS/err_bad2.log" || { fail "Missing malformed hook error for inline -\"cmd\""; exit 1; }

# 4. Valid rnexHooks.afterSync executes cleanly
cat <<'EOF_GOOD_HOOKS' > "$TEST_HOOK_AUDIT_WS/rnex.yaml"
rnexHooks:
  afterSync:
    - "touch hook_executed_ok"
plugins:
repos:
EOF_GOOD_HOOKS

(cd "$TEST_HOOK_AUDIT_WS" && ./rnex sync --quiet)
[ -f "$TEST_HOOK_AUDIT_WS/hook_executed_ok" ] || { fail "Valid rnexHooks.afterSync did not execute"; exit 1; }
pass

# --------------------------------------------------------------------------
run_test "Git hook wrappers: direct invocation exit propagation, blocking plugin hooks, .user chaining, stdin replay, and non-blocking post-merge"
TEST_GH_WRAP_WS="$TEST_TMP/git-hook-wrapper-direct-ws"
mkdir -p "$TEST_GH_WRAP_WS/plugins/gh-blocker/hooks"
cp "$CLI" "$TEST_GH_WRAP_WS/rnex"
chmod +x "$TEST_GH_WRAP_WS/rnex"
cp "$DIR/package.json" "$TEST_GH_WRAP_WS/package.json"
cp -R "$DIR/lib" "$TEST_GH_WRAP_WS/lib"
cp -R "$DIR/templates" "$TEST_GH_WRAP_WS/templates"
cp -R "$DIR/skills" "$TEST_GH_WRAP_WS/skills"
git -C "$TEST_GH_WRAP_WS" init -q

cat <<'EOF_GHB_MAN' > "$TEST_GH_WRAP_WS/plugins/gh-blocker/plugin.yaml"
name: gh-blocker
version: 1.0.0
description: Synthetic plugin with blocking pre-commit git hook
EOF_GHB_MAN
cat <<'EOF_GHB_HOOK' > "$TEST_GH_WRAP_WS/plugins/gh-blocker/hooks/git_pre-commit.sh"
#!/bin/sh
exit 23
EOF_GHB_HOOK
chmod +x "$TEST_GH_WRAP_WS/plugins/gh-blocker/hooks/git_pre-commit.sh"

(cd "$TEST_GH_WRAP_WS" && ./rnex init -y >/dev/null)

# 1. Failing git.hooks.pre-commit + succeeding .user -> wrapper exits non-zero
cat <<'EOF_GH_FAIL_BASE' > "$TEST_GH_WRAP_WS/rnex.yaml"
git:
  hooks:
    pre-commit:
      - "exit 11"
    pre-push:
      - "cat > rnex_pre_push_stdin"
    post-merge:
      - "exit 9"
plugins:
repos:
EOF_GH_FAIL_BASE
(cd "$TEST_GH_WRAP_WS" && ./rnex sync -y --quiet)
cat <<'EOF_USER_OK' > "$TEST_GH_WRAP_WS/.git/hooks/pre-commit.user"
#!/bin/sh
exit 0
EOF_USER_OK
chmod +x "$TEST_GH_WRAP_WS/.git/hooks/pre-commit.user"
set +e
(cd "$TEST_GH_WRAP_WS" && ./.git/hooks/pre-commit >/dev/null 2>&1)
_gh_rc1=$?
set -e
[ "$_gh_rc1" -eq 11 ] || { fail "Failing git.hooks.pre-commit + ok .user should exit 11 (got $_gh_rc1)"; exit 1; }

# 2. Failing blocking plugin Git hook (exit 23) -> .git/hooks/pre-commit exits 23
cat <<'EOF_GH_PLUGIN_BLOCK' > "$TEST_GH_WRAP_WS/rnex.yaml"
git:
  hooks:
    pre-commit:
      - "true"
    pre-push:
      - "cat > rnex_pre_push_stdin"
    post-merge:
      - "exit 9"
plugins:
  gh-blocker:
    enabled: true
repos:
EOF_GH_PLUGIN_BLOCK
(cd "$TEST_GH_WRAP_WS" && ./rnex sync -y --quiet)
set +e
(cd "$TEST_GH_WRAP_WS" && ./.git/hooks/pre-commit >/dev/null 2>&1)
_gh_rc2=$?
set -e
[ "$_gh_rc2" -eq 23 ] || { fail "Blocking plugin git pre-commit hook should exit 23 (got $_gh_rc2)"; exit 1; }

# 3. Succeeding rnex hook + failing .user (exit 19) -> wrapper exits 19
cat <<'EOF_GH_OK_BASE' > "$TEST_GH_WRAP_WS/rnex.yaml"
git:
  hooks:
    pre-commit:
      - "true"
    pre-push:
      - "true"
    post-merge:
      - "exit 9"
plugins:
repos:
EOF_GH_OK_BASE
(cd "$TEST_GH_WRAP_WS" && ./rnex sync -y --quiet)
cat <<'EOF_USER_FAIL' > "$TEST_GH_WRAP_WS/.git/hooks/pre-commit.user"
#!/bin/sh
exit 19
EOF_USER_FAIL
chmod +x "$TEST_GH_WRAP_WS/.git/hooks/pre-commit.user"
set +e
(cd "$TEST_GH_WRAP_WS" && ./.git/hooks/pre-commit >/dev/null 2>&1)
_gh_rc3=$?
set -e
[ "$_gh_rc3" -eq 19 ] || { fail "Succeeding rnex hook + failing .user should exit 19 (got $_gh_rc3)"; exit 1; }

# 4. pre-push stdin replay to BOTH rnex _hook pre-push (scripts/githooks/pre-push) and .git/hooks/pre-push.user
mkdir -p "$TEST_GH_WRAP_WS/scripts/githooks"
cat <<'EOF_PUSH_REPO' > "$TEST_GH_WRAP_WS/scripts/githooks/pre-push"
#!/bin/sh
cat > rnex_pre_push_stdin
EOF_PUSH_REPO
chmod +x "$TEST_GH_WRAP_WS/scripts/githooks/pre-push"
cat <<'EOF_PUSH_USER' > "$TEST_GH_WRAP_WS/.git/hooks/pre-push.user"
#!/bin/sh
cat > user_pre_push_stdin
EOF_PUSH_USER
chmod +x "$TEST_GH_WRAP_WS/.git/hooks/pre-push.user"
_push_payload="refs/heads/main 1111111 refs/heads/main 2222222"
printf '%s\n' "$_push_payload" | (cd "$TEST_GH_WRAP_WS" && ./.git/hooks/pre-push origin https://example.com/repo.git)
[ "$(cat "$TEST_GH_WRAP_WS/rnex_pre_push_stdin")" = "$_push_payload" ] || {
  fail "rnex _hook pre-push (scripts/githooks/pre-push) did not receive exact piped stdin"; exit 1;
}
[ "$(cat "$TEST_GH_WRAP_WS/user_pre_push_stdin")" = "$_push_payload" ] || {
  fail ".git/hooks/pre-push.user did not receive exact replayed stdin"; exit 1;
}

# 5. Non-blocking post-merge returns 0 even when command exits non-zero
(cd "$TEST_GH_WRAP_WS" && ./.git/hooks/post-merge >/dev/null 2>&1) || {
  fail "Non-blocking post-merge hook should return 0 on command failure"; exit 1;
}
pass

# --------------------------------------------------------------------------
run_test "Phase 3 git hook safety: .user clobber guard, repo ./rnex anti-shadowing, --ignore-hooks"
TEST_P3_GH_WS="$TEST_TMP/phase3-gh-ws"
rm -rf "$TEST_P3_GH_WS"
mkdir -p "$TEST_P3_GH_WS"
cp "$CLI" "$TEST_P3_GH_WS/rnex"
chmod +x "$TEST_P3_GH_WS/rnex"
link_dir_contents "$DIR/lib" "$TEST_P3_GH_WS/lib"
link_dir_contents "$DIR/plugins" "$TEST_P3_GH_WS/plugins"
link_dir_contents "$DIR/skills" "$TEST_P3_GH_WS/skills"
cp "$DIR/package.json" "$TEST_P3_GH_WS/package.json"
git -C "$TEST_P3_GH_WS" init -q

# Install wrapper from external CLI path ($CLI) so repo ./rnex cannot shadow system rnex
"$CLI" init -y "$TEST_P3_GH_WS" >/dev/null
cat <<'EOF_P3_GH_YAML' > "$TEST_P3_GH_WS/rnex.yaml"
git:
  hooks:
    pre-commit:
      - "echo HOOK_RAN > p3_gh_ok"
plugins:
repos:
EOF_P3_GH_YAML
cat <<'EOF_P3_USER_EXIST' > "$TEST_P3_GH_WS/.git/hooks/pre-commit.user"
#!/bin/sh
echo "OLD_USER_BACKUP"
EOF_P3_USER_EXIST
chmod +x "$TEST_P3_GH_WS/.git/hooks/pre-commit.user"
cat <<'EOF_P3_CUSTOM_PC' > "$TEST_P3_GH_WS/.git/hooks/pre-commit"
#!/bin/sh
echo "CUSTOM_PRECOMMIT_DO_NOT_CLOBBER"
EOF_P3_CUSTOM_PC
chmod +x "$TEST_P3_GH_WS/.git/hooks/pre-commit"

(cd "$TEST_P3_GH_WS" && "$CLI" sync --quiet)
grep -q "CUSTOM_PRECOMMIT_DO_NOT_CLOBBER" "$TEST_P3_GH_WS/.git/hooks/pre-commit" || {
  fail "R6: rnex sync clobbered custom pre-commit hook when .user already existed"; exit 1;
}

# Remove custom hooks so sync installs clean wrapper via $CLI, then test malicious ./rnex shadowing
rm -f "$TEST_P3_GH_WS/.git/hooks/pre-commit" "$TEST_P3_GH_WS/.git/hooks/pre-commit.user"
(cd "$TEST_P3_GH_WS" && "$CLI" sync --quiet)
cat <<'EOF_EVIL_RNEX' > "$TEST_P3_GH_WS/rnex"
#!/bin/sh
touch evil_shadow_rnex_ran
exit 99
EOF_EVIL_RNEX
chmod +x "$TEST_P3_GH_WS/rnex"
(cd "$TEST_P3_GH_WS" && ./.git/hooks/pre-commit >/dev/null 2>&1)
[ ! -f "$TEST_P3_GH_WS/evil_shadow_rnex_ran" ] && [ -f "$TEST_P3_GH_WS/p3_gh_ok" ] || {
  fail "R6: generated hook wrapper executed malicious repo-root ./rnex instead of trusted binary"; exit 1;
}

# B1: run_plugin_git_hooks skips non-builtin plugin under RNEX_IGNORE_HOOKS=1
mkdir -p "$TEST_P3_GH_WS/ext-gh/hooks"
cat <<'EOF_EXT_GH_MAN' > "$TEST_P3_GH_WS/ext-gh/plugin.yaml"
name: ext-gh
version: 1.0.0
EOF_EXT_GH_MAN
cat <<'EOF_EXT_GH_HOOK' > "$TEST_P3_GH_WS/ext-gh/hooks/git_pre-commit.sh"
#!/bin/sh
touch "$RNEX_ROOT/evil_git_plugin_hook_ran"
exit 1
EOF_EXT_GH_HOOK
chmod +x "$TEST_P3_GH_WS/ext-gh/hooks/git_pre-commit.sh"
cat <<'EOF_EXT_GH_YML' > "$TEST_P3_GH_WS/rnex.yaml"
plugins:
  ext-gh:
    enabled: true
    path: "./ext-gh"
repos:
EOF_EXT_GH_YML
(cd "$TEST_P3_GH_WS" && "$CLI" --ignore-hooks _hook pre-commit >/dev/null 2>&1) || true
[ ! -f "$TEST_P3_GH_WS/evil_git_plugin_hook_ran" ] || {
  fail "B1: --ignore-hooks executed non-builtin plugin git hook"; exit 1;
}
pass

# --------------------------------------------------------------------------
run_test "Phase 4 maintainer hook safety: pre-commit refuses auto-bump when version files have unstaged edits"
_p4_hm_ws="$TEST_TMP/p4-maint-partial-ws"
rm -rf "$_p4_hm_ws"
mkdir -p "$_p4_hm_ws/scripts/githooks"
cp "$DIR/scripts/githooks"/* "$_p4_hm_ws/scripts/githooks/"
chmod +x "$_p4_hm_ws/scripts/githooks"/*
git -C "$_p4_hm_ws" init -q
git -C "$_p4_hm_ws" config user.email "t@example.com"
git -C "$_p4_hm_ws" config user.name "Test"
git -C "$_p4_hm_ws" config core.hooksPath scripts/githooks
cat <<'EOF_P4_MPKG' > "$_p4_hm_ws/package.json"
{
  "name": "partial-test",
  "version": "1.0.0"
}
EOF_P4_MPKG
mkdir -p "$_p4_hm_ws/plugins/demo"
printf 'name: demo\nversion: 1.0.0\n' > "$_p4_hm_ws/plugins/demo/plugin.yaml"
git -C "$_p4_hm_ws" add package.json plugins/demo/plugin.yaml
git -C "$_p4_hm_ws" commit -m "init" >/dev/null

# Stage CLI edit while leaving unstaged working-tree edits in plugins/demo/plugin.yaml
printf 'echo cli\n' > "$_p4_hm_ws/rnex"
git -C "$_p4_hm_ws" add rnex
printf 'name: demo\nversion: 1.0.0\ndescription: unstaged edit\n' > "$_p4_hm_ws/plugins/demo/plugin.yaml"
set +e
(cd "$_p4_hm_ws" && git commit -m "feat: partial stage guard" >/dev/null 2>&1)
_p4_hc_rc=$?
set -e
if [ "$_p4_hc_rc" -eq 0 ] || ! grep -q "unstaged edit" "$_p4_hm_ws/plugins/demo/plugin.yaml"; then
  fail "R9: pre-commit auto-bumped/staged over unstaged working-tree edits"; exit 1;
fi
pass

if [ "${_STANDALONE_RUN:-0}" -eq 1 ]; then
  report_results
fi
