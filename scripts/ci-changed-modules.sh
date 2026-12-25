#!/bin/sh
# shellcheck shell=sh
# ============================================================================
# scripts/ci-changed-modules.sh — Map changed Git paths to affected test modules
# ============================================================================
set -e

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BASE_REF=""
HEAD_REF=""
FORCE_SMOKE=0
GH_OUT=""

while [ $# -gt 0 ]; do
  case "$1" in
    --base)
      [ $# -ge 2 ] || { echo "Missing value for --base" >&2; exit 1; }
      BASE_REF="$2"; shift ;;
    --head)
      [ $# -ge 2 ] || { echo "Missing value for --head" >&2; exit 1; }
      HEAD_REF="$2"; shift ;;
    --force-smoke) FORCE_SMOKE=1 ;;
    --github-output)
      [ $# -ge 2 ] || { echo "Missing value for --github-output" >&2; exit 1; }
      GH_OUT="$2"; shift ;;
    *)
      echo "Unknown option: $1" >&2; exit 1 ;;
  esac
  shift
done

_add_mod() {
  _am_m="$1"
  [ -n "$_am_m" ] || return 0
  case " $_modules " in
    *" $_am_m "*) ;;
    *) _modules="${_modules:+$_modules }$_am_m" ;;
  esac
}

if [ -n "$BASE_REF" ] && [ -n "$HEAD_REF" ]; then
  _paths="$(git -C "$REPO_ROOT" diff --name-only "$BASE_REF" "$HEAD_REF")"
else
  _paths="$(cat)"
fi

_cli_changed="false"
_run_smoke="false"
_modules=""

while IFS= read -r _p || [ -n "$_p" ]; do
  [ -n "$_p" ] || continue
  case "$_p" in
    docs/*|editors/*|.gitattributes|.github/workflows/vscode-*|.github/workflows/deploy-docs.yml)
      continue
      ;;
  esac
  _cli_changed="true"
  case "$_p" in
    lib/core.sh|lib/rnex-env.sh|tests/unit/core.sh)
      _add_mod "core" ;;
    lib/yaml.sh|lib/yaml/*|tests/unit/yaml.sh)
      _add_mod "yaml" ;;
    lib/workspace.sh|tests/unit/workspace.sh)
      _add_mod "workspace" ;;
    lib/repos.sh|tests/unit/repos.sh)
      _add_mod "repos" ;;
    lib/plugins.sh|tests/unit/plugins.sh)
      _add_mod "plugins" ;;
    lib/sdk.sh|lib/sdk/*|tests/unit/sdk.sh)
      _add_mod "sdk" ;;
    lib/ai.sh|tests/unit/ai.sh)
      _add_mod "ai" ;;
    lib/hooks.sh|tests/unit/hooks.sh)
      _add_mod "hooks" ;;
    rnex)
      _add_mod "commands"
      _run_smoke="true"
      ;;
    lib/commands.sh|lib/commands/*|tests/unit/commands.sh)
      _add_mod "commands" ;;
    scripts/*|tests/unit/scripts.sh)
      _add_mod "scripts" ;;
    plugins/*)
      _pn="${_p#plugins/}"
      _pn="${_pn%%/*}"
      if [ -n "$_pn" ] && [ -f "$REPO_ROOT/plugins/$_pn/tests/test_plugin.sh" ]; then
        _add_mod "plugin-${_pn}"
      else
        _run_smoke="true"
      fi
      ;;
    package.json)
      _add_mod "core"
      _add_mod "scripts"
      _run_smoke="true"
      ;;
    templates/*|skills/*|tests/smoke/*|tests/test_cli.sh|.github/workflows/ci.yml|.github/workflows/release.yml)
      _run_smoke="true"
      ;;
    *)
      ;;
  esac
done <<EOF_PATHS
$_paths
EOF_PATHS

if [ "$_cli_changed" = "true" ] && [ "$FORCE_SMOKE" -eq 1 ]; then
  _run_smoke="true"
fi

# Build deterministic JSON array of modules
_modules_json="["
_first=1
for _m in $_modules; do
  [ "$_first" -eq 0 ] && _modules_json="${_modules_json},"
  _first=0
  _modules_json="${_modules_json}\"${_m}\""
done
_modules_json="${_modules_json}]"

printf 'cli_changed=%s\nmodules=%s\nrun_smoke=%s\n' "$_cli_changed" "$_modules_json" "$_run_smoke"

if [ -n "$GH_OUT" ]; then
  {
    printf 'cli_changed=%s\n' "$_cli_changed"
    printf 'modules=%s\n' "$_modules_json"
    printf 'run_smoke=%s\n' "$_run_smoke"
  } >> "$GH_OUT"
fi
