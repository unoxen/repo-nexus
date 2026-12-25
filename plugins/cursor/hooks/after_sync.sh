#!/bin/sh
# shellcheck shell=sh
# ============================================================================
# plugins/cursor/hooks/after_sync.sh — Reconcile Cursor rules, ignore, skills, hooks
# ============================================================================
set -e
_root="${RNEX_ROOT:-${NEXUS_DIR:-$PWD}}"
if ! command -v rnex_sdk_sync_provider >/dev/null 2>&1; then
  for _env_cand in "${RNEX_LIB_DIR:+$RNEX_LIB_DIR/sdk.sh}" "$_root/lib/sdk.sh" "$_root/.rnex/bin/rnex-env.sh" "$_root/.rnex/rnex-env.sh"; do
    case "$_env_cand" in *"/.rnex/"*) [ "${RNEX_IGNORE_HOOKS:-0}" = "1" ] && continue ;; esac
    # shellcheck source=/dev/null
    [ -n "$_env_cand" ] && [ -f "$_env_cand" ] && { . "$_env_cand"; break; }
  done
fi
command -v rnex_sdk_sync_provider >/dev/null 2>&1 || { printf '[✗] cursor hook: rnex_sdk_sync_provider unavailable\n' >&2; exit 1; }

_cursor_fm='---
description: Repo Nexus Virtual Meta-Repo routing protocol
globs: *
alwaysApply: true
---'
rnex_sdk_sync_frontmatter_instructions "$_root" ".cursor/rules/rnex-context.mdc" "$_cursor_fm"
rnex_sdk_sync_provider "$_root" "cursor"
