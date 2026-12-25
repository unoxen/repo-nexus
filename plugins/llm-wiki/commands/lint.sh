#!/bin/sh
# shellcheck shell=sh
# =============================================================================
# plugins/llm-wiki/commands/lint.sh — Plugin CLI Entrypoint (`lint`)
# =============================================================================
set -e

_lnt_dir="$(CDPATH='' cd -- "${0%/*}" 2>/dev/null && pwd -P)"
# shellcheck source=plugins/llm-wiki/lib/cli_common.sh
. "${_lnt_dir}/../lib/cli_common.sh"
_wiki_cli_bootstrap "$0" 1

_wiki_lint_locked() {
  _wll_shallow="$1"; _wll_quiet="$2"; _wll_prune="$3"
  if [ "$_wll_quiet" -eq 1 ]; then
    lint_existing_wiki_directory "$_wll_shallow" "$_wll_quiet" "$_wll_prune" >/dev/null
  else
    lint_existing_wiki_directory "$_wll_shallow" "$_wll_quiet" "$_wll_prune"
  fi
}

main_lint() {
  _ws_root="${RNEX_WORKSPACE_ROOT:-${RNEX_ROOT:-$(pwd)}}"
  load_wiki_config_contract "$_ws_root" || exit 1

  _shallow=0; _quiet=0; _prune_symlinks=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --shallow)        _shallow=1; shift ;;
      --prune-symlinks) _prune_symlinks=1; shift ;;
      --quiet|-q)       _quiet=1; shift ;;
      --help|-h)
        printf 'Usage: rnex plugin llm-wiki lint [--shallow] [--prune-symlinks] [--quiet|-q]\n\n'
        printf 'Validates and auto-heals existing wiki documentation, headers, B-Tree shards, and references.\n'
        printf 'Use --shallow to validate only links and structure without reading source document content.\n'
        exit 0
        ;;
      -*)
        printf 'Error [lint]: Unknown option "%s".\nUsage: rnex plugin llm-wiki lint [--shallow] [--prune-symlinks] [--quiet|-q]\n' "$1" >&2
        exit 1
        ;;
      *)
        printf 'Error [lint]: Unexpected argument "%s".\nUsage: rnex plugin llm-wiki lint [--shallow] [--prune-symlinks] [--quiet|-q]\n' "$1" >&2
        exit 1
        ;;
    esac
  done

  _wiki_run_locked _wiki_lint_locked "$_shallow" "$_quiet" "$_prune_symlinks"
}

main_lint "$@"
