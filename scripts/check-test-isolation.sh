#!/bin/sh
# shellcheck shell=sh
# ============================================================================
# scripts/check-test-isolation.sh — Enforce zero cross-module unit test imports
# ============================================================================
set -e

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
STRICT_ALL=0
[ "${1:-}" = "--strict" ] && STRICT_ALL=1

_err=0
_fail() {
  printf '[✗] Isolation violation: %s\n' "$1" >&2
  _err=1
}

# 1. Enforce strict isolation on all core unit tests under tests/unit/*.sh
if [ -d "$REPO_ROOT/tests/unit" ]; then
  for _uf in "$REPO_ROOT"/tests/unit/*.sh; do
    [ -f "$_uf" ] || continue
    _mod="${_uf##*/}"
    _mod="${_mod%.sh}"

    if grep -Eq '(^|[[:space:];])(\.|source)[[:space:]].*test_helper\.sh' "$_uf"; then
      _fail "tests/unit/${_mod}.sh must not import test_helper.sh"
    fi

    # Inspect sourced or directly executed lib/ or plugins/ references
    _hits="$(awk '
      /^[[:space:]]*#/ { next }
      /(^|[[:space:];])(\.|source)[[:space:]]/ { print }
    ' "$_uf" || true)"
    [ -n "$_hits" ] || continue

    while IFS= read -r _line || [ -n "$_line" ]; do
      [ -n "$_line" ] || continue
      case "$_line" in
        *plugins/*)
          _fail "tests/unit/${_mod}.sh must not import from plugins/: $_line"
          ;;
        *lib/*)
          case "$_mod" in
            core)
              case "$_line" in
                *lib/core.sh*|*lib/rnex-env.sh*) ;;
                *) _fail "tests/unit/core.sh imported non-core module: $_line" ;;
              esac
              ;;
            yaml)
              case "$_line" in
                *lib/yaml.sh*|*lib/yaml/*) ;;
                *) _fail "tests/unit/yaml.sh imported non-yaml module: $_line" ;;
              esac
              ;;
            sdk)
              case "$_line" in
                *lib/sdk.sh*|*lib/sdk/*) ;;
                *) _fail "tests/unit/sdk.sh imported non-sdk module: $_line" ;;
              esac
              ;;
            commands)
              case "$_line" in
                *lib/commands.sh*|*lib/commands/*) ;;
                *) _fail "tests/unit/commands.sh imported non-commands module: $_line" ;;
              esac
              ;;
            scripts)
              _fail "tests/unit/scripts.sh must not import lib/ modules: $_line"
              ;;
            *)
              case "$_line" in
                *"lib/${_mod}.sh"*) ;;
                *) _fail "tests/unit/${_mod}.sh imported foreign module: $_line" ;;
              esac
              ;;
          esac
          ;;
      esac
    done <<EOF_UHITS
$_hits
EOF_UHITS
  done
fi

# 2. Enforce plugin unit test isolation once legacy test_helper.sh is retired (or --strict)
if [ "$STRICT_ALL" -eq 1 ] || [ ! -f "$REPO_ROOT/tests/test_helper.sh" ]; then
  for _pf in "$REPO_ROOT"/plugins/*/tests/*.sh; do
    [ -f "$_pf" ] || continue
    _pname="${_pf%/tests/*}"
    _pname="${_pname##*/}"

    if grep -Eq 'test_helper\.sh' "$_pf"; then
      _fail "plugins/${_pname}/tests/${_pf##*/} must not reference test_helper.sh"
    fi
    _phits="$(awk '
      /^[[:space:]]*#/ { next }
      /(^|[[:space:];])(\.|source)[[:space:]]/ { print }
    ' "$_pf" || true)"
    [ -n "$_phits" ] || continue
    while IFS= read -r _pline || [ -n "$_pline" ]; do
      [ -n "$_pline" ] || continue
      # shellcheck disable=SC2016
      case "$_pline" in
        *'"$PDIR/lib/'*|*'${PDIR}/lib/'*|*'"$PLUGIN_ROOT/lib/'*|*'${PLUGIN_ROOT}/lib/'*|*'../lib/'*|*"plugins/${_pname}/lib/"*) ;;
        *lib/*.sh*)
          _fail "plugins/${_pname}/tests/${_pf##*/} must not import core lib/: $_pline"
          ;;
        *plugins/*)
          case "$_pline" in
            *"plugins/${_pname}/"*) ;;
            *) _fail "plugins/${_pname}/tests/${_pf##*/} imported another plugin: $_pline" ;;
          esac
          ;;
      esac
    done <<EOF_PHITS
$_phits
EOF_PHITS
  done
fi

# 3. Enforce VS Code unit test isolation once legacy testHarness.mjs is retired (or --strict)
if [ "$STRICT_ALL" -eq 1 ] || [ ! -f "$REPO_ROOT/editors/vscode/tests/helpers/testHarness.mjs" ]; then
  for _vf in "$REPO_ROOT"/editors/vscode/tests/*.test.mjs; do
    [ -f "$_vf" ] || continue
    if grep -Eq 'testHarness\.mjs' "$_vf"; then
      _fail "editors/vscode/tests/${_vf##*/} must not import testHarness.mjs"
    fi
    # Count distinct .test-dist module imports; unit tests (other than commands.test.mjs) must import <= 1 target module
    _vbase="${_vf##*/}"
    _vmods="$(grep -Eo '\.\./\.test-dist/[^"'\'']+' "$_vf" 2>/dev/null | sort -u || true)"
    _vcnt="$(printf '%s\n' "$_vmods" | awk 'NF { c++ } END { print c + 0 }')"
    case "$_vbase" in
      commands.test.mjs)
        if printf '%s\n' "$_vmods" | grep -Eq '(\.test-dist/views/|\.test-dist/adapters/|\.test-dist/services/|\.test-dist/config/)'; then
          _fail "editors/vscode/tests/commands.test.mjs imported cross-layer modules: $_vmods"
        fi
        ;;
      *)
        if [ "$_vcnt" -gt 1 ]; then
          _fail "editors/vscode/tests/${_vbase} imports ${_vcnt} modules (must import at most 1): $(printf '%s' "$_vmods" | tr '\n' ' ')"
        fi
        ;;
    esac
  done
fi

if [ "$_err" -ne 0 ]; then
  exit 1
fi
printf '[✓] Test isolation check passed\n'
