#!/bin/sh
# shellcheck shell=sh
# =============================================================================
# plugins/llm-wiki/commands/ingest.sh — Plugin CLI Entrypoint (`ingest`)
# =============================================================================
set -e

_ing_dir="$(CDPATH='' cd -- "${0%/*}" 2>/dev/null && pwd -P)"
# shellcheck source=plugins/llm-wiki/lib/cli_common.sh
. "${_ing_dir}/../lib/cli_common.sh"
_wiki_cli_bootstrap "$0" 0

_wiki_ingest_locked() {
  _wil_src="$1"; _wil_force="$2"; _wil_quiet="$3"
  _sym_found="$(find "$RNEX_WIKI_ROOT" -type l 2>/dev/null | head -n 1 || true)"
  if [ -n "$_sym_found" ]; then
    printf 'Error [ingest]: Refusing to operate with symbolic link inside wiki directory: %s\n' "$_sym_found" >&2
    return 1
  fi
  _work_tmp="$(mktemp -d "${RNEX_WORKSPACE_ROOT}/.rnex/tmp/llm-wiki-ingest.XXXXXX")" || return 1
  _manifest="${_work_tmp}/ingest_sources"
  _rc=0
  if [ "$_wil_force" -eq 1 ]; then
    resolve_candidate_sources "$_wil_src" "$_manifest" || { rm -rf "${_work_tmp:?}"; return 1; }
    if [ "$_wil_quiet" -eq 1 ]; then
      force_reingest_sources_into_btree "$_manifest" "$_wil_src" >/dev/null || _rc=$?
    else
      force_reingest_sources_into_btree "$_manifest" "$_wil_src" || _rc=$?
    fi
  else
    resolve_missing_sources_to_ingest "$_wil_src" "$_manifest" || { rm -rf "${_work_tmp:?}"; return 1; }
    if [ "$_wil_quiet" -eq 1 ]; then
      ingest_missing_sources_into_btree "$_manifest" "$_wil_src" >/dev/null || _rc=$?
    else
      ingest_missing_sources_into_btree "$_manifest" "$_wil_src" || _rc=$?
    fi
  fi
  rm -rf "${_work_tmp:?}" 2>/dev/null || true
  return "$_rc"
}

main_ingest() {
  _ws_root="${RNEX_WORKSPACE_ROOT:-${RNEX_ROOT:-$(pwd)}}"
  load_wiki_config_contract "$_ws_root" || exit 1

  _source_arg=""; _force=0; _quiet=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --force|-f) _force=1; shift ;;
      --quiet|-q) _quiet=1; shift ;;
      --rewrite-links) RNEX_WIKI_RELATIVE_LINKS="rewrite"; export RNEX_WIKI_RELATIVE_LINKS; shift ;;
      --strip-links|--delete-links) RNEX_WIKI_RELATIVE_LINKS="strip"; export RNEX_WIKI_RELATIVE_LINKS; shift ;;
      --help|-h)
        printf 'Usage: rnex plugin llm-wiki ingest [<source_path>] [--force|-f] [--rewrite-links] [--strip-links] [--quiet|-q]\n'
        exit 0
        ;;
      -*)
        printf 'Error [ingest]: Unknown option "%s". Usage: rnex plugin llm-wiki ingest [<source_path>] [--force|-f] [--rewrite-links] [--strip-links] [--quiet|-q]\n' "$1" >&2
        exit 1
        ;;
      *)
        [ -z "$_source_arg" ] || {
          printf 'Error [ingest]: Unexpected extra argument "%s". Pass at most one <source_path>.\n' "$1" >&2
          exit 1
        }
        _source_arg="$1"; shift
        ;;
    esac
  done

  mkdir -p "$RNEX_WIKI_ROOT" "${RNEX_WORKSPACE_ROOT}/.rnex/tmp"
  _wiki_run_locked _wiki_ingest_locked "$_source_arg" "$_force" "$_quiet"
}

main_ingest "$@"
