#!/bin/sh
# shellcheck shell=sh
# ============================================================================
# scripts/sync-plugin-versions.sh — Maintainer Plugin Version Synchronization
#
# Synchronizes the 'version:' field in all built-in plugin manifests
# (plugins/*/plugin.yaml) with the current version in package.json.
# Pure POSIX shell compatible (/bin/sh).
# ============================================================================
set -e

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PKG_JSON="$REPO_ROOT/package.json"

VERSION="${1:-}"
if [ -z "$VERSION" ]; then
  if [ ! -f "$PKG_JSON" ]; then
    printf 'Error: package.json not found in %s\n' "$REPO_ROOT" >&2
    exit 1
  fi
  VERSION="$(awk '/^[[:blank:]]*"version"[[:blank:]]*:[[:blank:]]*"[0-9]/ { sub(/.*"version"[[:blank:]]*:[[:blank:]]*"/, ""); sub(/".*/, ""); print; exit }' "$PKG_JSON")"
fi
if [ -z "$VERSION" ]; then
  printf 'Error: Unable to extract version from %s\n' "$PKG_JSON" >&2
  exit 1
fi
case "$VERSION" in
  *"
"*|*"$(printf '\r')"*)
    printf 'Error: Invalid semver version "%s"\n' "$VERSION" >&2
    exit 1
    ;;
esac
if ! printf '%s\n' "$VERSION" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+(-[A-Za-z0-9._-]+)?$'; then
  printf 'Error: Invalid semver version "%s"\n' "$VERSION" >&2
  exit 1
fi

_tmp_dir="$(mktemp -d)"
trap 'rm -rf "${_tmp_dir:?}"' EXIT
trap 'rm -rf "${_tmp_dir:?}"; exit 130' INT
trap 'rm -rf "${_tmp_dir:?}"; exit 143' TERM

for manifest in "$REPO_ROOT"/plugins/*/plugin.yaml; do
  [ -f "$manifest" ] || continue
  if ! grep -Eq '^version:[[:blank:]]*' "$manifest"; then
    printf 'Error: Manifest %s is missing a version: field\n' "$manifest" >&2
    exit 1
  fi
  _tmp="$(mktemp "$_tmp_dir/manifest.XXXXXX")"
  _SPV_VER="$VERSION" awk '
    BEGIN { v = ENVIRON["_SPV_VER"]; done = 0 }
    !done && /^version:[[:blank:]]*/ {
      printf "version: %s\n", v
      done = 1
      next
    }
    { print }
  ' "$manifest" > "$_tmp"
  cp "$_tmp" "$manifest"
  rm -f "$_tmp"
done

printf '[repo-nexus] Synchronized built-in plugin manifests to v%s\n' "$VERSION"
