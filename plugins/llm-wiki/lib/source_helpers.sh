#!/bin/sh
# shellcheck shell=sh
# shellcheck disable=SC2016
# =============================================================================
# plugins/llm-wiki/lib/source_helpers.sh — Candidate source discovery & exclusion
# =============================================================================

if [ "${RNEX_LLM_WIKI_SOURCE_HELPERS_SH_SOURCED:-0}" = "1" ]; then
  # shellcheck disable=SC2317
  return 0 2>/dev/null || exit 0
fi
RNEX_LLM_WIKI_SOURCE_HELPERS_SH_SOURCED=1

_wiki_expand_repos_dir_token() {
  _wer_s="$1"; _wer_rd="$2"
  while :; do
    case "$_wer_s" in
      *"{reposDir}"*) _wer_s="${_wer_s%%"{reposDir}"*}${_wer_rd}${_wer_s#*"{reposDir}"}" ;;
      *) break ;;
    esac
  done
  printf '%s' "$_wer_s"
}

_parse_llm_wiki_config_list() {
  _pcl_ws_root="$1"; _pcl_key="$2"
  _pcl_repos_dir="${RNEX_CFG_REPOS_DIR:-repos}"
  _pcl_repos_dir="${_pcl_repos_dir%/}"
  command -v rnex_sdk_plugin_get_config_seq_records >/dev/null 2>&1 || return 1

  _pcl_rc=0
  _pcl_raw="$(rnex_sdk_plugin_get_config_seq_records "$_pcl_ws_root" "llm-wiki" "path" "$_pcl_key" 2>/dev/null)" || _pcl_rc=$?
  [ "$_pcl_rc" -eq 0 ] || return 1
  if [ -n "$_pcl_raw" ]; then
    _pcl_us="$(printf '\037')"
    printf '%s\n' "$_pcl_raw" | while IFS= read -r _pcl_line || [ -n "$_pcl_line" ]; do
      case "$_pcl_line" in
        S"${_pcl_us}"*)
          _pcl_item="${_pcl_line#S"${_pcl_us}"}"
          case "$_pcl_item" in
            *"{reposDir}"*) _pcl_item="$(_wiki_expand_repos_dir_token "$_pcl_item" "$_pcl_repos_dir")" ;;
          esac
          [ -n "$_pcl_item" ] && printf '%s\n' "$_pcl_item"
          ;;
      esac
    done
  fi
  return 0
}

parse_configured_workspace_sources() {
  if _found_sources="$(_parse_llm_wiki_config_list "$1" "sources")"; then
    [ -n "$_found_sources" ] && printf '%s\n' "$_found_sources"
    return 0
  fi
  _repos_dir="${RNEX_CFG_REPOS_DIR:-repos}"; _repos_dir="${_repos_dir%/}"
  printf 'README.md\ndocs\n%s/**/README.md\n' "$_repos_dir"
}

parse_configured_workspace_excludes() {
  _parse_llm_wiki_config_list "$1" "exclude" || true
}

is_path_excluded_by_spec() {
  _ipe_path="$1"
  _ipe_cr="${_RNEX_CR:-$(printf '\r')}"
  _ipe_spec="$2"
  case "$_ipe_spec" in *"$_ipe_cr"*) _ipe_spec="$(printf '%s' "$_ipe_spec" | LC_ALL=C tr -d '\r')" ;; esac
  [ -n "$_ipe_path" ] && [ -n "$_ipe_spec" ] || return 1
  while [ "${_ipe_spec#./}" != "$_ipe_spec" ]; do _ipe_spec="${_ipe_spec#./}"; done
  _ipe_spec="${_ipe_spec%/}"
  [ -n "$_ipe_spec" ] || return 1

  [ "$_ipe_path" = "$_ipe_spec" ] && return 0
  case "$_ipe_path" in "${_ipe_spec}/"*) return 0 ;; esac
  match_globstar_path "$_ipe_path" "$_ipe_spec" "$RNEX_WORKSPACE_ROOT" && return 0
  match_globstar_path "$_ipe_path" "${_ipe_spec}/**" "$RNEX_WORKSPACE_ROOT"
}

filter_excluded_sources() {
  _fes_file="$1"
  [ -s "$_fes_file" ] || return 0
  _fes_excludes="$(parse_configured_workspace_excludes "$RNEX_WORKSPACE_ROOT")"
  [ -n "$_fes_excludes" ] || return 0

  _fes_tmp_dir="${RNEX_WORKSPACE_ROOT}/.rnex/tmp"
  _fes_ex_tmp="$(_wiki_mktemp_in "$_fes_tmp_dir" ".exspecs")" || return 1
  _fes_out_tmp="$(_wiki_mktemp_in "${_fes_file%/*}" ".exout")" || { rm -f "$_fes_ex_tmp"; return 1; }
  printf '%s\n' "$_fes_excludes" > "$_fes_ex_tmp"
  : > "$_fes_out_tmp"

  while IFS= read -r _fes_cand <&3; do
    [ -n "$_fes_cand" ] || continue
    _fes_drop=0
    while IFS= read -r _fes_spec <&4; do
      [ -n "$_fes_spec" ] || continue
      if is_path_excluded_by_spec "$_fes_cand" "$_fes_spec"; then
        _fes_drop=1
        break
      fi
    done 4< "$_fes_ex_tmp"
    [ "$_fes_drop" -eq 0 ] && printf '%s\n' "$_fes_cand" >> "$_fes_out_tmp"
  done 3< "$_fes_file"

  rm -f "$_fes_ex_tmp"
  _wiki_atomic_write "$_fes_file" "$_fes_out_tmp" 0644 || { rm -f "$_fes_out_tmp"; return 1; }
}

_is_workspace_source_enabled() {
  _cand_rel="$1"
  _rdir="${RNEX_CFG_REPOS_DIR:-repos}"; _rdir="${_rdir%/}"
  case "$_cand_rel" in
    "${_rdir}/"*)
      _after_r="${_cand_rel#"${_rdir}/"}"
      _m_repo="${_after_r%%/*}"
      if [ -n "$_m_repo" ] && command -v is_repo_enabled >/dev/null 2>&1; then
        is_repo_enabled "$_m_repo" || return 1
      fi
      ;;
  esac
  return 0
}

extract_already_indexed_paths() {
  _out_idx="$1"
  : > "$_out_idx"
  [ -d "$RNEX_WIKI_ROOT" ] || return 0
  for _shard_file in "${RNEX_WIKI_ROOT}"/repo-nexus*.md "${RNEX_WIKI_ROOT}"/repos-*.md; do
    [ -f "$_shard_file" ] || continue
    case "${_shard_file##*/}" in
      "${RNEX_WIKI_INDEX_FILE##*/}"|"${RNEX_WIKI_LOG_FILE##*/}"|index.md|log.md) continue ;;
    esac
    LC_ALL=C awk '/^- \*\*/ && match($0, /\*\* \(`[^`]+`\)/) { print substr($0, RSTART + 5, RLENGTH - 7) }' "$_shard_file" >> "$_out_idx"
  done
  atomic_sort_unique_file "$_out_idx" || true
}

derive_shard_id_for_workspace_path() {
  _rel="$1"
  _repos_dir="${RNEX_CFG_REPOS_DIR:-repos}"; _repos_dir="${_repos_dir%/}"
  case "$_rel" in
    "${_repos_dir}/"*)
      _after_repos="${_rel#"${_repos_dir}/"}"
      _member_name="${_after_repos%%/*}"
      _rest_after_m="${_after_repos#"$_member_name"}"
      _rest_after_m="${_rest_after_m#/}"
      _member_slug="$(normalize_slug_id "$_member_name" 2>/dev/null)" || _member_slug="unknown"
      case "$_rest_after_m" in
        */*)
          _second_seg="${_rest_after_m%%/*}"
          _scope_slug="$(normalize_slug_id "$_second_seg" 2>/dev/null)" || _scope_slug="unknown"
          printf 'repos-%s-%s\n' "$_member_slug" "$_scope_slug"
          ;;
        *) printf 'repos-%s\n' "$_member_slug" ;;
      esac
      ;;
    */*)
      _top_slug="$(normalize_slug_id "${_rel%%/*}" 2>/dev/null)" || _top_slug="unknown"
      printf 'repo-nexus-%s\n' "$_top_slug"
      ;;
    *) printf 'repo-nexus\n' ;;
  esac
}

_scan_workspace_regular_files() {
  _swr_root="$1"; _swr_out="$2"; _swr_pat="${3:-}"
  [ -d "$_swr_root" ] || return 0
  find "$_swr_root" -type f \
    ! -path "${RNEX_WIKI_ROOT}/*" ! -path '*/.rnex/*' ! -path '*/.git/*' ! -path '*/node_modules/*' -print \
  | while IFS= read -r _found_abs; do
    _wiki_assert_contained_file "$RNEX_WORKSPACE_ROOT" "$_found_abs" || continue
    _rel="$(normalize_workspace_rel_path "$RNEX_WORKSPACE_ROOT" "$_found_abs")" || continue
    _is_workspace_source_enabled "$_rel" || continue
    if [ -z "$_swr_pat" ] || match_globstar_path "$_rel" "$_swr_pat" "$RNEX_WORKSPACE_ROOT"; then
      printf '%s\n' "$_rel" >> "$_swr_out"
    fi
  done
}

expand_single_source_spec() {
  _spec="$1"
  _cr="${_RNEX_CR:-$(printf '\r')}"
  case "$_spec" in *"$_cr"*) _spec="$(printf '%s' "$_spec" | LC_ALL=C tr -d '\r')" ;; esac
  _out_file="$2"
  [ -n "$_spec" ] || return 0

  case "$_spec" in
    *..*|/*)
      printf 'Error [security]: Unsafe source path "%s" rejected (OWASP A03).\n' "$_spec" >&2
      return 1
      ;;
  esac
  _abs_spec="${RNEX_WORKSPACE_ROOT}/${_spec#./}"

  case "$_spec" in
    *\**|*\?*|*\[*)
      _prefix="${_spec%%[\*\?\[]*}"
      case "$_prefix" in
        */)  _prefix="${_prefix%/}" ;;
        */*) _prefix="${_prefix%/*}" ;;
        *)   _prefix="" ;;
      esac
      _search_root="${RNEX_WORKSPACE_ROOT}"
      [ -n "$_prefix" ] && _search_root="${RNEX_WORKSPACE_ROOT}/${_prefix#./}"
      _scan_workspace_regular_files "$_search_root" "$_out_file" "$_spec"
      return 0
      ;;
  esac

  if [ -L "$_abs_spec" ]; then
    printf 'Error [ingest]: Symbolic link "%s" is not permitted.\n' "$_spec" >&2
    return 1
  fi
  if [ -f "$_abs_spec" ]; then
    _wiki_assert_contained_file "$RNEX_WORKSPACE_ROOT" "$_abs_spec" || {
      printf 'Error [security]: Unsafe or symlinked source path "%s" rejected (OWASP A03).\n' "$_spec" >&2
      return 1
    }
    _rel="$(normalize_workspace_rel_path "$RNEX_WORKSPACE_ROOT" "$_abs_spec")" || return 1
    case "$_rel" in .rnex/*|.git/*|"${RNEX_WIKI_REL_DIR}"/*) return 0 ;; esac
    _is_workspace_source_enabled "$_rel" || return 0
    printf '%s\n' "$_rel" >> "$_out_file"
    return 0
  fi
  [ -d "$_abs_spec" ] && { _scan_workspace_regular_files "$_abs_spec" "$_out_file"; return 0; }
  return 1
}

resolve_candidate_sources() {
  _rcs_arg="$1"; _rcs_out="$2"
  : > "$_rcs_out"
  if [ -n "$_rcs_arg" ]; then
    expand_single_source_spec "$_rcs_arg" "$_rcs_out" || {
      rm -f "$_rcs_out"
      printf 'Error [ingest]: Source "%s" not found or invalid.\n' "$_rcs_arg" >&2
      return 1
    }
  else
    _rcs_list="$(parse_configured_workspace_sources "$RNEX_WORKSPACE_ROOT")"
    _rcs_spec_tmp="$(_wiki_mktemp_in "${RNEX_WORKSPACE_ROOT}/.rnex/tmp" ".specs")" || return 1
    printf '%s\n' "$_rcs_list" > "$_rcs_spec_tmp"
    while IFS= read -r _rcs_entry <&3; do
      [ -n "$_rcs_entry" ] || continue
      expand_single_source_spec "$_rcs_entry" "$_rcs_out" < /dev/null || true
    done 3< "$_rcs_spec_tmp"
    rm -f "$_rcs_spec_tmp"
  fi
  atomic_sort_unique_file "$_rcs_out" || true
  filter_excluded_sources "$_rcs_out"
}

filter_missing_sources() {
  _fms_cand="$1"; _fms_out="$2"
  _fms_idx="$(_wiki_mktemp_in "${RNEX_WORKSPACE_ROOT}/.rnex/tmp" ".idx")" || return 1
  : > "$_fms_out"
  extract_already_indexed_paths "$_fms_idx"
  if [ -s "$_fms_cand" ]; then
    if [ -s "$_fms_idx" ]; then
      LC_ALL=C comm -23 "$_fms_cand" "$_fms_idx" > "$_fms_out"
    else
      cp "$_fms_cand" "$_fms_out"
    fi
  fi
  rm -f "$_fms_idx"
}

resolve_missing_sources_to_ingest() {
  _explicit_arg="$1"; _out_missing="$2"
  _candidates_tmp="$(_wiki_mktemp_in "${RNEX_WORKSPACE_ROOT}/.rnex/tmp" ".cand")" || return 1
  : > "$_out_missing"
  if ! resolve_candidate_sources "$_explicit_arg" "$_candidates_tmp"; then
    rm -f "$_candidates_tmp"
    return 1
  fi
  filter_missing_sources "$_candidates_tmp" "$_out_missing"
  rm -f "$_candidates_tmp"
}
