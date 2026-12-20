#!/bin/sh
# shellcheck shell=sh
# ============================================================================
# File: plugins/cursor/hooks/after_sync.sh
# Architectural Layer: Plugin Lifecycle Hook (after_sync)
# Single Responsibility: Reconcile Cursor IDE rules, ignore file, skills, and hooks.
# ============================================================================
set -e
_root="${RNEX_ROOT:-${NEXUS_DIR:-$PWD}}"
if ! command -v rnex_sdk_sync_provider >/dev/null 2>&1; then
  for _env_cand in "${RNEX_LIB_DIR:+$RNEX_LIB_DIR/sdk.sh}" "$_root/lib/sdk.sh" "$_root/.rnex/bin/rnex-env.sh" "$_root/.rnex/rnex-env.sh"; do
    case "$_env_cand" in
      *"/.rnex/"*) [ "${RNEX_IGNORE_HOOKS:-0}" = "1" ] && continue ;;
    esac
    # shellcheck source=/dev/null
    [ -n "$_env_cand" ] && [ -f "$_env_cand" ] && { . "$_env_cand"; break; }
  done
fi
command -v rnex_sdk_sync_provider >/dev/null 2>&1 || { printf '[✗] cursor hook: rnex_sdk_sync_provider unavailable\n' >&2; exit 1; }

_root_canon="$(cd -P -- "$_root" 2>/dev/null && pwd -P)" || exit 1
if [ -L "$_root/.cursor" ] || { [ -e "$_root/.cursor" ] && [ ! -d "$_root/.cursor" ]; }; then
  log_err "Refusing to use symlink or non-directory at $_root/.cursor"
  exit 1
fi
if [ -L "$_root/.cursor/rules" ] || { [ -e "$_root/.cursor/rules" ] && [ ! -d "$_root/.cursor/rules" ]; }; then
  log_err "Refusing to use symlink or non-directory at $_root/.cursor/rules"
  exit 1
fi
mkdir -p "$_root/.cursor/rules"
_cursor_canon="$(cd -P -- "$_root/.cursor" 2>/dev/null && pwd -P)" || exit 1
_rules_canon="$(cd -P -- "$_root/.cursor/rules" 2>/dev/null && pwd -P)" || exit 1
if [ "$_cursor_canon" != "$_root_canon/.cursor" ] || [ "$_rules_canon" != "$_root_canon/.cursor/rules" ]; then
  log_err "Refusing to write outside canonical workspace .cursor/rules directory"
  exit 1
fi

_mdc="$_root/.cursor/rules/rnex-context.mdc"
if [ -L "$_mdc" ]; then
  log_err "Refusing to write through symbolic link: $_mdc"
  exit 1
fi
if [ -e "$_mdc" ] && [ ! -f "$_mdc" ]; then
  log_err "Refusing to overwrite non-regular file: $_mdc"
  exit 1
fi
mkdir -p "$_root/.rnex/tmp"
_cursor_lock="$_root/.rnex/tmp/cursor.lock"
(
  _RNEX_LOCK_OWNER=""
  _mdc_tmp=""
  _cursor_cleanup() {
    [ -n "${_mdc_tmp:-}" ] && rm -f "$_mdc_tmp" 2>/dev/null || true
    command -v rnex_lock_release >/dev/null 2>&1 && rnex_lock_release "$_cursor_lock"
  }
  trap '_cursor_cleanup' EXIT
  trap '_cursor_cleanup; trap - INT; kill -INT $$' INT
  trap '_cursor_cleanup; trap - TERM; kill -TERM $$' TERM
  trap '_cursor_cleanup; trap - HUP; kill -HUP $$' HUP
  if command -v rnex_lock_acquire >/dev/null 2>&1; then
    rnex_lock_acquire "$_cursor_lock" 30 || exit 1
  fi
  if [ ! -f "$_mdc" ]; then
    _mdc_tmp="$(_sdk_mktemp_in "$_root/.cursor/rules" ".rnex-context")" || exit 1
    {
      printf -- '---\ndescription: Repo Nexus Virtual Meta-Repo routing protocol\nglobs: *\nalwaysApply: true\n---\n\n%s\n' "${AI_MARKER_START:-<!-- REPO-NEXUS:START -->}"
      get_rnex_instructions
      printf '%s\n' "${AI_MARKER_END:-<!-- REPO-NEXUS:END -->}"
    } > "$_mdc_tmp" || exit 1
    _sdk_atomic_write "$_mdc" "$_mdc_tmp" || exit 1
    _mdc_tmp=""
  else
    merge_rnex_instructions "$_mdc" || exit 1
  fi
) || exit 1

rnex_sdk_sync_provider "$_root" "cursor"
