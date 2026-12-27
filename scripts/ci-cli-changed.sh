#!/bin/sh
# shellcheck shell=sh
# ============================================================================
# scripts/ci-cli-changed.sh — Decide whether changed Git paths require CLI CI
# ============================================================================
# Emits only `cli_changed=true|false`. When true, CI runs the FULL test suite:
# unit modules stub their cross-module dependencies, so per-module selection
# cannot detect contract breaks between lib/ components, and the whole suite
# is cheap enough (~30s) that scoping saves nothing worth that blind spot.
set -e

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BASE_REF=""
HEAD_REF=""
GH_OUT=""

while [ $# -gt 0 ]; do
  case "$1" in
    --base)
      [ $# -ge 2 ] || { echo "Missing value for --base" >&2; exit 1; }
      BASE_REF="$2"; shift ;;
    --head)
      [ $# -ge 2 ] || { echo "Missing value for --head" >&2; exit 1; }
      HEAD_REF="$2"; shift ;;
    --github-output)
      [ $# -ge 2 ] || { echo "Missing value for --github-output" >&2; exit 1; }
      GH_OUT="$2"; shift ;;
    *)
      echo "Unknown option: $1" >&2; exit 1 ;;
  esac
  shift
done

if [ -n "$BASE_REF" ] && [ -n "$HEAD_REF" ]; then
  _paths="$(git -C "$REPO_ROOT" diff --name-only "$BASE_REF" "$HEAD_REF")"
else
  _paths="$(cat)"
fi

# Default-deny: any path not explicitly excluded counts as CLI-relevant.
_cli_changed="false"
while IFS= read -r _p || [ -n "$_p" ]; do
  [ -n "$_p" ] || continue
  case "$_p" in
    docs/*|editors/*|.gitattributes|.github/workflows/vscode-*|.github/workflows/deploy-docs.yml)
      continue
      ;;
  esac
  _cli_changed="true"
  break
done <<EOF_PATHS
$_paths
EOF_PATHS

printf 'cli_changed=%s\n' "$_cli_changed"

if [ -n "$GH_OUT" ]; then
  printf 'cli_changed=%s\n' "$_cli_changed" >> "$GH_OUT"
fi
