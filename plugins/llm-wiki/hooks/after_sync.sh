#!/bin/sh
# shellcheck shell=sh
# =============================================================================
# File: plugins/llm-wiki/hooks/after_sync.sh
# Architectural Layer: Plugin Lifecycle Hook (after_sync)
# Single Responsibility: Project plugin user skills into active AI providers.
# Purity: Zero automatic ingestion or wiki compilation (SRP).
# =============================================================================
set -e

[ -z "$RNEX_ROOT" ] && { echo "Error: RNEX_ROOT not set"; exit 1; }

# Register plugin User Skills via contract helper
if ! command -v rnex_generate_user_skill >/dev/null 2>&1; then
  for _env_cand in "${RNEX_LIB_DIR:+$RNEX_LIB_DIR/sdk.sh}" "$RNEX_ROOT/lib/sdk.sh" "$RNEX_ROOT/.rnex/bin/rnex-env.sh" "$RNEX_ROOT/.rnex/rnex-env.sh"; do
    case "$_env_cand" in
      *"/.rnex/"*) [ "${RNEX_IGNORE_HOOKS:-0}" = "1" ] && continue ;;
    esac
    # shellcheck source=/dev/null
    [ -n "$_env_cand" ] && [ -f "$_env_cand" ] && { . "$_env_cand"; break; }
  done
fi

if command -v rnex_generate_user_skill >/dev/null 2>&1; then
  for skill_file in "$RNEX_ROOT/.rnex/plugins/llm-wiki/skills"/*.md; do
    [ -f "$skill_file" ] || continue
    skill_name=$(basename "$skill_file" .md)
    rnex_generate_user_skill "$skill_name" ".rnex/plugins/llm-wiki/skills/${skill_name}.md" "llm-wiki"
  done
fi
