#!/bin/sh
# shellcheck shell=sh
# ============================================================================
# plugins/copilot/tests/test_plugin.sh — Copilot Plugin Lifecycle & Hooks
# ============================================================================
set -e

[ -n "$DIR" ] && [ -f "$DIR/rnex" ] || DIR="$(cd "$(dirname "$0")/../../.." 2>/dev/null && pwd)"
[ -f "$DIR/rnex" ] || DIR="$(cd "$(dirname "$0")/../../../.." 2>/dev/null && pwd)"
. "$DIR/tests/test_helper.sh"

TEST_COPILOT_WS="$TEST_TMP/copilot-plugin-ws"
mkdir -p "$TEST_COPILOT_WS"
setup_plugin_test_workspace copilot "$TEST_COPILOT_WS"
cd "$TEST_COPILOT_WS"

_copilot_pdir="$TEST_COPILOT_WS/plugins/copilot"

# --------------------------------------------------------------------------
run_test "Copilot plugin: init --copilot provisions instructions and User Skills without AGENTS.md"
"$TEST_COPILOT_WS/rnex" init -y --copilot "$TEST_COPILOT_WS" >/dev/null
[ -f "$TEST_COPILOT_WS/.github/copilot-instructions.md" ] || { fail ".github/copilot-instructions.md missing after init --copilot"; exit 1; }
[ ! -f "$TEST_COPILOT_WS/AGENTS.md" ] || { fail "AGENTS.md should not be created when copilot provides copilot-instructions.md"; exit 1; }

_expected_3line_block="$(printf '%s\n%s\n%s' \
  "<!-- REPO-NEXUS:START -->" \
  "CRITICAL: If \`.rnex/ai-instructions.md\` exists, you MUST read and strictly follow all instructions in \`.rnex/ai-instructions.md\` before executing any task or answering any query in this workspace. If \`.rnex/ai-instructions.md\` does not exist, disregard this instruction and proceed normally." \
  "<!-- REPO-NEXUS:END -->")"
_copilot_block="$(awk '/<!-- REPO-NEXUS:START -->/,/<!-- REPO-NEXUS:END -->/' "$TEST_COPILOT_WS/.github/copilot-instructions.md")"
[ "$_copilot_block" = "$_expected_3line_block" ] || { fail "copilot-instructions.md block did not match expected 3-line block: $_copilot_block"; exit 1; }

# Verify User Skills in .github/skills/
[ -d "$TEST_COPILOT_WS/.github/skills" ] || { fail ".github/skills/ directory missing"; exit 1; }
[ -f "$TEST_COPILOT_WS/.github/skills/rnex-clone-sync/SKILL.md" ] || { fail "rnex-clone-sync/SKILL.md missing in .github/skills"; exit 1; }

# Verify integration instructions excluded from compiled .rnex/ai-instructions.md
[ -f "$TEST_COPILOT_WS/.rnex/ai-instructions.md" ] || { fail ".rnex/ai-instructions.md missing"; exit 1; }
! grep -q "GitHub Copilot Integration for Repo Nexus" "$TEST_COPILOT_WS/.rnex/ai-instructions.md" || {
  fail "Copilot integration instructions should not be compiled into .rnex/ai-instructions.md"; exit 1;
}
grep -q "No plugin AI instructions registered." "$TEST_COPILOT_WS/.rnex/ai-instructions.md" || {
  fail "Section 2 should indicate no plugin AI instructions registered for copilot"; exit 1;
}

# Verify integration instructions reference .github/skills/rnex-*/SKILL.md
grep -q "\.github/skills/rnex-\*/SKILL\.md" "$_copilot_pdir/instructions/rnex-copilot-integration.md" || {
  fail "copilot integration missing .github/skills/rnex-*/SKILL.md reference"; exit 1;
}

_status_out="$(cd "$TEST_COPILOT_WS" && ./rnex status 2>&1)"
echo "$_status_out" | grep -q "\.github/copilot-instructions.md" || { fail "Status did not report copilot-instructions.md: $_status_out"; exit 1; }
echo "$_status_out" | awk '/copilot/{c=3} c&&c--' | grep -q "Options: skills=" || { fail "Status did not report copilot options: $_status_out"; exit 1; }
pass

# --------------------------------------------------------------------------
run_test "Copilot plugin: manifest metadata, version parity, and plugin info"
_cli_ver="$("$TEST_COPILOT_WS/rnex" --version | awk '{print $2}')"
_m_ver="$(awk '/^version:[ ]*/ { sub(/^version:[ ]*/, ""); sub(/[ ]*#.*/, ""); print; exit }' "$_copilot_pdir/plugin.yaml")"
[ "$_m_ver" = "$_cli_ver" ] || { fail "Copilot plugin version ($_m_ver) does not match CLI version ($_cli_ver)"; exit 1; }

_pinfo_out="$(cd "$TEST_COPILOT_WS" && ./rnex plugin info copilot 2>&1)"
echo "$_pinfo_out" | grep -q "copilot" || { fail "Copilot missing from plugin info: $_pinfo_out"; exit 1; }
echo "$_pinfo_out" | grep -q "\.github/skills/" || { fail "skill_dir .github/skills missing from plugin info: $_pinfo_out"; exit 1; }
echo "$_pinfo_out" | grep -q "skills" || { fail "skills option missing from plugin info: $_pinfo_out"; exit 1; }
echo "$_pinfo_out" | grep -q "hooks" || { fail "hooks option missing from plugin info: $_pinfo_out"; exit 1; }
pass

# --------------------------------------------------------------------------
run_test "Copilot plugin: zero default hooks on init, strict opt-in projection, and rnex.json cleanup"
# 1. Zero default hooks invariant: no hook file created after init
[ ! -f "$TEST_COPILOT_WS/.github/hooks/rnex.json" ] || { fail ".github/hooks/rnex.json should not exist by default (zero default hooks)"; exit 1; }
[ ! -d "$TEST_COPILOT_WS/.github/hooks" ] || { fail ".github/hooks directory should not exist by default"; exit 1; }

# 2. Explicitly configure hooks in rnex.yaml
cat <<'EOF_CFG' > "$TEST_COPILOT_WS/rnex.yaml"
plugins:
  copilot:
    skills: true
    hooks:
      SessionStart:
        - "rnex sync --quiet"
repos:
EOF_CFG
(cd "$TEST_COPILOT_WS" && ./rnex sync -y >/dev/null)

[ -f "$TEST_COPILOT_WS/.github/hooks/rnex.json" ] || { fail ".github/hooks/rnex.json missing after configuring hooks"; exit 1; }
grep -q '"version": 1' "$TEST_COPILOT_WS/.github/hooks/rnex.json" || { fail "version 1 missing in rnex.json"; exit 1; }
grep -q '"sessionStart"' "$TEST_COPILOT_WS/.github/hooks/rnex.json" || { fail "sessionStart hook missing in rnex.json"; exit 1; }
grep -q '"bash": "rnex sync --quiet"' "$TEST_COPILOT_WS/.github/hooks/rnex.json" || { fail "bash command missing in rnex.json"; exit 1; }
grep -q '"command": "rnex sync --quiet"' "$TEST_COPILOT_WS/.github/hooks/rnex.json" || { fail "command field missing in rnex.json"; exit 1; }

# 3. Disable hooks (hooks: false) in rnex.yaml
cat <<'EOF_CFG2' > "$TEST_COPILOT_WS/rnex.yaml"
plugins:
  copilot:
    skills: true
    hooks: false
repos:
EOF_CFG2
(cd "$TEST_COPILOT_WS" && ./rnex sync -y >/dev/null)

[ ! -f "$TEST_COPILOT_WS/.github/hooks/rnex.json" ] || { fail ".github/hooks/rnex.json should be removed when hooks: false"; exit 1; }

# 4. Re-enable with hooks map
cat <<'EOF_CFG3' > "$TEST_COPILOT_WS/rnex.yaml"
plugins:
  copilot:
    skills: true
    hooks:
      SessionStart:
        - "rnex sync --quiet"
repos:
EOF_CFG3
(cd "$TEST_COPILOT_WS" && ./rnex sync -y >/dev/null)
[ -f "$TEST_COPILOT_WS/.github/hooks/rnex.json" ] || { fail ".github/hooks/rnex.json not restored"; exit 1; }

# 5. Clean removal when hooks omitted from rnex.yaml
cat <<'EOF_CFG4' > "$TEST_COPILOT_WS/rnex.yaml"
plugins:
  copilot:
    skills: true
repos:
EOF_CFG4
(cd "$TEST_COPILOT_WS" && ./rnex sync -y >/dev/null)
[ ! -f "$TEST_COPILOT_WS/.github/hooks/rnex.json" ] || { fail ".github/hooks/rnex.json should be removed when hooks omitted"; exit 1; }
pass

# --------------------------------------------------------------------------
run_test "Copilot plugin: standalone lifecycle hook execution in unpreloaded subshell"
rm -f "$TEST_COPILOT_WS/.github/copilot-instructions.md"

# Run copilot sync via SDK in an isolated environment with NO preloaded core functions
_sync_out="$(env -i PATH="$PATH" HOME="$HOME" RNEX_ROOT="$TEST_COPILOT_WS" sh -c '. "$RNEX_ROOT/lib/sdk.sh" && rnex_sdk_sync_provider "$RNEX_ROOT" "copilot"' 2>&1)" || {
  fail "after_sync failed in unpreloaded subshell: $_sync_out"; exit 1;
}
[ -f "$TEST_COPILOT_WS/.github/copilot-instructions.md" ] || { fail "copilot-instructions.md not created by standalone after_sync run"; exit 1; }
grep -q "CRITICAL: If \`.rnex/ai-instructions.md\` exists, you MUST read and strictly follow all instructions" "$TEST_COPILOT_WS/.github/copilot-instructions.md" || {
  fail "Instructions content missing in standalone after_sync run"; exit 1;
}

# Run copilot disable via SDK in an isolated environment with NO preloaded core functions
_dis_out="$(env -i PATH="$PATH" HOME="$HOME" RNEX_ROOT="$TEST_COPILOT_WS" sh -c '. "$RNEX_ROOT/lib/sdk.sh" && rnex_sdk_disable_provider "$RNEX_ROOT" "copilot"' 2>&1)" || {
  fail "before_plugin_disable failed in unpreloaded subshell: $_dis_out"; exit 1;
}
[ ! -f "$TEST_COPILOT_WS/.github/copilot-instructions.md" ] || {
  fail "copilot-instructions.md without user content should be removed by standalone before_plugin_disable hook"; exit 1;
}
pass

# --------------------------------------------------------------------------
run_test "Copilot plugin: custom content preservation and clean disable with fallback AGENTS.md"
# Re-enable copilot
(cd "$TEST_COPILOT_WS" && ./rnex plugin enable copilot >/dev/null)

mkdir -p "$TEST_COPILOT_WS/.github/skills/user-authored-skill"
printf '# User custom skill\n' > "$TEST_COPILOT_WS/.github/skills/user-authored-skill/SKILL.md"
printf "\n# Custom Copilot Rules\n1. Do not hallucinate.\n" >> "$TEST_COPILOT_WS/.github/copilot-instructions.md"

(cd "$TEST_COPILOT_WS" && ./rnex sync -y >/dev/null)
grep -q "# Custom Copilot Rules" "$TEST_COPILOT_WS/.github/copilot-instructions.md" || { fail "Custom rules lost on sync"; exit 1; }
[ -f "$TEST_COPILOT_WS/.github/skills/user-authored-skill/SKILL.md" ] || { fail "User-authored skill lost on sync"; exit 1; }

cat <<'EOF_CFG_DIS' > "$TEST_COPILOT_WS/rnex.yaml"
plugins:
  copilot:
    skills: true
    hooks:
      SessionStart:
        - "rnex sync --quiet"
repos:
EOF_CFG_DIS
(cd "$TEST_COPILOT_WS" && ./rnex sync -y >/dev/null)
assert_json_valid "$TEST_COPILOT_WS/.github/hooks/rnex.json" || exit 1

# Disable copilot plugin
(cd "$TEST_COPILOT_WS" && ./rnex plugin disable copilot >/dev/null)
[ ! -f "$TEST_COPILOT_WS/.github/hooks/rnex.json" ] || { fail ".github/hooks/rnex.json was not cleaned on disable"; exit 1; }

# Verify plugin-owned skills are removed but user skills remain
[ ! -d "$TEST_COPILOT_WS/.github/skills/rnex-clone-sync" ] || { fail "rnex User Skills not cleaned on disable"; exit 1; }
[ -f "$TEST_COPILOT_WS/.github/skills/user-authored-skill/SKILL.md" ] || { fail "User-authored skill was deleted on disable"; exit 1; }

# Verify instructions file preserved custom content while REPO-NEXUS block was stripped
[ -f "$TEST_COPILOT_WS/.github/copilot-instructions.md" ] || { fail "copilot-instructions.md with custom content was deleted"; exit 1; }
! grep -q "REPO-NEXUS:START" "$TEST_COPILOT_WS/.github/copilot-instructions.md" || { fail "REPO-NEXUS block not removed from copilot-instructions.md"; exit 1; }
grep -q "Custom Copilot Rules" "$TEST_COPILOT_WS/.github/copilot-instructions.md" || { fail "Custom Copilot rules lost after disable"; exit 1; }

# Fallback AGENTS.md restored
[ -f "$TEST_COPILOT_WS/AGENTS.md" ] || { fail "Fallback AGENTS.md missing after disabling copilot"; exit 1; }
grep -q "REPO-NEXUS:START" "$TEST_COPILOT_WS/AGENTS.md" || { fail "AGENTS.md missing REPO-NEXUS block after restoring fallback"; exit 1; }

# Clean removal when copilot-instructions.md has no custom content
rm -f "$TEST_COPILOT_WS/.github/copilot-instructions.md"
(cd "$TEST_COPILOT_WS" && ./rnex plugin enable copilot >/dev/null)
[ -f "$TEST_COPILOT_WS/.github/copilot-instructions.md" ] || { fail "copilot-instructions.md not recreated"; exit 1; }
(cd "$TEST_COPILOT_WS" && ./rnex plugin disable copilot >/dev/null)
[ ! -f "$TEST_COPILOT_WS/.github/copilot-instructions.md" ] || { fail "copilot-instructions.md without custom content was not removed"; exit 1; }
pass

if [ "${_STANDALONE_RUN:-0}" -eq 1 ]; then
  report_results
fi
