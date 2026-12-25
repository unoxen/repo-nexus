#!/bin/sh
# shellcheck shell=sh
# ============================================================================
# tests/unit/sdk.sh — Isolated unit tests for lib/sdk.sh & lib/sdk/*.sh
# ============================================================================
set -e

DIR="$(CDPATH='' cd -- "${0%/*}/../.." 2>/dev/null && pwd -P)"
[ -f "$DIR/lib/sdk.sh" ] || DIR="$(CDPATH='' cd -- "$PWD" && pwd -P)"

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

_SWS="$_T_TMP/ws"
mkdir -p "$_SWS/.rnex/plugins/demo/skills" "$_SWS/.rnex/tmp" "$_SWS/.rnex/skills"
printf 'repos: {}\n' > "$_SWS/rnex.yaml"

# Isolate lib/sdk.sh from core/yaml/repos via bootstrap skip + lightweight stubs
export RNEX_SDK_SKIP_BOOTSTRAP=1 RNEX_ROOT="$_SWS" NEXUS_DIR="$_SWS" RNEX_REPOS_DIR="repos" RNEX_PROVIDER_SKILL_DIRS=".claude/skills"
is_enabled_val() {
  case "$(printf '%s' "${1:-}" | tr '[:upper:]' '[:lower:]')" in
    false|no|0|off|disabled|none) return 1 ;;
    *) return 0 ;;
  esac
}
rnex_lock_acquire() { mkdir -p "${1:?}" 2>/dev/null || true; }
rnex_lock_release() { rm -rf "${1:?}" 2>/dev/null || true; }
rnex_with_lock() { shift 3; "$@"; }
yaml_list_plugin_hooks() { printf 'SessionStart\n'; }
yaml_get_plugin_hook_commands() { printf 'echo hi\n'; }
provider_option_enabled() {
  [ "${STUB_OPT_VAL:-true}" = "true" ]
}
provider_plugin_enabled() { [ "${1:-}" = "demo" ]; }
yaml_list_repos() { printf 'api\n'; }
repo_is_enabled() { return 0; }
repo_is_readonly() { return 1; }
repo_get_workspace_rel_path() { printf 'repos/api'; }
yaml_get_git_ignore() { printf 'dist/\n'; }

# shellcheck source=lib/sdk.sh
. "$DIR/lib/sdk.sh"

run_test "sdk: delimited blocks, ignore rules, frontmatter instructions, and clean removal"
printf '# custom user line\n' > "$_SWS/CLAUDE.md"
merge_rnex_instructions "$_SWS/CLAUDE.md"
if ! grep -q "REPO-NEXUS:START" "$_SWS/CLAUDE.md" || ! grep -q "# custom user line" "$_SWS/CLAUDE.md"; then
  fail "merge_rnex_instructions lost custom content"; exit 1
fi
clean_rnex_instructions "$_SWS/CLAUDE.md"
if [ ! -f "$_SWS/CLAUDE.md" ] || grep -q "REPO-NEXUS:START" "$_SWS/CLAUDE.md" || ! grep -q "# custom user line" "$_SWS/CLAUDE.md"; then
  fail "clean_rnex_instructions failed to preserve user content"; exit 1
fi

ensure_provider_ignore "$_SWS/.demoignore" "Demo ignore"
grep -q '!repos/\*' "$_SWS/.demoignore" || { fail "ensure_provider_ignore missing !repos/*"; exit 1; }
clean_provider_ignore "$_SWS/.demoignore"
[ ! -e "$_SWS/.demoignore" ] || { fail "Empty ignore file not removed on clean"; exit 1; }

_fm='---
alwaysApply: true
---'
rnex_sdk_sync_frontmatter_instructions "$_SWS" ".cursor/rules/rnex-context.mdc" "$_fm"
if [ ! -f "$_SWS/.cursor/rules/rnex-context.mdc" ] || ! grep -q "alwaysApply: true" "$_SWS/.cursor/rules/rnex-context.mdc"; then
  fail "Frontmatter sync failed"; exit 1
fi
rnex_sdk_clean_frontmatter_instructions "$_SWS" ".cursor/rules/rnex-context.mdc" "$_fm"
[ ! -e "$_SWS/.cursor/rules/rnex-context.mdc" ] || { fail "Frontmatter clean left empty rule file"; exit 1; }
pass

run_test "sdk: JSON escaping, hook styles (envelope/flat/dual_command), and merge_settings sibling preservation"
_esc="$(rnex_sdk_escape_json_string 'say "hi"\n\path')"
printf '%s' "$_esc" | grep -q '\\"hi\\"' || { fail "JSON escape failed: $_esc"; exit 1; }

_p_env="$_SWS/.rnex/plugins/demo"
cat <<'EOF_PENV' > "$_p_env/plugin.yaml"
name: demo
hooks_file: .claude/settings.json
hooks_mode: merge_settings
hooks_style: envelope
hooks_events: "SessionStart:SessionStart"
EOF_PENV
printf 'plugins:\n  demo:\n    hooks:\n      SessionStart:\n        - "echo hi"\n' > "$_SWS/rnex.yaml"
mkdir -p "$_SWS/.claude"
printf '{"theme":"dark"}\n' > "$_SWS/.claude/settings.json"
rnex_sdk_sync_provider_hooks "$_SWS" "demo"
if ! grep -Eq '"theme":[[:space:]]*"dark"' "$_SWS/.claude/settings.json" || ! grep -q '"echo hi"' "$_SWS/.claude/settings.json"; then
  fail "merge_settings failed to preserve sibling or inject hook"; exit 1
fi
rnex_sdk_clean_provider_hooks "$_SWS" "demo"
if [ ! -f "$_SWS/.claude/settings.json" ] || grep -q '"hooks"' "$_SWS/.claude/settings.json" || ! grep -Eq '"theme":[[:space:]]*"dark"' "$_SWS/.claude/settings.json"; then
  fail "merge_settings clean failed"; exit 1
fi

# dual_command (and copilot alias)
cat <<'EOF_PDUAL' > "$_p_env/plugin.yaml"
name: demo
hooks_file: .github/hooks/rnex.json
hooks_mode: standalone
hooks_style: dual_command
hooks_version: 1
hooks_events: "SessionStart:sessionStart"
EOF_PDUAL
rnex_sdk_sync_provider_hooks "$_SWS" "demo"
if ! grep -q '"bash": "echo hi"' "$_SWS/.github/hooks/rnex.json" || ! grep -q '"command": "echo hi"' "$_SWS/.github/hooks/rnex.json"; then
  fail "dual_command hook style failed"; exit 1
fi
rnex_sdk_clean_provider_hooks "$_SWS" "demo"
[ ! -e "$_SWS/.github/hooks/rnex.json" ] || { fail "Standalone hooks cleanup failed"; exit 1; }
pass

run_test "sdk: user skills registration, provider manifest lifecycle, and gitignore registration"
printf '# Demo skill\nRuns demo workflow\n' > "$_p_env/skills/run.md"
rnex_sdk_sync_plugin_skills "$_SWS" "demo"
[ -f "$_SWS/.claude/skills/rnex-demo-run/SKILL.md" ] || { fail "sync_plugin_skills failed"; exit 1; }
rnex_sdk_clean_plugin_skills "$_SWS" "demo"
[ ! -d "$_SWS/.claude/skills/rnex-demo-run" ] || { fail "clean_plugin_skills failed"; exit 1; }

cat <<'EOF_PMAN' > "$_p_env/plugin.yaml"
name: demo
instruction_file: DEMO.md
skill_dir: .demo/skills
ignore_file: .demoignore
EOF_PMAN
RNEX_PLUGINS_DIR="$_SWS/.rnex/plugins"
export RNEX_PLUGINS_DIR
rnex_sdk_sync_provider "$_SWS" "demo"
[ -f "$_SWS/DEMO.md" ] && [ -f "$_SWS/.demoignore" ] || { fail "rnex_sdk_sync_provider failed"; exit 1; }
rnex_sdk_disable_provider "$_SWS" "demo"
[ ! -e "$_SWS/DEMO.md" ] && [ ! -e "$_SWS/.demoignore" ] || { fail "rnex_sdk_disable_provider failed"; exit 1; }

printf 'user.log\n' > "$_SWS/.gitignore"
reconcile_gitignore() {
  if [ -f "$1/.rnex/plugins/demo/.gitignore_entries" ]; then
    cp "$1/.rnex/plugins/demo/.gitignore_entries" "$1/.gitignore.rnex"
  else
    rm -f "$1/.gitignore.rnex"
  fi
}
rnex_sdk_register_gitignore_entries "$_SWS" "demo" "demo.code-workspace"
grep -q "demo.code-workspace" "$_SWS/.rnex/plugins/demo/.gitignore_entries" && [ -f "$_SWS/.gitignore.rnex" ] || {
  fail "register_gitignore_entries failed"; exit 1
}
rnex_sdk_unregister_gitignore_entries "$_SWS" "demo"
[ ! -e "$_SWS/.rnex/plugins/demo/.gitignore_entries" ] && [ ! -e "$_SWS/.gitignore.rnex" ] || {
  fail "unregister_gitignore_entries failed"; exit 1
}
pass

_t_finish
