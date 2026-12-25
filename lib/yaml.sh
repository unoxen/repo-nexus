#!/bin/sh
# shellcheck shell=sh
# ============================================================================
# lib/yaml.sh — Compatibility facade for modular YAML engine (lib/yaml/*.sh)
# ============================================================================

[ "${_RNEX_YAML_LOADED:-0}" -eq 1 ] && return 0
_RNEX_YAML_LOADED=1

_yaml_facade_dir="${RNEX_LIB_DIR:-}"
if [ -z "$_yaml_facade_dir" ] || [ ! -d "$_yaml_facade_dir/yaml" ]; then
  if command -v rnex_resolve_lib_dir >/dev/null 2>&1; then
    _yaml_facade_dir="$(rnex_resolve_lib_dir "${1:-}" 2>/dev/null || true)"
  fi
fi
if [ -z "$_yaml_facade_dir" ] || [ ! -d "$_yaml_facade_dir/yaml" ]; then
  for _yf_cand in \
    "${1:+$1/lib}" \
    "${1:-}" \
    "${SCRIPT_LOCATION:+$SCRIPT_LOCATION/lib}" \
    "${RNEX_ROOT:+$RNEX_ROOT/lib}" \
    "${NEXUS_DIR:+$NEXUS_DIR/lib}" \
    "$PWD/lib"; do
    if [ -n "$_yf_cand" ] && [ -d "$_yf_cand/yaml" ]; then
      _yaml_facade_dir="$_yf_cand"
      break
    fi
  done
fi

if [ -n "$_yaml_facade_dir" ] && [ -f "$_yaml_facade_dir/core.sh" ]; then
  # shellcheck source=lib/core.sh
  . "$_yaml_facade_dir/core.sh"
fi

# shellcheck source=lib/yaml/lex.sh
. "$_yaml_facade_dir/yaml/lex.sh"
# shellcheck source=lib/yaml/query.sh
. "$_yaml_facade_dir/yaml/query.sh"
# shellcheck source=lib/yaml/mutate.sh
. "$_yaml_facade_dir/yaml/mutate.sh"
# shellcheck source=lib/yaml/domain.sh
. "$_yaml_facade_dir/yaml/domain.sh"
# shellcheck source=lib/yaml/validate.sh
. "$_yaml_facade_dir/yaml/validate.sh"
# shellcheck source=lib/yaml/json.sh
. "$_yaml_facade_dir/yaml/json.sh"
