#!/bin/sh
# shellcheck shell=sh
# =============================================================================
# plugins/llm-wiki/lib/btree_helpers.sh — Compatibility facade for B-Tree modules
# =============================================================================

if [ "${RNEX_LLM_WIKI_BTREE_HELPERS_SH_SOURCED:-0}" = "1" ]; then
  # shellcheck disable=SC2317
  return 0 2>/dev/null || exit 0
fi
RNEX_LLM_WIKI_BTREE_HELPERS_SH_SOURCED=1

_bh_dir="${PLUGIN_ROOT:+$PLUGIN_ROOT/lib}"
if [ -z "$_bh_dir" ] || [ ! -f "$_bh_dir/markdown.sh" ]; then
  for _bh_cand in \
    "${0%/*}" \
    "${0%/*}/lib" \
    "${0%/*}/../lib" \
    "${RNEX_PLUGINS_DIR:+$RNEX_PLUGINS_DIR/llm-wiki/lib}" \
    "${RNEX_WORKSPACE_ROOT:+$RNEX_WORKSPACE_ROOT/plugins/llm-wiki/lib}" \
    "${RNEX_ROOT:+$RNEX_ROOT/plugins/llm-wiki/lib}" \
    "${RNEX_WORKSPACE_ROOT:+$RNEX_WORKSPACE_ROOT/.rnex/plugins/llm-wiki/lib}" \
    "$PWD/plugins/llm-wiki/lib" \
    "$PWD/lib"; do
    [ -n "$_bh_cand" ] && [ -f "$_bh_cand/markdown.sh" ] && { _bh_dir="$_bh_cand"; break; }
  done
fi

# shellcheck source=plugins/llm-wiki/lib/markdown.sh
. "$_bh_dir/markdown.sh"
# shellcheck source=plugins/llm-wiki/lib/btree_shards.sh
. "$_bh_dir/btree_shards.sh"
# shellcheck source=plugins/llm-wiki/lib/btree_ingest.sh
. "$_bh_dir/btree_ingest.sh"
