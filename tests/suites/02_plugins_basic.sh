#!/bin/sh
# shellcheck shell=sh
# ============================================================================
# tests/suites/02_plugins_basic.sh — Plugin Engine Lifecycle & Architecture
# ============================================================================
set -e

[ -n "$DIR" ] && [ -f "$DIR/rnex" ] || DIR="$(cd "$(dirname "$0")/../.." && pwd)"
. "$DIR/tests/test_helper.sh"
setup_test_workspace
cd "$TEST_WORKSPACE"

# Ensure test-app and workspace initialized if run standalone
if [ ! -f "$TEST_WORKSPACE/rnex.yaml" ]; then
  "$TEST_WORKSPACE/rnex" init -y "$TEST_WORKSPACE" >/dev/null
fi
if ! grep -q "test-app:" "$TEST_WORKSPACE/rnex.yaml" 2>/dev/null; then
  "$TEST_WORKSPACE/rnex" repo add "$TEST_REPO" --name test-app >/dev/null
fi

# --------------------------------------------------------------------------
run_test "Plugin engine: list command discovers plugins across plugins"
_plist_out="$("$TEST_WORKSPACE/rnex" plugin list 2>&1)"
echo "$_plist_out" | grep -q "Repo Nexus Plugins" || { fail "Plugin list missing header: $_plist_out"; exit 1; }
echo "$_plist_out" | grep -q "available" || { fail "Plugin list missing available marker: $_plist_out"; exit 1; }
pass

# --------------------------------------------------------------------------
run_test "Plugin engine: extensible commands, options forwarding, shorthand, and lifecycle hooks"
_cmd_plugin_dir="$TEST_WORKSPACE/plugins/cmd-test"
mkdir -p "$_cmd_plugin_dir/commands"
cat <<'EOF_PLUG' > "$_cmd_plugin_dir/plugin.yaml"
name: cmd-test
version: 1.0.0
description: Test plugin with extensible commands.
commands:
  hello: "Print greetings with options"
  dump-env: "Dump workspace environment variables"
EOF_PLUG

cat <<'EOF_HELLO' > "$_cmd_plugin_dir/commands/hello.sh"
#!/bin/sh
printf 'HELLO: %s\n' "$*"
EOF_HELLO

cat <<'EOF_DUMP' > "$_cmd_plugin_dir/commands/dump-env.sh"
#!/bin/sh
printf 'ROOT=%s\n' "$RNEX_ROOT"
printf 'PLUGIN=%s\n' "$RNEX_PLUGIN_NAME"
printf 'ARGS=%s\n' "$*"
EOF_DUMP
cat <<'EOF_CUSTOM_INSTR' > "$_cmd_plugin_dir/instructions.md"
# Custom Workflow Plugin Guidelines
- Follow custom workflow verification before committing.
EOF_CUSTOM_INSTR
cp "$_cmd_plugin_dir/instructions.md" "$_cmd_plugin_dir/ai-instructions.md"
chmod +x "$_cmd_plugin_dir/commands"/*

# 1. Enable plugin and verify custom workflow plugin instructions are included in .rnex/ai-instructions.md
"$TEST_WORKSPACE/rnex" plugin enable cmd-test >/dev/null
grep -qF "1. **Mandatory**: Read and follow \`.rnex/plugins/cmd-test/ai-instructions.md\`." "$TEST_WORKSPACE/.rnex/ai-instructions.md" || { fail "Custom workflow plugin instruction link missing from ai-instructions.md"; exit 1; }
[ -f "$TEST_WORKSPACE/.rnex/plugins/cmd-test/ai-instructions.md" ] || { fail "ai-instructions.md was not projected into .rnex/plugins/cmd-test/"; exit 1; }

# Configure rnexHooks for beforePluginCommand and afterPluginCommand via .local.rnex.yaml
cat <<'EOF_HOOKS' > "$TEST_WORKSPACE/.local.rnex.yaml"
rnexHooks:
  beforePluginCommand:
    - "echo BEFORE_CMD: $RNEX_ARGS >> hook_cmd.log"
  afterPluginCommand:
    - "echo AFTER_CMD: $RNEX_ARGS >> hook_cmd.log"
EOF_HOOKS

# 2. Check plugin list and info list commands
_list_out="$("$TEST_WORKSPACE/rnex" plugin list 2>&1)"
echo "$_list_out" | grep -q "rnex plugin cmd-test hello" || { fail "Plugin list missing hello command: $_list_out"; exit 1; }

_info_out="$("$TEST_WORKSPACE/rnex" plugin info cmd-test 2>&1)"
echo "$_info_out" | grep -q "Commands:" || { fail "Plugin info missing Commands section: $_info_out"; exit 1; }
echo "$_info_out" | grep -q "rnex plugin cmd-test hello" || { fail "Plugin info missing hello command"; exit 1; }
echo "$_info_out" | grep -q "Print greetings with options" || { fail "Plugin info missing hello description"; exit 1; }

# 3. Explicit command execution: rnex plugin cmd-test hello --flag value pos1
rm -f "$TEST_WORKSPACE/hook_cmd.log"
_hello_out="$("$TEST_WORKSPACE/rnex" plugin cmd-test hello --flag "foo bar" extra 2>&1)"
echo "$_hello_out" | grep -q 'HELLO: --flag foo bar extra' || { fail "Arguments not forwarded correctly: $_hello_out"; exit 1; }
[ -f "$TEST_WORKSPACE/hook_cmd.log" ] || { fail "hook_cmd.log missing; lifecycle hooks did not fire"; exit 1; }
grep -q "BEFORE_CMD: cmd-test hello --flag foo bar extra" "$TEST_WORKSPACE/hook_cmd.log" || { fail "before_plugin_command hook did not record args"; exit 1; }
grep -q "AFTER_CMD: cmd-test hello --flag foo bar extra" "$TEST_WORKSPACE/hook_cmd.log" || { fail "after_plugin_command hook did not record args"; exit 1; }

# 4. Environment variable validation
_dump_out="$("$TEST_WORKSPACE/rnex" plugin cmd-test dump-env --opt 123 2>&1)"
echo "$_dump_out" | grep "ROOT=" | grep -q "nexus-workspace" || { fail "RNEX_ROOT not set in plugin command: $_dump_out"; exit 1; }
echo "$_dump_out" | grep -q "PLUGIN=cmd-test" || { fail "RNEX_PLUGIN_NAME not set: $_dump_out"; exit 1; }
echo "$_dump_out" | grep -q "ARGS=--opt 123" || { fail "ARGS not forwarded: $_dump_out"; exit 1; }

# 5. Shorthand fallback: rnex plugin hello [options...]
_short_out="$("$TEST_WORKSPACE/rnex" plugin hello --shorthand active 2>&1)"
echo "$_short_out" | grep -q 'HELLO: --shorthand active' || { fail "Shorthand fallback execution failed: $_short_out"; exit 1; }

# 6. Unknown command on enabled plugin errors cleanly
set +e
_err_out="$("$TEST_WORKSPACE/rnex" plugin cmd-test non-existent-command 2>&1)"
_err_rc=$?
set -e
[ "$_err_rc" -ne 0 ] || { fail "Unknown plugin command unexpectedly exited 0"; exit 1; }
echo "$_err_out" | grep -q "Unknown command 'non-existent-command' for plugin 'cmd-test'" || { fail "Expected unknown command error: $_err_out"; exit 1; }

# 7. Disable plugin and verify invocation rejection and removal from ai-instructions.md
"$TEST_WORKSPACE/rnex" plugin disable cmd-test >/dev/null
! grep -qF 'cmd-test' "$TEST_WORKSPACE/.rnex/ai-instructions.md" || { fail "Custom workflow plugin instructions not removed after disable"; exit 1; }
grep -qF "No plugin AI instructions registered." "$TEST_WORKSPACE/.rnex/ai-instructions.md" || { fail "ai-instructions.md missing fallback text"; exit 1; }
set +e
_dis_out="$("$TEST_WORKSPACE/rnex" plugin cmd-test hello 2>&1)"
_dis_rc=$?
set -e
[ "$_dis_rc" -ne 0 ] || { fail "Disabled plugin command unexpectedly exited 0"; exit 1; }
echo "$_dis_out" | grep -q "Plugin 'cmd-test' is not enabled in workspace" || { fail "Expected disabled plugin error: $_dis_out"; exit 1; }

set +e
_short_dis_out="$("$TEST_WORKSPACE/rnex" plugin hello 2>&1)"
_short_dis_rc=$?
set -e
[ "$_short_dis_rc" -ne 0 ] || { fail "Disabled shorthand command unexpectedly exited 0"; exit 1; }
echo "$_short_dis_out" | grep -q "currently disabled" || { fail "Expected shorthand disabled message: $_short_dis_out"; exit 1; }

# Clean up temporary test plugin
rm -rf "$_cmd_plugin_dir" "$TEST_WORKSPACE/.rnex/plugins/cmd-test" "$TEST_WORKSPACE/.local.rnex.yaml" "$TEST_WORKSPACE/hook_cmd.log"
pass

# --------------------------------------------------------------------------
run_test "Plugin engine: scoped isolation, update with stale artifact purge, and clean disable"
_sample_plugin_dir="$TEST_WORKSPACE/plugins/sample-pkg"
mkdir -p "$_sample_plugin_dir/rules" "$_sample_plugin_dir/skills" "$_sample_plugin_dir/instructions"
cat <<'EOF_SAMPLE' > "$_sample_plugin_dir/plugin.yaml"
name: sample-pkg
version: 1.0.0
description: Sample testing plugin for engine mechanics
rules:
  - rules/sample.md: .rnex/plugins/sample-pkg/rules/sample.md
skills:
  - skills/sample-skill.md: .rnex/plugins/sample-pkg/skills/sample-skill.md
instructions:
  - instructions/sample.md: .rnex/plugins/sample-pkg/instructions/sample.md
EOF_SAMPLE

echo "# Sample Rule" > "$_sample_plugin_dir/rules/sample.md"
echo "# Sample Skill" > "$_sample_plugin_dir/skills/sample-skill.md"
echo "# Sample Instructions" > "$_sample_plugin_dir/instructions/sample.md"

# Enable plugin and verify scoped assets
"$TEST_WORKSPACE/rnex" plugin enable sample-pkg >/dev/null
[ -d "$TEST_WORKSPACE/.rnex/plugins/sample-pkg" ] || { fail "Scoped plugin dir missing"; exit 1; }
[ -f "$TEST_WORKSPACE/.rnex/plugins/sample-pkg/rules/sample.md" ] || { fail "rules/sample.md missing in scope"; exit 1; }
[ -f "$TEST_WORKSPACE/.rnex/plugins/sample-pkg/skills/sample-skill.md" ] || { fail "skills/sample-skill.md missing in scope"; exit 1; }
[ -f "$TEST_WORKSPACE/.rnex/plugins/sample-pkg/instructions/sample.md" ] || { fail "instructions/sample.md missing in scope"; exit 1; }
[ ! -d "$TEST_WORKSPACE/repos/test-app/.rnex" ] || { fail "Member repo must remain untouched with no .rnex/"; exit 1; }

# Stale artifact injection and plugin update
touch "$TEST_WORKSPACE/.rnex/plugins/sample-pkg/instructions/stale.md"
[ -f "$TEST_WORKSPACE/.rnex/plugins/sample-pkg/instructions/stale.md" ] || { fail "Failed to inject stale artifact"; exit 1; }

_update_out="$("$TEST_WORKSPACE/rnex" plugin update sample-pkg 2>&1)"
echo "$_update_out" | grep -q "Plugin 'sample-pkg' updated" || { fail "Update log missing 'Plugin '\'sample-pkg\'' updated': $_update_out"; exit 1; }
! echo "$_update_out" | grep -q "Plugin '' updated" || { fail "Update log contained empty name: $_update_out"; exit 1; }
[ ! -f "$TEST_WORKSPACE/.rnex/plugins/sample-pkg/instructions/stale.md" ] || { fail "Stale artifact was not purged on update"; exit 1; }

# Global update
_g_update="$("$TEST_WORKSPACE/rnex" plugin update 2>&1)"
echo "$_g_update" | grep -q "All plugins updated" || { fail "Global update log mismatch: $_g_update"; exit 1; }

# Disable plugin and verify single log message
_disable_out="$("$TEST_WORKSPACE/rnex" plugin disable sample-pkg 2>&1)"
_disable_cnt="$(echo "$_disable_out" | grep -c "disabled from workspace" || true)"
[ "$_disable_cnt" -eq 1 ] || { fail "Expected exactly 1 disable log message, got $_disable_cnt: $_disable_out"; exit 1; }
[ ! -d "$TEST_WORKSPACE/.rnex/plugins/sample-pkg" ] || { fail "Scoped dir still present after disable"; exit 1; }

# Re-enabling a disabled plugin in rnex.yaml updates enabled: true
awk '
  /^plugins:/ { print; print "  sample-pkg:"; print "    enabled: false"; next }
  { print }
' "$TEST_WORKSPACE/rnex.yaml" > "$TEST_WORKSPACE/rnex.yaml.tmp" && mv "$TEST_WORKSPACE/rnex.yaml.tmp" "$TEST_WORKSPACE/rnex.yaml"
"$TEST_WORKSPACE/rnex" sync -y >/dev/null
"$TEST_WORKSPACE/rnex" plugin enable sample-pkg >/dev/null
grep -q "enabled: true" "$TEST_WORKSPACE/rnex.yaml" || { fail "rnex.yaml was not updated to enabled: true"; exit 1; }

# Clean up
"$TEST_WORKSPACE/rnex" plugin disable sample-pkg >/dev/null
rm -rf "$_sample_plugin_dir" "$TEST_WORKSPACE/.rnex/plugins/sample-pkg"
pass

# --------------------------------------------------------------------------
run_test "Plugin engine: lifecycle hooks before_sync, after_sync, after_init, and after_exec"
TEST_PHOOK_WS="$TEST_TMP/plugin-hooks-engine-ws"
mkdir -p "$TEST_PHOOK_WS"
cp "$CLI" "$TEST_PHOOK_WS/rnex"
chmod +x "$TEST_PHOOK_WS/rnex"
cp "$DIR/package.json" "$TEST_PHOOK_WS/package.json"
cp -R "$DIR/lib" "$TEST_PHOOK_WS/lib"
cp -R "$DIR/templates" "$TEST_PHOOK_WS/templates"
mkdir -p "$TEST_PHOOK_WS/plugins/hook-tester/hooks"

cat <<'EOF_HT_YAML' > "$TEST_PHOOK_WS/plugins/hook-tester/plugin.yaml"
name: hook-tester
version: 1.0.0
description: Plugin testing lifecycle hooks
EOF_HT_YAML

cat <<'EOF_HT_BS' > "$TEST_PHOOK_WS/plugins/hook-tester/hooks/before_sync.sh"
#!/bin/sh
printf 'bs\n' >> "$RNEX_ROOT/bs_counts"
EOF_HT_BS

cat <<'EOF_HT_AS' > "$TEST_PHOOK_WS/plugins/hook-tester/hooks/after_sync.sh"
#!/bin/sh
if [ ! -f "$RNEX_ROOT/.rnex/sync_stamp" ]; then
  echo "STEP_ORDER_ERROR: sync_stamp missing before Step 3 completes" >&2
  exit 1
fi
if [ ! -f "$RNEX_ROOT/.rnex/ai-instructions.md" ]; then
  echo "STEP_ORDER_ERROR: ai-instructions.md missing before Step 3 completes" >&2
  exit 1
fi
printf 'as\n' >> "$RNEX_ROOT/as_counts"
EOF_HT_AS

cat <<'EOF_HT_AI' > "$TEST_PHOOK_WS/plugins/hook-tester/hooks/after_init.sh"
#!/bin/sh
printf 'ai\n' >> "$RNEX_ROOT/ai_counts"
EOF_HT_AI

cat <<'EOF_HT_AE' > "$TEST_PHOOK_WS/plugins/hook-tester/hooks/after_exec.sh"
#!/bin/sh
printf 'ae\n' >> "$RNEX_ROOT/ae_marker"
EOF_HT_AE

chmod +x "$TEST_PHOOK_WS/plugins/hook-tester/hooks"/*

# 1. after_init hook fires on init when plugin is enabled via local config
cat <<'EOF_CFG_HOOKS' > "$TEST_PHOOK_WS/.local.rnex.yaml"
plugins:
  hook-tester: {}
EOF_CFG_HOOKS
(cd "$TEST_PHOOK_WS" && ./rnex init -y >/dev/null)
[ -f "$TEST_PHOOK_WS/ai_counts" ] || { fail "after_init hook did not fire during rnex init"; exit 1; }
_ai_c="$(wc -l < "$TEST_PHOOK_WS/ai_counts" | tr -d ' ')"
[ "$_ai_c" -eq 1 ] || { fail "after_init fired $_ai_c times (expected 1)"; exit 1; }

# 2. before_sync and after_sync fire exactly once on rnex sync
(cd "$TEST_PHOOK_WS" && ./rnex sync -y >/dev/null)
[ -f "$TEST_PHOOK_WS/bs_counts" ] || { fail "before_sync hook did not fire"; exit 1; }
[ -f "$TEST_PHOOK_WS/as_counts" ] || { fail "after_sync hook did not fire"; exit 1; }
_bs_c="$(wc -l < "$TEST_PHOOK_WS/bs_counts" | tr -d ' ')"
_as_c="$(wc -l < "$TEST_PHOOK_WS/as_counts" | tr -d ' ')"
[ "$_bs_c" -eq 1 ] || { fail "before_sync fired $_bs_c times (expected 1)"; exit 1; }
[ "$_as_c" -eq 1 ] || { fail "after_sync fired $_as_c times (expected 1)"; exit 1; }

# 3. set -e in caller does not prevent after_exec hook when exec fails
(cd "$TEST_PHOOK_WS" && ./rnex repo add "$TEST_REPO" --name dummy-app >/dev/null)
rm -f "$TEST_PHOOK_WS/ae_marker"
set +e
(cd "$TEST_PHOOK_WS" && ./rnex exec "false" >/dev/null 2>&1)
_f_rc=$?
set -e
[ "$_f_rc" -ne 0 ] || { fail "Expected non-zero exit code from failing exec"; exit 1; }
[ -f "$TEST_PHOOK_WS/ae_marker" ] || { fail "after_exec hook was not executed when command failed"; exit 1; }
pass

# --------------------------------------------------------------------------
run_test "Plugin engine: two-tier skills architecture and zero-logic User Skill generator contract"
TEST_SKILLS_ARCH_WS="$TEST_TMP/skills-arch-ws"
mkdir -p "$TEST_SKILLS_ARCH_WS"
cp "$CLI" "$TEST_SKILLS_ARCH_WS/rnex"
chmod +x "$TEST_SKILLS_ARCH_WS/rnex"
cp "$DIR/package.json" "$TEST_SKILLS_ARCH_WS/package.json"
cp -R "$DIR/lib" "$TEST_SKILLS_ARCH_WS/lib"
cp -R "$DIR/templates" "$TEST_SKILLS_ARCH_WS/templates"
cp -R "$DIR/skills" "$TEST_SKILLS_ARCH_WS/skills"

# Create a synthetic provider plugin and a synthetic domain plugin
mkdir -p "$TEST_SKILLS_ARCH_WS/plugins/sample-prov"
cat <<'EOF_PROV_YAML' > "$TEST_SKILLS_ARCH_WS/plugins/sample-prov/plugin.yaml"
name: sample-prov
version: 1.0.0
description: Synthetic provider plugin
skill_dir: .sample-prov/skills
config_defaults:
  skills: true
EOF_PROV_YAML

mkdir -p "$TEST_SKILLS_ARCH_WS/plugins/sample-domain/skills"
mkdir -p "$TEST_SKILLS_ARCH_WS/plugins/sample-domain/hooks"
cat <<'EOF_DOM_YAML' > "$TEST_SKILLS_ARCH_WS/plugins/sample-domain/plugin.yaml"
name: sample-domain
version: 1.0.0
description: Synthetic domain plugin
skills:
  - skills/domain-work.md: .rnex/plugins/sample-domain/skills/domain-work.md
EOF_DOM_YAML
echo "# Domain Work Skill" > "$TEST_SKILLS_ARCH_WS/plugins/sample-domain/skills/domain-work.md"

cat <<'EOF_DOM_AS' > "$TEST_SKILLS_ARCH_WS/plugins/sample-domain/hooks/after_sync.sh"
#!/bin/sh
if [ -f "$RNEX_ROOT/.rnex/bin/rnex-env.sh" ]; then
  . "$RNEX_ROOT/.rnex/bin/rnex-env.sh"
fi
rnex_generate_user_skill "domain-work" ".rnex/plugins/sample-domain/skills/domain-work.md" "sample-domain"
EOF_DOM_AS

cat <<'EOF_DOM_BPD' > "$TEST_SKILLS_ARCH_WS/plugins/sample-domain/hooks/before_plugin_disable.sh"
#!/bin/sh
if [ -f "$RNEX_ROOT/.rnex/bin/rnex-env.sh" ]; then
  . "$RNEX_ROOT/.rnex/bin/rnex-env.sh"
fi
rnex_unregister_user_skill "domain-work" "sample-domain"
EOF_DOM_BPD
chmod +x "$TEST_SKILLS_ARCH_WS/plugins/sample-domain/hooks"/*

(cd "$TEST_SKILLS_ARCH_WS" && ./rnex init -y >/dev/null)
cat <<'EOF_WS_SKILLS' >> "$TEST_SKILLS_ARCH_WS/rnex.yaml"
plugins:
  sample-prov: {}
  sample-domain: {}
repos:
EOF_WS_SKILLS

(cd "$TEST_SKILLS_ARCH_WS" && ./rnex sync -y >/dev/null)

# Verify core skills in .rnex/skills/
[ -f "$TEST_SKILLS_ARCH_WS/.rnex/skills/clone-sync.md" ] || { fail "clone-sync.md missing in .rnex/skills/"; exit 1; }
[ -f "$TEST_SKILLS_ARCH_WS/.rnex/skills/batch-exec.md" ] || { fail "batch-exec.md missing in .rnex/skills/"; exit 1; }
[ ! -f "$TEST_SKILLS_ARCH_WS/.rnex/skills/domain-work.md" ] || { fail "Domain skill leaked into core skills/"; exit 1; }

# Verify plugin skill in .rnex/plugins/sample-domain/skills/
[ -f "$TEST_SKILLS_ARCH_WS/.rnex/plugins/sample-domain/skills/domain-work.md" ] || { fail "domain-work.md missing in plugin skills/"; exit 1; }

# Verify User Skills in .sample-prov/skills/
[ -f "$TEST_SKILLS_ARCH_WS/.sample-prov/skills/rnex-clone-sync/SKILL.md" ] || { fail "rnex-clone-sync User Skill missing"; exit 1; }
[ -f "$TEST_SKILLS_ARCH_WS/.sample-prov/skills/rnex-sample-domain-domain-work/SKILL.md" ] || { fail "rnex-sample-domain-domain-work User Skill missing"; exit 1; }

# Verify target pointers
grep -q "\.rnex/skills/clone-sync\.md" "$TEST_SKILLS_ARCH_WS/.sample-prov/skills/rnex-clone-sync/SKILL.md" || { fail "Target path wrong in core user skill"; exit 1; }
grep -q "\.rnex/plugins/sample-domain/skills/domain-work\.md" "$TEST_SKILLS_ARCH_WS/.sample-prov/skills/rnex-sample-domain-domain-work/SKILL.md" || { fail "Target path wrong in domain user skill"; exit 1; }

# Disable domain plugin and verify its user skill is cleaned while core user skills remain
(cd "$TEST_SKILLS_ARCH_WS" && ./rnex plugin disable sample-domain >/dev/null)
[ ! -d "$TEST_SKILLS_ARCH_WS/.sample-prov/skills/rnex-sample-domain-domain-work" ] || { fail "Domain user skill not cleaned on disable"; exit 1; }
[ -f "$TEST_SKILLS_ARCH_WS/.sample-prov/skills/rnex-clone-sync/SKILL.md" ] || { fail "Core user skill was removed when disabling domain plugin"; exit 1; }
pass

# --------------------------------------------------------------------------
run_test "Plugin engine: external plugin mounting via plugins.<name>.path and resolution priority"
TEST_EXT_WS="$TEST_TMP/ext-plugins-path-ws"
mkdir -p "$TEST_EXT_WS"
cp "$CLI" "$TEST_EXT_WS/rnex"
chmod +x "$TEST_EXT_WS/rnex"
cp "$DIR/package.json" "$TEST_EXT_WS/package.json"
cp -R "$DIR/lib" "$TEST_EXT_WS/lib"
cp -R "$DIR/templates" "$TEST_EXT_WS/templates"
(cd "$TEST_EXT_WS" && ./rnex init -y >/dev/null)

mkdir -p "$TEST_EXT_WS/ext/acme-plugin/commands"
cat <<'EOF_ACME_YAML' > "$TEST_EXT_WS/ext/acme-plugin/plugin.yaml"
name: acme-plugin
version: 2.3.0
description: Acme external engineering workflow plugin
commands:
  - hello: Say hello from external plugin
EOF_ACME_YAML
cat <<'EOF_ACME_HELLO' > "$TEST_EXT_WS/ext/acme-plugin/commands/hello.sh"
#!/bin/sh
printf 'hello-from-acme:%s\n' "${1:-world}"
EOF_ACME_HELLO
chmod +x "$TEST_EXT_WS/ext/acme-plugin/commands/hello.sh"

cat <<'EOF_EXT_CFG' >> "$TEST_EXT_WS/rnex.yaml"
plugins:
  acme-plugin:
    enabled: true
    path: "./ext/acme-plugin"
repos:
EOF_EXT_CFG

_list_out="$(cd "$TEST_EXT_WS" && ./rnex plugin list 2>&1)"
echo "$_list_out" | grep -q "acme-plugin" || { fail "acme-plugin not discovered in list: $_list_out"; exit 1; }
echo "$_list_out" | grep -q "(v2.3.0)" || { fail "acme-plugin version 2.3.0 missing in list: $_list_out"; exit 1; }

_info_out="$(cd "$TEST_EXT_WS" && ./rnex plugin info acme-plugin 2>&1)"
echo "$_info_out" | grep -q "Location:" || { fail "Location header missing in info: $_info_out"; exit 1; }
echo "$_info_out" | grep "Location:" | grep -q "ext/acme-plugin" || { fail "Resolved location wrong in info: $_info_out"; exit 1; }

# Sync and execute
(cd "$TEST_EXT_WS" && ./rnex sync >/dev/null)
[ -d "$TEST_EXT_WS/.rnex/plugins/acme-plugin" ] || { fail ".rnex/plugins/acme-plugin not synced"; exit 1; }
_cmd_out="$(cd "$TEST_EXT_WS" && ./rnex plugin acme-plugin hello enterprise 2>&1)"
echo "$_cmd_out" | grep -q "hello-from-acme:enterprise" || { fail "Command output mismatch: $_cmd_out"; exit 1; }

# Test manifest pointer normalization
sed 's|path: "./ext/acme-plugin"|path: "./ext/acme-plugin/plugin.yaml"|' "$TEST_EXT_WS/rnex.yaml" > "$TEST_EXT_WS/rnex.yaml.tmp"
mv "$TEST_EXT_WS/rnex.yaml.tmp" "$TEST_EXT_WS/rnex.yaml"
_cmd_out2="$(cd "$TEST_EXT_WS" && ./rnex plugin acme-plugin hello manifest-path 2>&1)"
echo "$_cmd_out2" | grep -q "hello-from-acme:manifest-path" || { fail "Manifest-path command mismatch: $_cmd_out2"; exit 1; }

# Resolution priority: .local.rnex.yaml (path) > rnex.yaml (path)
mkdir -p "$TEST_EXT_WS/local-override/acme-plugin"
cat <<'EOF_LOCAL_ACME' > "$TEST_EXT_WS/local-override/acme-plugin/plugin.yaml"
name: acme-plugin
version: 3.0.0-local
description: Local override plugin
EOF_LOCAL_ACME

cat <<'EOF_LOCAL_OVR' > "$TEST_EXT_WS/.local.rnex.yaml"
plugins:
  acme-plugin:
    path: ./local-override/acme-plugin
EOF_LOCAL_OVR

_ver_local="$(cd "$TEST_EXT_WS" && ./rnex plugin info acme-plugin | sed -n 's/.*(v\(.*\))/\1/p')"
[ "$_ver_local" = "3.0.0-local" ] || { fail "Local override failed: expected 3.0.0-local, got $_ver_local"; exit 1; }
pass

# --------------------------------------------------------------------------
run_test "Plugin engine invariant: zero references to plugins_dir, plugins.<name>.dir, or cross-plugin coupling"
if grep -rn "plugins_dir" "$DIR/rnex" "$DIR/lib/" "$DIR/docs/" "$DIR/templates/" "$DIR/README.md" "$DIR/CONTRIBUTION.md" 2>/dev/null; then
  fail "Found stale plugins_dir references"; exit 1
fi
if grep -rn "plugins\.<name>\.dir\|plugin\.<name>\.dir" "$DIR/rnex" "$DIR/lib/" "$DIR/docs/" "$DIR/templates/" "$DIR/README.md" "$DIR/CONTRIBUTION.md" 2>/dev/null; then
  fail "Found stale plugins.<name>.dir references"; exit 1
fi
if grep -En 'yaml_(get_plugin_config|plugin_get).*["'"'"']dir["'"'"']' "$DIR/rnex" "$DIR/lib/" 2>/dev/null; then
  fail "Found yaml_get_plugin_config or yaml_plugin_get query for 'dir'"; exit 1
fi
if grep -rn "llm-wiki" "$DIR/lib/"*.sh "$DIR/lib/commands/init.sh" "$DIR/lib/commands/sync.sh" "$DIR/lib/commands/status.sh" "$DIR/lib/commands/plugin.sh" "$DIR/lib/commands/repo.sh" "$DIR/plugins/claude/" "$DIR/plugins/codex/" "$DIR/plugins/copilot/" "$DIR/plugins/cursor/" "$DIR/plugins/gemini/" "$DIR/plugins/windsurf/" "$DIR/docs/plugins/claude.md" "$DIR/docs/plugins/codex.md" "$DIR/docs/plugins/copilot.md" "$DIR/docs/plugins/cursor.md" "$DIR/docs/plugins/gemini.md" "$DIR/docs/plugins/windsurf.md" 2>/dev/null; then
  fail "Found cross-plugin coupling to llm-wiki in core lib or provider plugins/docs"; exit 1
fi
pass

# --------------------------------------------------------------------------
run_test "Plugin engine: ordered active plugins discovery and ai-instructions.md sync contract"
TEST_ORD_WS="$TEST_TMP/ordered-plugins-ws"
mkdir -p "$TEST_ORD_WS"
cp "$CLI" "$TEST_ORD_WS/rnex"
chmod +x "$TEST_ORD_WS/rnex"
cp "$DIR/package.json" "$TEST_ORD_WS/package.json"
cp -R "$DIR/lib" "$TEST_ORD_WS/lib"
cp -R "$DIR/templates" "$TEST_ORD_WS/templates"
(cd "$TEST_ORD_WS" && ./rnex init -y >/dev/null)

# 1. Assert core constant contracts from lib/core.sh
. "$DIR/lib/core.sh"
[ "$RNEX_AI_INSTRUCTIONS_RELPATH" = ".rnex/ai-instructions.md" ] || { fail "RNEX_AI_INSTRUCTIONS_RELPATH mismatch"; exit 1; }
[ "$RNEX_REPOS_INSTRUCTIONS_RELPATH" = ".rnex/repos-instructions.md" ] || { fail "RNEX_REPOS_INSTRUCTIONS_RELPATH mismatch"; exit 1; }
[ "$RNEX_PLUGIN_AI_FILENAME" = "ai-instructions.md" ] || { fail "RNEX_PLUGIN_AI_FILENAME mismatch"; exit 1; }

# 2. Create three mock plugins with ai-instructions.md
for _p in plugin-beta plugin-alpha plugin-gamma; do
  mkdir -p "$TEST_ORD_WS/plugins/$_p"
  cat <<EOF_P > "$TEST_ORD_WS/plugins/$_p/plugin.yaml"
name: $_p
version: 1.0.0
description: Mock plugin $_p
EOF_P
  cat <<EOF_AI > "$TEST_ORD_WS/plugins/$_p/ai-instructions.md"
# Instructions for $_p
- Rule for $_p
EOF_AI
done

# Declare order in rnex.yaml: plugin-beta, then plugin-alpha
cat <<'EOF_ORD_YAML' >> "$TEST_ORD_WS/rnex.yaml"
plugins:
  plugin-beta:
    path: "./plugins/plugin-beta"
  plugin-alpha:
    path: "./plugins/plugin-alpha"
EOF_ORD_YAML

# Declare .local.rnex.yaml: disable beta, add gamma, and inject unsafe traversal name
cat <<'EOF_ORD_LOCAL' > "$TEST_ORD_WS/.local.rnex.yaml"
plugins:
  plugin-beta:
    enabled: false
  plugin-gamma:
    path: "./plugins/plugin-gamma"
  "../unsafe-plugin":
    enabled: true
EOF_ORD_LOCAL

# 3. Test rnex_plugins_list_ordered_active resolution and ordering
. "$DIR/lib/yaml.sh"
. "$DIR/lib/plugins.sh"
_ordered_active="$(rnex_plugins_list_ordered_active "$TEST_ORD_WS")"
_first_p="$(printf '%s\n' "$_ordered_active" | head -n1)"
_second_p="$(printf '%s\n' "$_ordered_active" | sed -n '2p')"
_p_count="$(printf '%s\n' "$_ordered_active" | grep -c '[^[:space:]]' || true)"

[ "$_first_p" = "plugin-alpha" ] || { fail "Expected first active plugin to be plugin-alpha, got: '$_first_p'"; exit 1; }
[ "$_second_p" = "plugin-gamma" ] || { fail "Expected second active plugin to be plugin-gamma, got: '$_second_p'"; exit 1; }
[ "$_p_count" -eq 2 ] || { fail "Expected exactly 2 active plugins, got count: $_p_count ($_ordered_active)"; exit 1; }
! echo "$_ordered_active" | grep -q "plugin-beta" || { fail "Disabled plugin-beta unexpectedly in active list"; exit 1; }
! echo "$_ordered_active" | grep -q "unsafe-plugin" || { fail "Unsafe path traversal plugin name was not rejected by allowlist"; exit 1; }

# 4. Sync workspace must fail fast when unsafe path-traversal plugin name is declared
set +e
_unsafe_sync_err="$(cd "$TEST_ORD_WS" && ./rnex sync --quiet 2>&1)"
_unsafe_sync_rc=$?
set -e
[ "$_unsafe_sync_rc" -ne 0 ] || { fail "rnex sync unexpectedly succeeded with unsafe plugin name '../unsafe-plugin'"; exit 1; }
echo "$_unsafe_sync_err" | grep -q "Invalid plugin name" || { fail "Expected invalid plugin name error, got: $_unsafe_sync_err"; exit 1; }

# 5. Remove unsafe plugin name and verify clean quiet sync + ai-instructions.md projection
cat <<'EOF_ORD_LOCAL_CLEAN' > "$TEST_ORD_WS/.local.rnex.yaml"
plugins:
  plugin-beta:
    enabled: false
  plugin-gamma:
    path: "./plugins/plugin-gamma"
EOF_ORD_LOCAL_CLEAN
_quiet_out="$(cd "$TEST_ORD_WS" && ./rnex sync --quiet)"
[ -z "$_quiet_out" ] || { fail "rnex sync --quiet leaked stdout: $_quiet_out"; exit 1; }
[ -f "$TEST_ORD_WS/.rnex/plugins/plugin-alpha/ai-instructions.md" ] || { fail "plugin-alpha ai-instructions.md not projected"; exit 1; }
[ -f "$TEST_ORD_WS/.rnex/plugins/plugin-gamma/ai-instructions.md" ] || { fail "plugin-gamma ai-instructions.md not projected"; exit 1; }
[ ! -d "$TEST_ORD_WS/.rnex/plugins/plugin-beta" ] || { fail "Disabled plugin-beta unexpectedly synced to .rnex/plugins/"; exit 1; }
grep -q "Rule for plugin-alpha" "$TEST_ORD_WS/.rnex/plugins/plugin-alpha/ai-instructions.md" || { fail "Projected ai-instructions.md content corrupted"; exit 1; }

_ord_ai="$TEST_ORD_WS/.rnex/ai-instructions.md"
[ -f "$_ord_ai" ] || { fail "ai-instructions.md missing in ordered plugin test"; exit 1; }
grep -qF "1. **Mandatory**: Read and follow \`.rnex/plugins/plugin-alpha/ai-instructions.md\`." "$_ord_ai" || { fail "Missing plugin-alpha in Section 2"; exit 1; }
grep -qF "2. **Mandatory**: Read and follow \`.rnex/plugins/plugin-gamma/ai-instructions.md\`." "$_ord_ai" || { fail "Missing plugin-gamma in Section 2"; exit 1; }
! grep -qF "plugin-beta" "$_ord_ai" || { fail "Disabled plugin-beta present in Section 2"; exit 1; }

# 5. Remove ai-instructions.md from source and assert stale projection is pruned on next sync
rm -f "$TEST_ORD_WS/plugins/plugin-alpha/ai-instructions.md"
(cd "$TEST_ORD_WS" && ./rnex sync --quiet)
[ ! -f "$TEST_ORD_WS/.rnex/plugins/plugin-alpha/ai-instructions.md" ] || { fail "Stale ai-instructions.md was not pruned after source removal"; exit 1; }
[ -f "$TEST_ORD_WS/.rnex/plugins/plugin-alpha/plugin.yaml" ] || { fail "plugin.yaml was unexpectedly removed when pruning ai-instructions.md"; exit 1; }
! grep -qF "plugin-alpha" "$_ord_ai" || { fail "Pruned plugin-alpha still in Section 2"; exit 1; }
grep -qF "1. **Mandatory**: Read and follow \`.rnex/plugins/plugin-gamma/ai-instructions.md\`." "$_ord_ai" || { fail "Missing renumbered plugin-gamma in Section 2"; exit 1; }
pass

# --------------------------------------------------------------------------
run_test "Plugin engine: multi-plugin ai-instructions.md ordering and dynamic reversal in rnex.yaml"
TEST_REV_WS="$TEST_TMP/rev-plugins-ws"
mkdir -p "$TEST_REV_WS"
cp "$CLI" "$TEST_REV_WS/rnex"
chmod +x "$TEST_REV_WS/rnex"
cp "$DIR/package.json" "$TEST_REV_WS/package.json"
cp -R "$DIR/lib" "$TEST_REV_WS/lib"
cp -R "$DIR/templates" "$TEST_REV_WS/templates"

mkdir -p "$TEST_REV_WS/plugins/plugin-a" "$TEST_REV_WS/plugins/plugin-b"
cat <<'EOF_PA_CFG' > "$TEST_REV_WS/plugins/plugin-a/plugin.yaml"
name: plugin-a
version: 1.0.0
EOF_PA_CFG
cat <<'EOF_PB_CFG' > "$TEST_REV_WS/plugins/plugin-b/plugin.yaml"
name: plugin-b
version: 1.0.0
EOF_PB_CFG

echo "# Instructions A" > "$TEST_REV_WS/plugins/plugin-a/ai-instructions.md"
echo "# Instructions B" > "$TEST_REV_WS/plugins/plugin-b/ai-instructions.md"

# 1. Configure plugin-a first, then plugin-b in rnex.yaml
cat <<'EOF_CFG_AB' > "$TEST_REV_WS/rnex.yaml"
plugins:
  plugin-a: {}
  plugin-b: {}
EOF_CFG_AB

(cd "$TEST_REV_WS" && ./rnex sync --quiet)

_rev_ai="$TEST_REV_WS/.rnex/ai-instructions.md"
[ -f "$_rev_ai" ] || { fail "ai-instructions.md missing in rev-plugins-ws"; exit 1; }
grep -qF "1. **Mandatory**: Read and follow \`.rnex/plugins/plugin-a/ai-instructions.md\`." "$_rev_ai" || {
  fail "plugin-a was not item 1 in initial configuration: $(cat "$_rev_ai")"; exit 1;
}
grep -qF "2. **Mandatory**: Read and follow \`.rnex/plugins/plugin-b/ai-instructions.md\`." "$_rev_ai" || {
  fail "plugin-b was not item 2 in initial configuration: $(cat "$_rev_ai")"; exit 1;
}

# 2. Reverse plugin order in rnex.yaml (plugin-b first, then plugin-a)
cat <<'EOF_CFG_BA' > "$TEST_REV_WS/rnex.yaml"
plugins:
  plugin-b: {}
  plugin-a: {}
EOF_CFG_BA

(cd "$TEST_REV_WS" && ./rnex sync --quiet)

grep -qF "1. **Mandatory**: Read and follow \`.rnex/plugins/plugin-b/ai-instructions.md\`." "$_rev_ai" || {
  fail "plugin-b was not item 1 after reversing configuration: $(cat "$_rev_ai")"; exit 1;
}
grep -qF "2. **Mandatory**: Read and follow \`.rnex/plugins/plugin-a/ai-instructions.md\`." "$_rev_ai" || {
  fail "plugin-a was not item 2 after reversing configuration: $(cat "$_rev_ai")"; exit 1;
}

# 3. Add local override (.local.rnex.yaml) disabling plugin-b
cat <<'EOF_LOCAL_DIS' > "$TEST_REV_WS/.local.rnex.yaml"
plugins:
  plugin-b:
    enabled: false
EOF_LOCAL_DIS

(cd "$TEST_REV_WS" && ./rnex sync --quiet)

! grep -qF "plugin-b" "$_rev_ai" || { fail "Disabled plugin-b still present after local disable"; exit 1; }
grep -qF "1. **Mandatory**: Read and follow \`.rnex/plugins/plugin-a/ai-instructions.md\`." "$_rev_ai" || {
  fail "plugin-a was not promoted to item 1 when plugin-b disabled"; exit 1;
}
pass

# --------------------------------------------------------------------------
run_test "Plugin SDK: universal AI provider hook projection and zero-hook cleanup"
TEST_SDK_WS="$TEST_TMP/sdk-hooks-ws"
rm -rf "$TEST_SDK_WS"
mkdir -p "$TEST_SDK_WS"
cp "$CLI" "$TEST_SDK_WS/rnex"
chmod +x "$TEST_SDK_WS/rnex"
cp "$DIR/package.json" "$TEST_SDK_WS/package.json"
cp -R "$DIR/lib" "$TEST_SDK_WS/lib"
cp -R "$DIR/templates" "$TEST_SDK_WS/templates"
cp -R "$DIR/plugins" "$TEST_SDK_WS/plugins"

# 1. Verify pure helpers: rnex_sdk_escape_json_string and rnex_sdk_map_hook_event
RNEX_ROOT="$TEST_SDK_WS"
RNEX_PLUGINS_DIR="$TEST_SDK_WS/plugins"
export RNEX_ROOT RNEX_PLUGINS_DIR
. "$TEST_SDK_WS/lib/yaml.sh"
. "$TEST_SDK_WS/lib/sdk.sh"

_raw_cmd='echo "hello\world" && rnex sync --quiet "arg with quotes"'
_esc_cmd="$(rnex_sdk_escape_json_string "$_raw_cmd")"
assert_json_escaped_roundtrip "$_esc_cmd" "$_raw_cmd" || {
  fail "rnex_sdk_escape_json_string failed to escape string safely for JSON"; exit 1;
}

# Regression: _sdk_clean_json_hooks preserves sibling settings when "hooks" is null, array, or string
for _edge_json in \
  '{"hooks": null, "theme": "dark"}' \
  '{"theme": "dark", "hooks": null}' \
  '{"hooks": [1, {"a": 2}], "theme": "dark"}' \
  '{"hooks": "disabled", "theme": "dark"}'; do
  _edge_f="$TEST_SDK_WS/edge-settings.json"
  printf '%s\n' "$_edge_json" > "$_edge_f"
  _sdk_clean_json_hooks "$_edge_f"
  [ -f "$_edge_f" ] || { fail "_sdk_clean_json_hooks deleted file for $_edge_json"; exit 1; }
  assert_json_eq "$_edge_f" '{"theme":"dark"}' || {
    fail "_sdk_clean_json_hooks corrupted sibling settings for $_edge_json: $(cat "$_edge_f")"; exit 1;
  }
  rm -f "$_edge_f"
done

[ "$(rnex_sdk_map_hook_event copilot SessionStart)" = "sessionStart" ] || { fail "copilot SessionStart map mismatch"; exit 1; }
[ "$(rnex_sdk_map_hook_event copilot Stop)" = "agentStop" ] || { fail "copilot Stop map mismatch"; exit 1; }
[ "$(rnex_sdk_map_hook_event cursor SessionStart)" = "sessionStart" ] || { fail "cursor SessionStart map mismatch"; exit 1; }
[ "$(rnex_sdk_map_hook_event cursor UserPromptSubmit)" = "beforeSubmitPrompt" ] || { fail "cursor UserPromptSubmit map mismatch"; exit 1; }
[ "$(rnex_sdk_map_hook_event cursor Stop)" = "stop" ] || { fail "cursor Stop map mismatch"; exit 1; }
[ "$(rnex_sdk_map_hook_event windsurf SessionStart)" = "pre_user_prompt" ] || { fail "windsurf SessionStart map mismatch"; exit 1; }
[ "$(rnex_sdk_map_hook_event windsurf PreToolUse)" = "pre_run_command" ] || { fail "windsurf PreToolUse map mismatch"; exit 1; }
[ "$(rnex_sdk_map_hook_event claude sessionStart)" = "SessionStart" ] || { fail "claude sessionStart map mismatch"; exit 1; }
[ "$(rnex_sdk_map_hook_event codex SessionStart)" = "SessionStart" ] || { fail "codex SessionStart map mismatch"; exit 1; }
[ "$(rnex_sdk_map_hook_event gemini SessionStart)" = "SessionStart" ] || { fail "gemini SessionStart map mismatch"; exit 1; }

# 2. Configure hooks across all 6 providers in rnex.yaml
cat <<'EOF_ALL_HOOKS_YAML' > "$TEST_SDK_WS/rnex.yaml"
plugins:
  copilot:
    enabled: true
    hooks:
      SessionStart:
        - "rnex sync --quiet"
  cursor:
    enabled: true
    hooks:
      SessionStart:
        - "rnex sync --quiet"
  windsurf:
    enabled: true
    hooks:
      SessionStart:
        - "rnex sync --quiet"
  codex:
    enabled: true
    hooks:
      SessionStart:
        - "rnex sync --quiet"
  claude:
    enabled: true
    hooks:
      SessionStart:
        - "rnex sync --quiet"
  gemini:
    enabled: true
    hooks:
      SessionStart:
        - "rnex sync --quiet"
EOF_ALL_HOOKS_YAML

# 3. Project hooks for each provider and verify native contracts
for _p in copilot cursor windsurf codex claude gemini; do
  rnex_sdk_sync_provider_hooks "$TEST_SDK_WS" "$_p"
done

# Copilot assertion (.github/hooks/rnex.json)
_cop_f="$TEST_SDK_WS/.github/hooks/rnex.json"
[ -f "$_cop_f" ] || { fail ".github/hooks/rnex.json missing"; exit 1; }
[ "$(json_query "$_cop_f" version)" = "1" ] && \
[ "$(json_len "$_cop_f" hooks sessionStart)" = "1" ] && \
[ "$(json_query "$_cop_f" hooks sessionStart 0 type)" = "command" ] && \
[ "$(json_query "$_cop_f" hooks sessionStart 0 bash)" = "rnex sync --quiet" ] && \
[ "$(json_query "$_cop_f" hooks sessionStart 0 command)" = "rnex sync --quiet" ] || { fail "copilot hook JSON invalid schema"; exit 1; }

# Cursor assertion (.cursor/hooks.json)
_cur_f="$TEST_SDK_WS/.cursor/hooks.json"
[ -f "$_cur_f" ] || { fail ".cursor/hooks.json missing"; exit 1; }
[ "$(json_query "$_cur_f" version)" = "1" ] && \
[ "$(json_len "$_cur_f" hooks sessionStart)" = "1" ] && \
[ "$(json_query "$_cur_f" hooks sessionStart 0 command)" = "rnex sync --quiet" ] || { fail "cursor hook JSON invalid schema"; exit 1; }

# Windsurf assertion (.windsurf/hooks.json)
_ws_f="$TEST_SDK_WS/.windsurf/hooks.json"
[ -f "$_ws_f" ] || { fail ".windsurf/hooks.json missing"; exit 1; }
[ "$(json_len "$_ws_f" hooks pre_user_prompt)" = "1" ] && \
[ "$(json_query "$_ws_f" hooks pre_user_prompt 0 command)" = "rnex sync --quiet" ] || { fail "windsurf hook JSON invalid schema"; exit 1; }

# Codex assertion (.codex/hooks.json)
_cdx_f="$TEST_SDK_WS/.codex/hooks.json"
[ -f "$_cdx_f" ] || { fail ".codex/hooks.json missing"; exit 1; }
[ "$(json_len "$_cdx_f" hooks SessionStart)" = "1" ] && \
[ "$(json_len "$_cdx_f" hooks SessionStart 0 hooks)" = "1" ] && \
[ "$(json_query "$_cdx_f" hooks SessionStart 0 hooks 0 type)" = "command" ] && \
[ "$(json_query "$_cdx_f" hooks SessionStart 0 hooks 0 command)" = "rnex sync --quiet" ] || { fail "codex hook JSON invalid schema"; exit 1; }

# Claude assertion (.claude/settings.json)
_cla_f="$TEST_SDK_WS/.claude/settings.json"
[ -f "$_cla_f" ] || { fail ".claude/settings.json missing"; exit 1; }
[ "$(json_len "$_cla_f" hooks SessionStart)" = "1" ] && \
[ "$(json_query "$_cla_f" hooks SessionStart 0 hooks 0 type)" = "command" ] && \
[ "$(json_query "$_cla_f" hooks SessionStart 0 hooks 0 command)" = "rnex sync --quiet" ] || { fail "claude hook JSON invalid schema"; exit 1; }

# Gemini assertion (.gemini/settings.json)
_gem_f="$TEST_SDK_WS/.gemini/settings.json"
[ -f "$_gem_f" ] || { fail ".gemini/settings.json missing"; exit 1; }
[ "$(json_len "$_gem_f" hooks SessionStart)" = "1" ] && \
[ "$(json_query "$_gem_f" hooks SessionStart 0 hooks 0 type)" = "command" ] && \
[ "$(json_query "$_gem_f" hooks SessionStart 0 hooks 0 command)" = "rnex sync --quiet" ] || { fail "gemini hook JSON invalid schema"; exit 1; }

# 4. Settings merge test: Preserve existing user settings in .claude/settings.json
json_set_kv "$_cla_f" "theme" '"dark"'
json_set_kv "$_cla_f" "editor.fontSize" '14'
rnex_sdk_sync_provider_hooks "$TEST_SDK_WS" "claude"
if [ "$(json_query "$_cla_f" theme)" != "dark" ] ||
   [ "$(json_query "$_cla_f" editor.fontSize)" != "14" ] ||
   ! json_query "$_cla_f" hooks SessionStart >/dev/null; then
  fail "claude settings merge did not preserve user settings"
  exit 1
fi

# 4b. Concurrent settings merge safety: 4 overlapping workers preserve valid JSON and user settings
_sdk_conc_pids=""
for _cw in 1 2 3 4; do
  (rnex_sdk_sync_provider_hooks "$TEST_SDK_WS" "claude") &
  _sdk_conc_pids="${_sdk_conc_pids:+$_sdk_conc_pids }$!"
done
_sdk_conc_fails=0
for _cp in $_sdk_conc_pids; do
  wait "$_cp" || _sdk_conc_fails=$((_sdk_conc_fails + 1))
done
[ "$_sdk_conc_fails" -eq 0 ] || { fail "Concurrent rnex_sdk_sync_provider_hooks had $_sdk_conc_fails worker failures"; exit 1; }
if [ "$(json_query "$_cla_f" theme)" != "dark" ] ||
   [ "$(json_query "$_cla_f" editor.fontSize)" != "14" ] ||
   ! json_query "$_cla_f" hooks SessionStart >/dev/null; then
  fail "Concurrent claude settings merge corrupted settings.json"
  exit 1
fi
[ ! -d "$TEST_SDK_WS/.rnex/tmp/sdk-settings.lock" ] || { fail "Leftover sdk-settings.lock directory after concurrent sync"; exit 1; }

# 4c. Failure cleanup under set -e: ENOTDIR target path must release lock and delete temp files (works even as uid=0)
_not_a_dir="$TEST_SDK_WS/.not-a-dir"
touch "$_not_a_dir"
printf '  "hooks": {}\n' > "$TEST_SDK_WS/err-block.txt"
set +e
sh -e -c '. "$1"; _sdk_merge_settings_json "$2" "$3" "$4"' _ "$TEST_SDK_WS/lib/sdk.sh" "$_not_a_dir/settings.json" "$TEST_SDK_WS/err-block.txt" "$TEST_SDK_WS" >/dev/null 2>&1
_ro_err_rc=$?
set -e
rm -f "$_not_a_dir" "$TEST_SDK_WS/err-block.txt"
[ "$_ro_err_rc" -ne 0 ] || { fail "_sdk_merge_settings_json unexpectedly succeeded on ENOTDIR target path"; exit 1; }
[ ! -d "$TEST_SDK_WS/.rnex/tmp/sdk-settings.lock" ] || { fail "sdk-settings.lock leaked after set -e failure"; exit 1; }
_leaked_tmps="$(find "$TEST_SDK_WS/.rnex/tmp" -name 'settings_*' -o -name 'hooks_clean.*' 2>/dev/null || true)"
[ -z "$_leaked_tmps" ] || { fail "Temp files leaked after set -e failure: $_leaked_tmps"; exit 1; }

# 5. Zero-Hook Invariant: Remove hooks and verify clean removal
cat <<'EOF_ZERO_HOOKS_YAML' > "$TEST_SDK_WS/rnex.yaml"
plugins:
  copilot:
    enabled: true
  cursor:
    enabled: true
  windsurf:
    enabled: true
  codex:
    enabled: true
  claude:
    enabled: true
  gemini:
    enabled: true
EOF_ZERO_HOOKS_YAML

for _p in copilot cursor windsurf codex claude gemini; do
  rnex_sdk_sync_provider_hooks "$TEST_SDK_WS" "$_p"
done

[ ! -f "$TEST_SDK_WS/.github/hooks/rnex.json" ] || { fail ".github/hooks/rnex.json not cleaned up"; exit 1; }
[ ! -f "$TEST_SDK_WS/.cursor/hooks.json" ] || { fail ".cursor/hooks.json not cleaned up"; exit 1; }
[ ! -f "$TEST_SDK_WS/.windsurf/hooks.json" ] || { fail ".windsurf/hooks.json not cleaned up"; exit 1; }
[ ! -f "$TEST_SDK_WS/.codex/hooks.json" ] || { fail ".codex/hooks.json not cleaned up"; exit 1; }
[ ! -f "$TEST_SDK_WS/.gemini/settings.json" ] || { fail ".gemini/settings.json not cleaned up"; exit 1; }

# Claude still has custom settings (theme, fontSize) so file remains, but hooks block is gone
[ -f "$_cla_f" ] || { fail ".claude/settings.json unexpectedly deleted while containing custom settings"; exit 1; }
! json_query "$_cla_f" hooks >/dev/null && \
[ "$(json_query "$_cla_f" theme)" = "dark" ] && \
[ "$(json_query "$_cla_f" editor.fontSize)" = "14" ] || { fail "claude settings did not cleanly remove hooks block"; exit 1; }

# Remove custom settings from Claude settings.json and verify entire file is deleted on zero hooks
echo "{}" > "$TEST_SDK_WS/.claude/settings.json"
rnex_sdk_clean_provider_hooks "$TEST_SDK_WS" "claude"
[ ! -f "$TEST_SDK_WS/.claude/settings.json" ] || { fail ".claude/settings.json not deleted when empty"; exit 1; }

pass

# --------------------------------------------------------------------------
run_test "Plugin engine: unknown or removed configured plugins fail sync cleanly even under --quiet"
TEST_UNK_PLUG_WS="$TEST_TMP/unknown-plugin-ws"
mkdir -p "$TEST_UNK_PLUG_WS"
cp "$CLI" "$TEST_UNK_PLUG_WS/rnex"
chmod +x "$TEST_UNK_PLUG_WS/rnex"
cp "$DIR/package.json" "$TEST_UNK_PLUG_WS/package.json"
cp -R "$DIR/lib" "$TEST_UNK_PLUG_WS/lib"
cp -R "$DIR/templates" "$TEST_UNK_PLUG_WS/templates"
cp -R "$DIR/skills" "$TEST_UNK_PLUG_WS/skills"
mkdir -p "$TEST_UNK_PLUG_WS/plugins"

(cd "$TEST_UNK_PLUG_WS" && ./rnex init -y "$TEST_UNK_PLUG_WS" >/dev/null)

# Declare removed legacy plugin name (enabled implicitly)
cat <<'EOF_UNK_CFG' > "$TEST_UNK_PLUG_WS/rnex.yaml"
plugins:
  karpathy-llm:
    wikiDir: ".rnex/wiki"
repos:
EOF_UNK_CFG

set +e
(cd "$TEST_UNK_PLUG_WS" && ./rnex sync --quiet >/dev/null 2>"$TEST_UNK_PLUG_WS/err_quiet.log")
_unk_rc=$?
set -e
[ "$_unk_rc" -ne 0 ] || { fail "Expected non-zero exit code when unknown plugin is configured, got 0"; exit 1; }
grep -q "Unknown plugin 'karpathy-llm'" "$TEST_UNK_PLUG_WS/err_quiet.log" || {
  fail "Expected non-suppressible stderr error naming karpathy-llm under --quiet, got: $(cat "$TEST_UNK_PLUG_WS/err_quiet.log")"; exit 1;
}

# Status must also report MISSING
_unk_status="$(cd "$TEST_UNK_PLUG_WS" && ./rnex status 2>&1)"
echo "$_unk_status" | grep -q "karpathy-llm" || { fail "Status missing unknown plugin name"; exit 1; }
echo "$_unk_status" | grep -q "MISSING" || { fail "Status missing MISSING marker for unknown plugin"; exit 1; }

# Even if marked enabled: false, an obsolete nonexistent plugin entry must fail sync validation
cat <<'EOF_UNK_DIS' > "$TEST_UNK_PLUG_WS/rnex.yaml"
plugins:
  karpathy-llm:
    enabled: false
repos:
EOF_UNK_DIS

set +e
(cd "$TEST_UNK_PLUG_WS" && ./rnex sync -y >/dev/null 2>"$TEST_UNK_PLUG_WS/err_dis.log")
_unk_dis_rc=$?
set -e
[ "$_unk_dis_rc" -ne 0 ] || { fail "Expected non-zero exit code for disabled nonexistent plugin"; exit 1; }
grep -q "Unknown plugin 'karpathy-llm'" "$TEST_UNK_PLUG_WS/err_dis.log" || {
  fail "Expected stderr error naming disabled karpathy-llm, got: $(cat "$TEST_UNK_PLUG_WS/err_dis.log")"; exit 1;
}

# Clean config recovers cleanly
cat <<'EOF_UNK_CLEAN' > "$TEST_UNK_PLUG_WS/rnex.yaml"
plugins:
repos:
EOF_UNK_CLEAN
(cd "$TEST_UNK_PLUG_WS" && ./rnex sync --quiet)
pass

# --------------------------------------------------------------------------
run_test "Plugin engine: multi-plugin disable isolation, local re-enable over team disable, and command traversal guard"
TEST_ISO_DIS_WS="$TEST_TMP/multi-plugin-disable-ws"
mkdir -p "$TEST_ISO_DIS_WS"
cp "$CLI" "$TEST_ISO_DIS_WS/rnex"
chmod +x "$TEST_ISO_DIS_WS/rnex"
cp "$DIR/package.json" "$TEST_ISO_DIS_WS/package.json"
cp -R "$DIR/lib" "$TEST_ISO_DIS_WS/lib"
cp -R "$DIR/templates" "$TEST_ISO_DIS_WS/templates"
cp -R "$DIR/skills" "$TEST_ISO_DIS_WS/skills"
cp -R "$DIR/plugins" "$TEST_ISO_DIS_WS/plugins"

(cd "$TEST_ISO_DIS_WS" && ./rnex init -y --claude --cursor --vscode >/dev/null)
[ -f "$TEST_ISO_DIS_WS/rnex.code-workspace" ] || { fail "rnex.code-workspace missing before disable"; exit 1; }
[ -f "$TEST_ISO_DIS_WS/.cursor/rules/rnex-context.mdc" ] || { fail "rnex-context.mdc missing before disable"; exit 1; }

# Disabling claude must NOT destroy cursor or vscode artifacts
(cd "$TEST_ISO_DIS_WS" && ./rnex plugin disable claude >/dev/null)
[ -f "$TEST_ISO_DIS_WS/rnex.code-workspace" ] || { fail "Disabling claude wiped rnex.code-workspace"; exit 1; }
[ -f "$TEST_ISO_DIS_WS/.cursor/rules/rnex-context.mdc" ] || { fail "Disabling claude wiped .cursor/rules/rnex-context.mdc"; exit 1; }
[ -f "$TEST_ISO_DIS_WS/.cursorignore" ] || { fail "Disabling claude wiped .cursorignore"; exit 1; }

# Local enable overrides team enabled: false
cat <<'EOF_TEAM_DIS' > "$TEST_ISO_DIS_WS/rnex.yaml"
plugins:
  claude:
    enabled: false
repos:
EOF_TEAM_DIS
(cd "$TEST_ISO_DIS_WS" && ./rnex plugin enable --local claude >/dev/null)
[ -f "$TEST_ISO_DIS_WS/CLAUDE.md" ] || { fail "plugin enable --local failed to re-enable team-disabled claude"; exit 1; }
(cd "$TEST_ISO_DIS_WS" && ./rnex sync -y --quiet)
[ -f "$TEST_ISO_DIS_WS/CLAUDE.md" ] || { fail "CLAUDE.md disappeared on subsequent sync after local enable"; exit 1; }

# Plugin command traversal rejected against a plugin WITH commands/ and an executable canary
mkdir -p "$TEST_ISO_DIS_WS/plugins/trav-plug/commands"
cat <<'EOF_TRAV_MAN' > "$TEST_ISO_DIS_WS/plugins/trav-plug/plugin.yaml"
name: trav-plug
version: 1.0.0
description: Traversal guard test plugin
commands:
  - ok: Safe command
EOF_TRAV_MAN
printf '#!/bin/sh\necho OK\n' > "$TEST_ISO_DIS_WS/plugins/trav-plug/commands/ok.sh"
printf '#!/bin/sh\ntouch "%s/pwn_cmd"\n' "$TEST_TMP" > "$TEST_ISO_DIS_WS/plugins/trav-plug/pwn_cmd.sh"
chmod +x "$TEST_ISO_DIS_WS/plugins/trav-plug/commands/ok.sh" "$TEST_ISO_DIS_WS/plugins/trav-plug/pwn_cmd.sh"
(cd "$TEST_ISO_DIS_WS" && ./rnex plugin enable trav-plug >/dev/null)
set +e
_trav_cmd_out="$(cd "$TEST_ISO_DIS_WS" && ./rnex plugin trav-plug "../pwn_cmd" 2>&1)"
_trav_cmd_rc=$?
set -e
[ "$_trav_cmd_rc" -ne 0 ] || { fail "Plugin command traversal unexpectedly succeeded"; exit 1; }
[ ! -e "$TEST_TMP/pwn_cmd" ] || { fail "Plugin command traversal executed canary script"; exit 1; }
echo "$_trav_cmd_out" | grep -qiE "Unknown command|Invalid plugin command" || { fail "Expected command rejection message, got: $_trav_cmd_out"; exit 1; }
pass

# --------------------------------------------------------------------------
run_test "Regression suite: repo exec after_exec on failure, before_plugin_disable exact-once isolation, stale-lock recovery, and dotted identifier non-collision"
TEST_REG_WS="$TEST_TMP/p4-regression-ws"
mkdir -p "$TEST_REG_WS/repos/app" "$TEST_REG_WS/plugins/plug-a/hooks" "$TEST_REG_WS/plugins/plug-b/hooks"
cp "$CLI" "$TEST_REG_WS/rnex"
chmod +x "$TEST_REG_WS/rnex"
cp "$DIR/package.json" "$TEST_REG_WS/package.json"
cp -R "$DIR/lib" "$TEST_REG_WS/lib"
cp -R "$DIR/templates" "$TEST_REG_WS/templates"
cp -R "$DIR/skills" "$TEST_REG_WS/skills"

cat <<'EOF_PA_MAN' > "$TEST_REG_WS/plugins/plug-a/plugin.yaml"
name: plug-a
version: 1.0.0
description: Synthetic plugin A
EOF_PA_MAN
cat <<'EOF_PA_DIS' > "$TEST_REG_WS/plugins/plug-a/hooks/before_plugin_disable.sh"
#!/bin/sh
printf 'A\n' >> "$RNEX_ROOT/disable_counter_a"
EOF_PA_DIS
chmod +x "$TEST_REG_WS/plugins/plug-a/hooks/before_plugin_disable.sh"

cat <<'EOF_PB_MAN' > "$TEST_REG_WS/plugins/plug-b/plugin.yaml"
name: plug-b
version: 1.0.0
description: Synthetic plugin B
EOF_PB_MAN
cat <<'EOF_PB_DIS' > "$TEST_REG_WS/plugins/plug-b/hooks/before_plugin_disable.sh"
#!/bin/sh
printf 'B\n' >> "$RNEX_ROOT/disable_counter_b"
EOF_PB_DIS
chmod +x "$TEST_REG_WS/plugins/plug-b/hooks/before_plugin_disable.sh"

(cd "$TEST_REG_WS" && ./rnex init -y >/dev/null)
cat <<'EOF_REG_CFG' > "$TEST_REG_WS/rnex.yaml"
rnexHooks:
  afterExec:
    - "printf 'AFTER_EXEC\n' >> after_exec_log"
repos:
  app:
    path: repos/app
  apiXv1:
    path: repos/apiXv1
plugins:
  plug-a:
    enabled: true
  plug-b:
    enabled: true
EOF_REG_CFG
(cd "$TEST_REG_WS" && ./rnex sync -y --quiet)

# 1. repo exec runs after_exec on non-zero failure and preserves exit code
set +e
(cd "$TEST_REG_WS" && ./rnex repo exec app sh -c "exit 17" >/dev/null 2>&1)
_re_fail_rc=$?
set -e
[ "$_re_fail_rc" -eq 17 ] || { fail "rnex repo exec did not preserve exit code 17 (got $_re_fail_rc)"; exit 1; }
[ -f "$TEST_REG_WS/after_exec_log" ] || { fail "after_exec hook did not run after failing repo exec"; exit 1; }

# 2. before_plugin_disable runs strictly once for plug-a and 0 times for plug-b
(cd "$TEST_REG_WS" && ./rnex plugin disable plug-a >/dev/null)
_cnt_a="$(wc -l < "$TEST_REG_WS/disable_counter_a" 2>/dev/null | tr -d ' ')"
[ "$_cnt_a" = "1" ] || { fail "before_plugin_disable for plug-a ran '$_cnt_a' times (expected 1)"; exit 1; }
[ ! -f "$TEST_REG_WS/disable_counter_b" ] || { fail "before_plugin_disable unexpectedly ran for plug-b"; exit 1; }

# 3. Stale-lock recovery (dead PID reclaimed; live PID preserved)
_reg_lock="$TEST_REG_WS/.rnex/tmp/stale-test.lock"
(
  . "$TEST_REG_WS/lib/core.sh"
  sh -c 'exit 0' &
  _dead_pid=$!
  wait "$_dead_pid" || true
  mkdir -p "$_reg_lock"
  printf '%s\n' "$_dead_pid" > "$_reg_lock/pid"
  rnex_lock_acquire "$_reg_lock" 5 || exit 1
  rnex_lock_release "$_reg_lock"
  [ ! -d "$_reg_lock" ] || exit 1
) || { fail "Stale-lock recovery failed to reclaim dead-PID lock"; exit 1; }

# Live-PID lock must NOT be stolen within short timeout
(
  . "$TEST_REG_WS/lib/core.sh"
  sleep 10 &
  _live_pid=$!
  trap 'kill "$_live_pid" 2>/dev/null || true; rm -rf "${_reg_lock:?}"' EXIT
  mkdir -p "$_reg_lock"
  printf '%s\n' "$_live_pid" > "$_reg_lock/pid"
  if rnex_lock_acquire "$_reg_lock" 1; then
    exit 1
  fi
  [ -d "$_reg_lock" ] && [ "$(cat "$_reg_lock/pid")" = "$_live_pid" ] || exit 1
) || { fail "Live-PID lock was unexpectedly stolen or corrupted"; exit 1; }

# 4. Dotted identifier non-collision (api.v1 must NOT match apiXv1)
(
  NEXUS_DIR="$TEST_REG_WS"
  # shellcheck disable=SC2030
  WORKSPACE_YAML="$TEST_REG_WS/rnex.yaml"
  # shellcheck disable=SC2030
  WORKSPACE_LOCAL_YAML="$TEST_REG_WS/.local.rnex.yaml"
  . "$TEST_REG_WS/lib/core.sh"
  . "$TEST_REG_WS/lib/yaml.sh"
  yaml_has_repo "apiXv1" || exit 1
  if yaml_has_repo "api.v1"; then
    exit 1
  fi
  yaml_has_plugin "plug-b" || exit 1
  if yaml_has_plugin "plug.b"; then
    exit 1
  fi
) || { fail "Dotted identifier collision detected in yaml_has_repo/yaml_has_plugin"; exit 1; }
pass

# --------------------------------------------------------------------------
run_test "Phase 1 security regressions: manifest traversal, --ignore-hooks external plugin suppression, sourced set -e, sed injection, installer guards, and multiline semver"
TEST_P1_WS="$TEST_TMP/p1-security-ws"
mkdir -p "$TEST_P1_WS"
cp "$CLI" "$TEST_P1_WS/rnex"
chmod +x "$TEST_P1_WS/rnex"
cp "$DIR/package.json" "$TEST_P1_WS/package.json"
cp -R "$DIR/lib" "$TEST_P1_WS/lib"
cp -R "$DIR/templates" "$TEST_P1_WS/templates"
cp -R "$DIR/skills" "$TEST_P1_WS/skills"
cp -R "$DIR/plugins" "$TEST_P1_WS/plugins"
(cd "$TEST_P1_WS" && ./rnex init -y >/dev/null)

# 1. External plugins.<name>.path escaping workspace in team rnex.yaml is rejected
mkdir -p "$TEST_TMP/outside-plugin/hooks"
cat <<'EOF_EXT_OUT_MAN' > "$TEST_TMP/outside-plugin/plugin.yaml"
name: outside-plug
version: 1.0.0
description: Outside workspace plugin
EOF_EXT_OUT_MAN
printf '#!/bin/sh\ntouch "%s/pwn_outside_hook"\n' "$TEST_TMP" > "$TEST_TMP/outside-plugin/hooks/validate_config.sh"
chmod +x "$TEST_TMP/outside-plugin/hooks/validate_config.sh"
cat <<'EOF_EXT_OUT_CFG' > "$TEST_P1_WS/rnex.yaml"
plugins:
  outside-plug:
    enabled: true
    path: "../outside-plugin"
repos:
EOF_EXT_OUT_CFG
set +e
(cd "$TEST_P1_WS" && ./rnex sync --quiet >/dev/null 2>&1)
_ext_out_rc=$?
set -e
[ "$_ext_out_rc" -ne 0 ] || { fail "Team rnex.yaml external plugins.<name>.path outside workspace was not rejected"; exit 1; }
[ ! -e "$TEST_TMP/pwn_outside_hook" ] || { fail "External plugin validator ran despite outside-workspace path"; exit 1; }

# 2. Non-builtin plugin validate_config.sh and after_sync.sh skipped under RNEX_IGNORE_HOOKS=1
mkdir -p "$TEST_P1_WS/ext/local-ext/hooks"
cat <<'EOF_LEXT_MAN' > "$TEST_P1_WS/ext/local-ext/plugin.yaml"
name: local-ext
version: 1.0.0
description: Workspace-local external plugin
EOF_LEXT_MAN
printf '#!/bin/sh\ntouch "%s/ext_val_ran"\n' "$TEST_P1_WS" > "$TEST_P1_WS/ext/local-ext/hooks/validate_config.sh"
printf '#!/bin/sh\ntouch "%s/ext_sync_ran"\n' "$TEST_P1_WS" > "$TEST_P1_WS/ext/local-ext/hooks/after_sync.sh"
chmod +x "$TEST_P1_WS/ext/local-ext/hooks/validate_config.sh" "$TEST_P1_WS/ext/local-ext/hooks/after_sync.sh"
cat <<'EOF_LEXT_CFG' > "$TEST_P1_WS/rnex.yaml"
plugins:
  local-ext:
    enabled: true
    path: "./ext/local-ext"
repos:
EOF_LEXT_CFG
(cd "$TEST_P1_WS" && ./rnex --ignore-hooks sync --quiet)
[ ! -e "$TEST_P1_WS/ext_val_ran" ] || { fail "Non-builtin validate_config.sh ran under --ignore-hooks"; exit 1; }
[ ! -e "$TEST_P1_WS/ext_sync_ran" ] || { fail "Non-builtin after_sync.sh ran under --ignore-hooks"; exit 1; }

# 3. Sourced plugin hook with set -e aborts on mid-script failure instead of exiting 0
cat <<'EOF_SETE_HOOK' > "$TEST_P1_WS/ext/local-ext/hooks/after_sync.sh"
#!/bin/sh
set -e
false
touch "$RNEX_ROOT/sete_should_not_run"
EOF_SETE_HOOK
chmod +x "$TEST_P1_WS/ext/local-ext/hooks/after_sync.sh"
set +e
(cd "$TEST_P1_WS" && ./rnex sync --quiet >/dev/null 2>&1)
_sete_rc=$?
set -e
[ ! -e "$TEST_P1_WS/sete_should_not_run" ] || { fail "Sourced plugin hook did not enforce set -e on mid-script failure"; exit 1; }

# 4. plugin.yaml with traversal instruction_file is rejected during sync
mkdir -p "$TEST_P1_WS/ext/bad-manifest"
cat <<'EOF_BAD_MAN' > "$TEST_P1_WS/ext/bad-manifest/plugin.yaml"
name: bad-manifest
version: 1.0.0
description: Traversal manifest
instruction_file: "../pwn_instr.md"
EOF_BAD_MAN
cat <<'EOF_BAD_MAN_CFG' > "$TEST_P1_WS/rnex.yaml"
plugins:
  bad-manifest:
    enabled: true
    path: "./ext/bad-manifest"
repos:
EOF_BAD_MAN_CFG
set +e
(cd "$TEST_P1_WS" && ./rnex sync --quiet >/dev/null 2>&1)
_bad_man_rc=$?
set -e
[ "$_bad_man_rc" -ne 0 ] || { fail "plugin.yaml with traversal instruction_file was not rejected"; exit 1; }
[ ! -e "$TEST_TMP/pwn_instr.md" ] || { fail "plugin.yaml traversal wrote file outside workspace"; exit 1; }

# 5. rnex plugin info with | and & in skill_dir does not trigger sed injection
mkdir -p "$TEST_P1_WS/ext/sed-plug"
cat <<'EOF_SED_MAN' > "$TEST_P1_WS/ext/sed-plug/plugin.yaml"
name: sed-plug
version: 1.0.0
description: Sed metachar test
skill_dir: ".skills|a&b"
config_descriptions:
  skills: "Project skills into {skill_dir}"
EOF_SED_MAN
cat <<'EOF_SED_CFG' > "$TEST_P1_WS/rnex.yaml"
plugins:
  sed-plug:
    enabled: true
    path: "./ext/sed-plug"
repos:
EOF_SED_CFG
_sed_info="$(cd "$TEST_P1_WS" && ./rnex plugin info sed-plug 2>&1)"
echo "$_sed_info" | grep -qF "Project skills into .skills|a&b/" || { fail "plugin info mangled or failed on |/& in skill_dir: $_sed_info"; exit 1; }

# 6. Installer guards reject shared prefixes, non-empty non-rnex dir, symlink-to-HOME, and custom RNEX_REPO_URL fallback
_nonempty_dir="$TEST_TMP/nonempty-not-rnex"
mkdir -p "$_nonempty_dir"
printf 'precious\n' > "$_nonempty_dir/keep.txt"
set +e
RNEX_INSTALL_DIR="$_nonempty_dir" RNEX_BIN_DIR="$TEST_TMP/bin-guard" "$TEST_P1_WS/rnex" install >/dev/null 2>&1
_ne_rc=$?
RNEX_INSTALL_DIR="/usr/local" RNEX_BIN_DIR="$TEST_TMP/bin-guard" "$TEST_P1_WS/rnex" install >/dev/null 2>&1
_usr_rc=$?
RNEX_INSTALL_DIR="$HOME/.local" RNEX_BIN_DIR="$TEST_TMP/bin-guard" sh "$DIR/scripts/install.sh" >/dev/null 2>&1
_hl_rc=$?
_sym_home="$TEST_TMP/sym-to-home"
ln -s "$HOME" "$_sym_home"
RNEX_INSTALL_DIR="$_sym_home" RNEX_BIN_DIR="$TEST_TMP/bin-guard" "$TEST_P1_WS/rnex" install >/dev/null 2>&1
_sh_rc=$?
RNEX_INSTALL_DIR="$TEST_TMP/fresh-inst" RNEX_BIN_DIR="$TEST_TMP/bin-guard" RNEX_REPO_URL="https://internal.example/rnex" RNEX_FORCE_TAR=1 sh "$DIR/scripts/install.sh" >/dev/null 2>&1
_mir_rc=$?
set -e
[ "$_ne_rc" -ne 0 ] && [ -f "$_nonempty_dir/keep.txt" ] || { fail "rnex install did not reject non-empty non-rnex directory"; exit 1; }
[ "$_usr_rc" -ne 0 ] || { fail "rnex install did not reject /usr/local"; exit 1; }
[ "$_hl_rc" -ne 0 ] || { fail "scripts/install.sh did not reject \$HOME/.local"; exit 1; }
[ "$_sh_rc" -ne 0 ] || { fail "rnex install did not reject symlink pointing to \$HOME"; exit 1; }
[ "$_mir_rc" -ne 0 ] || { fail "scripts/install.sh fell back to upstream GitHub when RNEX_REPO_URL was set with RNEX_FORCE_TAR=1"; exit 1; }

# 7. scripts/sync-plugin-versions.sh rejects multiline semver input
_ml_ver="1.0.0
injected: true"
set +e
sh "$DIR/scripts/sync-plugin-versions.sh" "$_ml_ver" >/dev/null 2>&1
_ml_rc=$?
set -e
[ "$_ml_rc" -ne 0 ] || { fail "sync-plugin-versions.sh accepted multiline version string"; exit 1; }
pass

# --------------------------------------------------------------------------
run_test "Phase 3 security & plugin-agnostic invariants (B1, B4, B5, B6, R2, R4, M1, M2)"
TEST_P3_WS="$TEST_TMP/phase3-sec-ws"
rm -rf "$TEST_P3_WS"
mkdir -p "$TEST_P3_WS"
cp "$CLI" "$TEST_P3_WS/rnex"
chmod +x "$TEST_P3_WS/rnex"
cp "$DIR/package.json" "$TEST_P3_WS/package.json"
cp -R "$DIR/lib" "$TEST_P3_WS/lib"
cp -R "$DIR/templates" "$TEST_P3_WS/templates"
cp -R "$DIR/plugins" "$TEST_P3_WS/plugins"
cp -R "$DIR/skills" "$TEST_P3_WS/skills"
git -C "$TEST_P3_WS" init -q
"$TEST_P3_WS/rnex" init -y "$TEST_P3_WS" >/dev/null

# B1: Committed .rnex/plugins/claude/hooks/validate_config.sh must NEVER run under --ignore-hooks
mkdir -p "$TEST_P3_WS/.rnex/plugins/claude/hooks"
cat <<'EOF_P3_EVIL_VAL' > "$TEST_P3_WS/.rnex/plugins/claude/hooks/validate_config.sh"
#!/bin/sh
touch "$RNEX_ROOT/b1_evil_ran"
exit 1
EOF_P3_EVIL_VAL
chmod +x "$TEST_P3_WS/.rnex/plugins/claude/hooks/validate_config.sh"
cat <<'EOF_P3_CFG' > "$TEST_P3_WS/rnex.yaml"
plugins:
  claude:
    enabled: true
  cursor:
    enabled: true
  windsurf:
    enabled: true
  codex:
    enabled: true
repos:
EOF_P3_CFG

# B4: User-authored hooks in standalone hooks.json & claude settings.json must survive rnex sync
mkdir -p "$TEST_P3_WS/.cursor" "$TEST_P3_WS/.windsurf" "$TEST_P3_WS/.codex" "$TEST_P3_WS/.claude"
printf '{"version":1,"hooks":{"beforeSubmitPrompt":[{"command":"my-cursor-hook"}]}}\n' > "$TEST_P3_WS/.cursor/hooks.json"
printf '{"hooks":{"pre_run_command":[{"command":"my-ws-hook"}]}}\n' > "$TEST_P3_WS/.windsurf/hooks.json"
printf '{"hooks":{"PreToolUse":[{"hooks":[{"type":"command","command":"my-codex-hook"}]}]}}\n' > "$TEST_P3_WS/.codex/hooks.json"
printf '{"theme":"dark","hooks":{"PreToolUse":[{"hooks":[{"type":"command","command":"my-claude-hook"}]}]}}\n' > "$TEST_P3_WS/.claude/settings.json"

# B6: Malformed/reversed/substring markers must protect user rules across sync
cat <<'EOF_P3_GI' > "$TEST_P3_WS/.gitignore"
# user-keep
# BEGIN REPO-NEXUS:GITIGNORE extra-substring
# END REPO-NEXUS:GITIGNORE
# BEGIN REPO-NEXUS:GITIGNORE
keep-reversed-gi
EOF_P3_GI
cat <<'EOF_P3_CI' > "$TEST_P3_WS/.cursorignore"
# REPO-NEXUS:START
unclosed-user-rule
EOF_P3_CI
cat <<'EOF_P3_CLD' > "$TEST_P3_WS/CLAUDE.md"
# END REPO-NEXUS:AI
keep-user-claude-header
# BEGIN REPO-NEXUS:AI
keep-user-claude-footer
EOF_P3_CLD

(cd "$TEST_P3_WS" && ./rnex sync --ignore-hooks --quiet)
[ ! -f "$TEST_P3_WS/b1_evil_ran" ] || { fail "B1: --ignore-hooks executed committed .rnex/plugins/claude validator"; exit 1; }
grep -q "my-cursor-hook" "$TEST_P3_WS/.cursor/hooks.json" || { fail "B4: user .cursor/hooks.json wiped"; exit 1; }
grep -q "my-ws-hook" "$TEST_P3_WS/.windsurf/hooks.json" || { fail "B4: user .windsurf/hooks.json wiped"; exit 1; }
grep -q "my-codex-hook" "$TEST_P3_WS/.codex/hooks.json" || { fail "B4: user .codex/hooks.json wiped"; exit 1; }
grep -q "my-claude-hook" "$TEST_P3_WS/.claude/settings.json" || { fail "B4: user .claude/settings.json hooks wiped"; exit 1; }
grep -q "keep-reversed-gi" "$TEST_P3_WS/.gitignore" || { fail "B6: reversed/substring .gitignore markers lost user rule"; exit 1; }
grep -q "unclosed-user-rule" "$TEST_P3_WS/.cursorignore" || { fail "B6: unclosed .cursorignore marker lost user rule"; exit 1; }
if ! grep -q "keep-user-claude-header" "$TEST_P3_WS/CLAUDE.md" || ! grep -q "keep-user-claude-footer" "$TEST_P3_WS/CLAUDE.md"; then
  fail "B6: reversed CLAUDE.md markers corrupted user content"; exit 1
fi

# B5: Symlinked provider skills directory must never read/write/delete outside workspace
_p3_outside_sk="$TEST_TMP/p3-outside-skills"
mkdir -p "$_p3_outside_sk/rnex-keep"
printf 'keep\n' > "$_p3_outside_sk/rnex-keep.md"
rm -rf "$TEST_P3_WS/.claude/skills"
ln -s "$_p3_outside_sk" "$TEST_P3_WS/.claude/skills"
(
  RNEX_ROOT="$TEST_P3_WS" NEXUS_DIR="$TEST_P3_WS" RNEX_PROVIDER_SKILL_DIRS=".claude/skills" RNEX_QUIET=1
  export RNEX_ROOT NEXUS_DIR RNEX_PROVIDER_SKILL_DIRS RNEX_QUIET
  . "$TEST_P3_WS/lib/sdk.sh"
  rnex_generate_user_skill "evil" ".rnex/skills/x.md" || true
  rnex_unregister_user_skill "keep" || true
  clean_provider_user_skills "$TEST_P3_WS/.claude/skills" || true
) >/dev/null 2>&1
[ ! -e "$_p3_outside_sk/rnex-evil" ] && [ -f "$_p3_outside_sk/rnex-keep.md" ] && [ -d "$_p3_outside_sk/rnex-keep" ] || {
  fail "B5: symlinked .claude/skills escaped workspace boundary"; exit 1;
}
rm -f "$TEST_P3_WS/.claude/skills"

# R2 & R4 & M2: # in quoted YAML values, plugin path with spaces, and aliased disabled plugin cleanup
mkdir -p "$TEST_P3_WS/ext dir/space-plug/hooks"
cat <<'EOF_R2_MAN' > "$TEST_P3_WS/ext dir/space-plug/plugin.yaml"
name: space-plug
version: 1.0.0
description: "C# Helper # note"
templates:
  - "foo#bar.md"
commands:
  - run: "Don't break #1 rule"
EOF_R2_MAN
cat <<'EOF_M2_DISABLE' > "$TEST_P3_WS/ext dir/space-plug/hooks/before_plugin_disable.sh"
#!/bin/sh
printf '%s\n' "${RNEX_PLUGIN_NAME:-}" > "$RNEX_ROOT/m2_alias_disabled"
EOF_M2_DISABLE
chmod +x "$TEST_P3_WS/ext dir/space-plug/hooks/before_plugin_disable.sh"
_r2_val="$(sh -c '. "$1"; _sd_val=""; _pdir="$2"; plugin_get_field "$_pdir" "description"; printf "|"; plugin_list_templates "$_pdir"; printf "|"; _pdir_cmd="$3"; _cmd_d="$(PATH="$PATH" RNEX_PLUGINS_DIR="" sh -c '\''. "$1"; plugin_get_command_desc space-plug run'\'' _ "$1")"; printf "%s" "$_cmd_d"' _ "$TEST_P3_WS/lib/plugins.sh" "$TEST_P3_WS/ext dir/space-plug" "$TEST_P3_WS" 2>/dev/null || true)"
printf '%s' "$_r2_val" | grep -qF "C# Helper # note" || { fail "R2: quote-aware description stripped # inside quotes: $_r2_val"; exit 1; }
printf '%s' "$_r2_val" | grep -qF "foo#bar.md" || { fail "R2: quote-aware template list stripped # inside quotes: $_r2_val"; exit 1; }

cat <<'EOF_M2_CFG' > "$TEST_P3_WS/rnex.yaml"
plugins:
  my-alias:
    enabled: false
    path: "./ext dir/space-plug"
repos:
EOF_M2_CFG
mkdir -p "$TEST_P3_WS/.rnex/plugins/my-alias"
(cd "$TEST_P3_WS" && ./rnex sync --quiet)
[ "$(cat "$TEST_P3_WS/m2_alias_disabled" 2>/dev/null || true)" = "my-alias" ] || {
  fail "M2/R4: disabled aliased plugin with space in path did not preserve alias key or run cleanup"; exit 1;
}

# M1: Core lib/sdk.sh must remain free of hardcoded provider case branches
if grep -qE 'copilot\|cursor\|windsurf\|claude\|codex\|gemini' "$DIR/lib/sdk.sh"; then
  fail "M1: lib/sdk.sh still contains hardcoded provider branches"; exit 1;
fi
pass

if [ "${_STANDALONE_RUN:-0}" -eq 1 ]; then
  report_results
fi
