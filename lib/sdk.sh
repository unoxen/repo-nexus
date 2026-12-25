#!/bin/sh
# shellcheck shell=sh
# ============================================================================
# lib/sdk.sh — Repo Nexus Plugin & Skill SDK compatibility facade
# ============================================================================

[ "${_RNEX_SDK_LOADED:-0}" -eq 1 ] && return 0
_RNEX_SDK_LOADED=1

if [ -n "${NEXUS_DIR:-}" ]; then
  export RNEX_ROOT="${RNEX_ROOT:-$NEXUS_DIR}"
fi

# Resolve RNEX_LIB_DIR (works even when sourced directly in env -i or subshells)
_sdk_facade_dir="${RNEX_LIB_DIR:-}"
if [ -z "$_sdk_facade_dir" ] || [ ! -d "$_sdk_facade_dir/sdk" ]; then
  if [ -n "${1:-}" ]; then
    if [ -d "$1/lib/sdk" ]; then
      _sdk_facade_dir="$1/lib"
    elif [ -d "$1/sdk" ]; then
      _sdk_facade_dir="$1"
    fi
  fi
fi
if [ -z "$_sdk_facade_dir" ] || [ ! -d "$_sdk_facade_dir/sdk" ]; then
  if command -v rnex_resolve_lib_dir >/dev/null 2>&1; then
    _sdk_facade_dir="$(rnex_resolve_lib_dir "${1:-}" 2>/dev/null || true)"
  fi
fi
if [ -z "$_sdk_facade_dir" ] || [ ! -d "$_sdk_facade_dir/sdk" ]; then
  _sdk_self_dir=""
  case "$0" in
    -*) ;;
    */*) _sdk_self_dir="${0%/*}"; [ -n "$_sdk_self_dir" ] || _sdk_self_dir="/" ;;
    *)   _sdk_self_dir="." ;;
  esac
  _sdk_bin_dir=""
  if command -v rnex >/dev/null 2>&1; then
    _sdk_bin_dir="$(command -v rnex)"
    _sdk_bin_dir="${_sdk_bin_dir%/*}"
    [ -n "$_sdk_bin_dir" ] || _sdk_bin_dir="/"
  fi
  for _sdk_cand in \
    "${SCRIPT_LOCATION:+$SCRIPT_LOCATION/lib}" \
    "${RNEX_INSTALL_DIR:+$RNEX_INSTALL_DIR/lib}" \
    "${_sdk_bin_dir:+$_sdk_bin_dir/lib}" \
    "${_sdk_bin_dir:+$_sdk_bin_dir/../lib}" \
    "${_sdk_bin_dir:+$_sdk_bin_dir/../share/repo-nexus/lib}" \
    "$HOME/.local/share/repo-nexus/lib" \
    "${_sdk_self_dir:+$_sdk_self_dir/../lib}" \
    "${_sdk_self_dir:+$_sdk_self_dir/../../lib}" \
    "${_sdk_self_dir:+$_sdk_self_dir/../../../lib}" \
    "${_sdk_self_dir:+$_sdk_self_dir/../../../../lib}" \
    "${RNEX_ROOT:+$RNEX_ROOT/lib}" \
    "${NEXUS_DIR:+$NEXUS_DIR/lib}" \
    "$PWD/lib"; do
    if [ -n "$_sdk_cand" ] && [ -d "$_sdk_cand/sdk" ]; then
      _sdk_facade_dir="$(cd -P -- "$_sdk_cand" 2>/dev/null && pwd -P || printf '%s' "$_sdk_cand")"
      break
    fi
  done
fi
if [ -n "$_sdk_facade_dir" ] && [ -z "${RNEX_LIB_DIR:-}" ]; then
  RNEX_LIB_DIR="$_sdk_facade_dir"
  export RNEX_LIB_DIR
fi

if [ "${RNEX_SDK_SKIP_BOOTSTRAP:-0}" != "1" ]; then
  if [ -z "${RNEX_ROOT:-}" ]; then
    _sdk_curr="$(pwd -P 2>/dev/null || pwd)"
    while [ -n "$_sdk_curr" ] && [ "$_sdk_curr" != "/" ]; do
      if [ -f "$_sdk_curr/rnex.yaml" ] || [ -f "$_sdk_curr/.rnex.yaml" ]; then
        RNEX_ROOT="$_sdk_curr"
        break
      fi
      _sdk_curr="${_sdk_curr%/*}"
      [ -n "$_sdk_curr" ] || _sdk_curr="/"
    done
    if [ -z "${RNEX_ROOT:-}" ]; then
      case "$0" in
        -*) RNEX_ROOT="$(pwd -P 2>/dev/null || pwd)" ;;
        *)  RNEX_ROOT="$(if cd -- "${0%/*}/../.." 2>/dev/null; then pwd -P; else pwd; fi)" ;;
      esac
    fi
    export RNEX_ROOT
  fi

  if [ -n "$_sdk_facade_dir" ]; then
    if ! command -v rnex_lock_acquire >/dev/null 2>&1 && [ -f "$_sdk_facade_dir/core.sh" ]; then
      # shellcheck source=lib/core.sh
      . "$_sdk_facade_dir/core.sh" 2>/dev/null || true
    fi
    if ! command -v rnex_yaml_has_path >/dev/null 2>&1 && [ -f "$_sdk_facade_dir/yaml.sh" ]; then
      # shellcheck source=lib/yaml.sh
      . "$_sdk_facade_dir/yaml.sh" 2>/dev/null || true
    fi
    if ! command -v repo_is_readonly >/dev/null 2>&1 && [ -f "$_sdk_facade_dir/repos.sh" ]; then
      # shellcheck source=lib/repos.sh
      . "$_sdk_facade_dir/repos.sh" 2>/dev/null || true
    fi
  fi

  if command -v yaml_get_repos_dir >/dev/null 2>&1; then
    RNEX_REPOS_DIR="$(yaml_get_repos_dir 2>/dev/null || printf 'repos')"
  else
    RNEX_REPOS_DIR="${REPOS_DIR_REL:-repos}"
  fi
  [ -n "$RNEX_REPOS_DIR" ] || RNEX_REPOS_DIR="repos"
  export RNEX_REPOS_DIR
  REPOS_DIR="${REPOS_DIR:-${RNEX_ROOT:-.}/$RNEX_REPOS_DIR}"
  export REPOS_DIR
fi

if ! command -v log_ok >/dev/null 2>&1; then
  log_ok()   { [ "${RNEX_QUIET:-0}" -eq 1 ] || [ "${_sync_quiet:-0}" -eq 1 ] && return 0; printf '[✓] %s\n' "$1"; }
  log_warn() { [ "${RNEX_QUIET:-0}" -eq 1 ] || [ "${_sync_quiet:-0}" -eq 1 ] && return 0; printf '[!] %s\n' "$1"; }
  log_err()  { printf '[✗] %s\n' "$1" >&2; }
  log_info() { [ "${RNEX_QUIET:-0}" -eq 1 ] || [ "${_sync_quiet:-0}" -eq 1 ] && return 0; printf '[i] %s\n' "$1"; }
  log_dim()  { [ "${RNEX_QUIET:-0}" -eq 1 ] || [ "${_sync_quiet:-0}" -eq 1 ] && return 0; printf '    %s\n' "$1"; }
fi

if ! command -v is_enabled_val >/dev/null 2>&1; then
  is_enabled_val() {
    case "${1:-}" in
      [Ff][Aa][Ll][Ss][Ee]|[Nn][Oo]|0|[Dd][Ii][Ss][Aa][Bb][Ll][Ee][Dd]|[Oo][Ff][Ff]|[Nn][Oo][Nn][Ee]) return 1 ;;
      *) return 0 ;;
    esac
  }
fi

_sdk_boot_root="${RNEX_ROOT:-}"

# shellcheck source=lib/sdk/blocks.sh
. "$_sdk_facade_dir/sdk/blocks.sh"
# shellcheck source=lib/sdk/skills.sh
. "$_sdk_facade_dir/sdk/skills.sh"
# shellcheck source=lib/sdk/hooks_json.sh
. "$_sdk_facade_dir/sdk/hooks_json.sh"
# shellcheck source=lib/sdk/provider.sh
. "$_sdk_facade_dir/sdk/provider.sh"
# shellcheck source=lib/sdk/contracts.sh
. "$_sdk_facade_dir/sdk/contracts.sh"

if [ "${RNEX_SDK_SKIP_BOOTSTRAP:-0}" != "1" ] && [ -z "${RNEX_PROVIDER_SKILL_DIRS:-}" ] && [ -n "$_sdk_boot_root" ] && [ -d "$_sdk_boot_root" ]; then
  _sdk_dirs=""
  if command -v get_active_provider_skill_dirs >/dev/null 2>&1; then
    _sdk_dirs="$(get_active_provider_skill_dirs 2>/dev/null || true)"
  fi
  if [ -z "$_sdk_dirs" ]; then
    for _sdk_proot in \
      "${RNEX_PLUGINS_DIR:-}" \
      "${SCRIPT_LOCATION:+$SCRIPT_LOCATION/plugins}" \
      "$_sdk_boot_root/plugins" \
      "$_sdk_boot_root/.rnex/plugins"; do
      [ -n "$_sdk_proot" ] && [ -d "$_sdk_proot" ] || continue
      for _sdk_pdir in "$_sdk_proot"/*; do
        [ -d "$_sdk_pdir" ] && [ -f "$_sdk_pdir/plugin.yaml" ] || continue
        _sdk_sdir="$(_sdk_clean_plugin_field "$_sdk_pdir/plugin.yaml" "skill_dir" 2>/dev/null || true)"
        [ -n "$_sdk_sdir" ] || continue
        case "$_sdk_sdir" in /*|.|..|../*|*/../*|*/..) continue ;; esac
        case " $_sdk_dirs " in *" $_sdk_sdir "*) continue ;; esac
        _sdk_parent="${_sdk_sdir%/*}"
        if [ -d "$_sdk_boot_root/$_sdk_sdir" ] || { [ "$_sdk_parent" != "$_sdk_sdir" ] && [ "$_sdk_parent" != ".github" ] && [ -d "$_sdk_boot_root/$_sdk_parent" ]; }; then
          _sdk_dirs="${_sdk_dirs:+$_sdk_dirs }$_sdk_sdir"
        fi
      done
    done
  fi
  export RNEX_PROVIDER_SKILL_DIRS="$_sdk_dirs"
fi
