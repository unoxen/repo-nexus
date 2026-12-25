#!/bin/sh
# shellcheck shell=sh
# shellcheck disable=SC2016
# =============================================================================
# plugins/llm-wiki/lib/lint_helpers.sh — Existing wiki verification & healing
# =============================================================================

if [ "${RNEX_LLM_WIKI_LINT_HELPERS_SH_SOURCED:-0}" = "1" ]; then
  # shellcheck disable=SC2317
  return 0 2>/dev/null || exit 0
fi
RNEX_LLM_WIKI_LINT_HELPERS_SH_SOURCED=1

if ! command -v compile_root_index_router >/dev/null 2>&1; then
  _lh_script_dir="$(CDPATH='' cd -- "${0%/*}" 2>/dev/null && pwd -P || printf '%s' "${0%/*}")"
  # shellcheck source=plugins/llm-wiki/lib/btree_helpers.sh
  . "${_lh_script_dir}/btree_helpers.sh"
fi

_lint_heal_entry_deep() {
  _lhd_line="$1"; _lhd_rel="$2"; _lhd_shard="$3"
  _lhd_expected="$(build_wiki_entry_line "$_lhd_rel" "${RNEX_WIKI_UP_PREFIX:-../../}" "${RNEX_WIKI_RELATIVE_LINKS:-rewrite}")" || {
    printf '%s\n' "$_lhd_line"; return 1
  }
  if [ "$_lhd_expected" != "$_lhd_line" ]; then
    append_wiki_log_entry "lint" "updated: \`${_lhd_rel}\` in \`${_lhd_shard}\` (refreshed stale wiki entry)"
    printf '%s\n' "$_lhd_expected"; return 0
  fi
  printf '%s\n' "$_lhd_line"; return 1
}

_lint_heal_entry_shallow() {
  _lhs_line="$1"; _lhs_rel="$2"; _lhs_shard="$3"; _lhs_changed=0
  if _lhs_healed="$(heal_entry_title_link_depth "$_lhs_line" "$_lhs_rel")"; then
    _lhs_line="$_lhs_healed"; _lhs_changed=1
    append_wiki_log_entry "lint" "updated: \`${_lhs_rel}\` in \`${_lhs_shard}\` (auto-healed entry link depth)"
  fi
  _lhs_marker="** (\`${_lhs_rel}\`) — "
  case "$_lhs_line" in
    *"$_lhs_marker"*)
      _lhs_prefix="${_lhs_line%%"$_lhs_marker"*}** (\`${_lhs_rel}\`)"
      _lhs_sum="${_lhs_line#*"$_lhs_marker"}"
      case "$_lhs_sum" in
        *']('*')'*|*'[['*']]'*)
          _lhs_healed_sum="$(rewrite_markdown_links_in_summary "$_lhs_sum" "$_lhs_rel" "$RNEX_WORKSPACE_ROOT" "${RNEX_WIKI_UP_PREFIX:-../../}" "${RNEX_WIKI_RELATIVE_LINKS:-rewrite}" "1")"
          _lhs_healed_sum="$(sanitize_markdown_summary "$_lhs_healed_sum" "${RNEX_WIKI_RECORD_SUMMARY_MAX_LENGTH:-100}")"
          if [ "$_lhs_healed_sum" != "$_lhs_sum" ]; then
            _lhs_line="${_lhs_prefix}${_lhs_healed_sum:+ — $_lhs_healed_sum}"
            _lhs_changed=1
            append_wiki_log_entry "lint" "updated: \`${_lhs_rel}\` in \`${_lhs_shard}\` (auto-healed broken link targets)"
          fi
          ;;
      esac
      ;;
  esac
  printf '%s\n' "$_lhs_line"
  [ "$_lhs_changed" -eq 1 ] && return 0
  return 1
}

_is_managed_wiki_shard_file() {
  _imws_f="$1"
  [ -f "$_imws_f" ] || return 1
  _imws_base="${_imws_f##*/}"
  is_wiki_meta_file "$_imws_base" && return 1
  case "$_imws_base" in repo-nexus*.md|repos-*.md) ;; *) return 1 ;; esac
  LC_ALL=C grep -Eq '^(<!-- base: (repo-nexus|repos-[a-zA-Z0-9._-]+) -->|# Wiki (Index )?Shard: )' "$_imws_f" 2>/dev/null
}

_lint_prune_and_sort_shards() {
  _lpas_shallow="$1"
  for _wiki_md in "${RNEX_WIKI_ROOT}"/*.md; do
    [ -f "$_wiki_md" ] || continue
    _base_md="${_wiki_md##*/}"
    _is_managed_wiki_shard_file "$_wiki_md" || continue

    _shard_tmp="$(_wiki_mktemp_in "$RNEX_WIKI_ROOT" ".tmp.lint")" || return 1
    _shard_pruned=0
    while IFS= read -r _line || [ -n "$_line" ]; do
      case "$_line" in
        '- **'*)
          _doc_rel="$(extract_entry_rel_path "$_line")"
          if [ -z "$_doc_rel" ]; then
            _shard_pruned=1; _fixes_count=$((_fixes_count + 1))
            append_wiki_log_entry "lint" "deleted: malformed catalog entry from \`${_base_md}\`" || { rm -f "$_shard_tmp"; return 1; }
            continue
          fi
          if ! _wiki_assert_contained_file "$RNEX_WORKSPACE_ROOT" "${RNEX_WORKSPACE_ROOT}/${_doc_rel}"; then
            _shard_pruned=1; _fixes_count=$((_fixes_count + 1))
            append_wiki_log_entry "lint" "deleted: \`${_doc_rel}\` (pruned dead reference from \`${_base_md}\`)" || { rm -f "$_shard_tmp"; return 1; }
            continue
          fi
          if [ "$_lpas_shallow" -eq 1 ]; then
            if _healed_line="$(_lint_heal_entry_shallow "$_line" "$_doc_rel" "$_base_md")"; then
              _line="$_healed_line"; _shard_pruned=1; _fixes_count=$((_fixes_count + 1))
            fi
          else
            if _healed_line="$(_lint_heal_entry_deep "$_line" "$_doc_rel" "$_base_md")"; then
              _line="$_healed_line"; _shard_pruned=1; _fixes_count=$((_fixes_count + 1))
            fi
          fi
          ;;
      esac
      printf '%s\n' "$_line" >> "$_shard_tmp" || { rm -f "$_shard_tmp"; return 1; }
    done < "$_wiki_md"

    if [ "$_shard_pruned" -eq 1 ]; then
      _wiki_atomic_write "$_wiki_md" "$_shard_tmp" 0644 || { rm -f "$_shard_tmp"; return 1; }
    else
      rm -f "$_shard_tmp"
    fi

    _entries_tmp="$(_wiki_mktemp_in "$RNEX_WIKI_ROOT" ".sort_entries")" || return 1
    _hdr_tmp="$(_wiki_mktemp_in "$RNEX_WIKI_ROOT" ".sort_header")" || { rm -f "$_entries_tmp"; return 1; }
    LC_ALL=C grep '^- \*\*' "$_wiki_md" > "$_entries_tmp" 2>/dev/null || : > "$_entries_tmp"
    if [ -s "$_entries_tmp" ] && ! LC_ALL=C sort -cu "$_entries_tmp" 2>/dev/null; then
      LC_ALL=C grep -v '^- \*\*' "$_wiki_md" > "$_hdr_tmp" 2>/dev/null || : > "$_hdr_tmp"
      _sort_atomic="$(_wiki_mktemp_in "$RNEX_WIKI_ROOT" ".sort")" || { rm -f "$_hdr_tmp" "$_entries_tmp"; return 1; }
      if cat "$_hdr_tmp" > "$_sort_atomic" && LC_ALL=C sort -u "$_entries_tmp" >> "$_sort_atomic" && _wiki_atomic_write "$_wiki_md" "$_sort_atomic" 0644; then
        _fixes_count=$((_fixes_count + 1))
        append_wiki_log_entry "lint" "updated: \`${_base_md}\` (auto-healed LC_ALL=C sort order)" || { rm -f "$_hdr_tmp" "$_entries_tmp"; return 1; }
      else
        rm -f "$_sort_atomic" "$_hdr_tmp" "$_entries_tmp"; return 1
      fi
    fi
    rm -f "$_entries_tmp" "$_hdr_tmp"
  done
}

_lint_reroute_misplaced_shards() {
  _rebal_tmp_base="${RNEX_WORKSPACE_ROOT}/.rnex/tmp"
  mkdir -p "$_rebal_tmp_base" || return 1

  for _wiki_md in "${RNEX_WIKI_ROOT}"/repo-nexus*.md "${RNEX_WIKI_ROOT}"/repos-*.md; do
    [ -f "$_wiki_md" ] || continue
    _base_md="${_wiki_md##*/}"
    is_wiki_meta_file "$_base_md" && continue
    _sid="${_base_md%.md}"
    _base_id="$(derive_base_id_for_shard "$_sid")"

    _curr_meta_base="$(LC_ALL=C sed -n 's/^<!-- base: \(.*\) -->$/\1/p' "$_wiki_md" 2>/dev/null | head -n 1)"
    if [ -n "$_curr_meta_base" ] && [ "$_curr_meta_base" != "$_base_id" ]; then
      _meta_tmp="$(_wiki_mktemp_in "$RNEX_WIKI_ROOT" ".meta")" || return 1
      if ! LC_ALL=C sed "s/^<!-- base: .* -->$/<!-- base: ${_base_id} -->/" "$_wiki_md" > "$_meta_tmp" || \
         ! _wiki_atomic_write "$_wiki_md" "$_meta_tmp" 0644; then
        rm -f "$_meta_tmp"; return 1
      fi
    fi

    _valid_entries="$(_wiki_mktemp_in "$_rebal_tmp_base" ".lint_valid")" || return 1
    _misplaced_entries="$(_wiki_mktemp_in "$_rebal_tmp_base" ".lint_mis")" || { rm -f "$_valid_entries"; return 1; }
    _mis_flag_file="$(_wiki_mktemp_in "$_rebal_tmp_base" ".lint_flg")" || { rm -f "$_valid_entries" "$_misplaced_entries"; return 1; }
    : > "$_valid_entries"; : > "$_misplaced_entries"; : > "$_mis_flag_file"

    LC_ALL=C awk \
      -v sid="$_sid" -v base_id="$_base_id" -v repos_dir="${RNEX_CFG_REPOS_DIR:-repos}" \
      -v val_file="$_valid_entries" -v mis_file="$_misplaced_entries" -v flg_file="$_mis_flag_file" \
      "${RNEX_WIKI_AWK_LIB}${_WIKI_AWK_BTREE_RANGE}"'
      BEGIN {
        is_sub = 0; is_invalid_sub = 0; sp = ""; ep = ""; k = 0
        if (sid != base_id) {
          sfx = substr(sid, length(base_id) + 2)
          if (btree_parse_suffix(sfx, rng)) { is_sub = 1; sp = rng["sp"]; ep = rng["ep"]; k = rng["k"] }
          else is_invalid_sub = 1
        }
        mis_cnt = 0
      }
      /^- \*\*/ {
        if (is_invalid_sub == 1) { print $0 >> mis_file; mis_cnt++; next }
        p_rel = get_rel_path($0); exp_base = expected_base_shard(p_rel, repos_dir)
        if (exp_base != "" && exp_base != base_id) { print $0 >> mis_file; mis_cnt++; next }
        if (is_sub == 1 && !btree_key_in_range(btree_sort_key(get_title($0), get_path($0)), sp, ep, k)) {
          print $0 >> mis_file; mis_cnt++
        } else {
          print $0 >> val_file
        }
      }
      END { printf "%d|%d|%d\n", is_sub, is_invalid_sub, mis_cnt > flg_file }
    ' "$_wiki_md" || { rm -f "$_valid_entries" "$_misplaced_entries" "$_mis_flag_file"; return 1; }

    IFS='|' read -r _is_sub _is_invalid_sub _mis_count < "$_mis_flag_file" || true
    rm -f "$_mis_flag_file"

    if [ -s "$_misplaced_entries" ] || [ "${_is_invalid_sub:-0}" -eq 1 ]; then
      _hdr_tmp="$(_wiki_mktemp_in "$_rebal_tmp_base" ".lint_hdr")" || { rm -f "$_valid_entries" "$_misplaced_entries"; return 1; }
      LC_ALL=C grep -v '^- \*\*' "$_wiki_md" > "$_hdr_tmp" 2>/dev/null || : > "$_hdr_tmp"
      _rebal_atomic="$(_wiki_mktemp_in "$RNEX_WIKI_ROOT" ".rebal")" || { rm -f "$_hdr_tmp" "$_valid_entries" "$_misplaced_entries"; return 1; }
      if ! { cat "$_hdr_tmp" > "$_rebal_atomic" && cat "$_valid_entries" >> "$_rebal_atomic" && _wiki_atomic_write "$_wiki_md" "$_rebal_atomic" 0644; }; then
        rm -f "$_rebal_atomic" "$_hdr_tmp" "$_valid_entries" "$_misplaced_entries"; return 1
      fi
      rm -f "$_hdr_tmp"

      if [ ! -s "$_valid_entries" ]; then
        rm -f "$_wiki_md" || { rm -f "$_valid_entries" "$_misplaced_entries"; return 1; }
        append_wiki_log_entry "lint" "deleted: \`${_base_md}\` (empty after extracting misplaced entries)" || { rm -f "$_valid_entries" "$_misplaced_entries"; return 1; }
        [ "${_is_sub:-0}" -eq 1 ] && { touch_base_shard_if_siblings_exist "$_base_id" || { rm -f "$_valid_entries" "$_misplaced_entries"; return 1; }; }
      else
        append_wiki_log_entry "lint" "updated: \`${_base_md}\` (removed ${_mis_count:-0} misplaced entries)" || { rm -f "$_valid_entries" "$_misplaced_entries"; return 1; }
      fi
      _fixes_count=$((_fixes_count + 1))

      _reroute_err=0
      while IFS= read -r _m_line <&7; do
        [ -n "$_m_line" ] || continue
        _rerouted="$(reroute_wiki_entry_line "$_m_line" "$_base_id")" || { _reroute_err=1; break; }
        _l_sid="${_rerouted%%|*}"; _l_title="${_rerouted#*|}"
        append_wiki_log_entry "lint" "updated: \`${_l_sid}.md\` (re-routed misplaced entry \"${_l_title}\")" || { _reroute_err=1; break; }
      done 7< "$_misplaced_entries"
      # Re-run exact formatting cleanly inside loop below (no extra line)
      if [ "$_reroute_err" -ne 0 ]; then rm -f "$_valid_entries" "$_misplaced_entries"; return 1; fi
    fi
    rm -f "$_valid_entries" "$_misplaced_entries"
  done
}

_lint_verify_markdown_links() {
  _log_base="${RNEX_WIKI_LOG_FILE##*/}"
  _ws_canon_6c="$(cd -P -- "$RNEX_WORKSPACE_ROOT" 2>/dev/null && pwd -P)"
  _tmp_dir="${RNEX_WORKSPACE_ROOT}/.rnex/tmp"
  mkdir -p "$_tmp_dir" || return 1

  for _wiki_md in "${RNEX_WIKI_ROOT}"/*.md; do
    [ -f "$_wiki_md" ] || continue
    _base_md="${_wiki_md##*/}"
    [ "$_base_md" = "$_log_base" ] && continue

    _links_tmp="$(_wiki_mktemp_in "$_tmp_dir" ".lint_links")" || return 1
    _wikilinks_tmp="$(_wiki_mktemp_in "$_tmp_dir" ".lint_wlinks")" || { rm -f "$_links_tmp"; return 1; }
    LC_ALL=C awk -v lf="$_links_tmp" -v wf="$_wikilinks_tmp" '
      {
        line = $0
        while (match(line, /\[[^]]*\]\([^)]+\)/)) {
          m = substr(line, RSTART, RLENGTH); sub(/^\[[^]]*\]\(/, "", m); sub(/\)$/, "", m); sub(/[#?].*$/, "", m)
          if (m != "") print m > lf
          line = substr(line, RSTART + RLENGTH)
        }
        line = $0
        while (match(line, /\[\[[^]]+\]\]/)) {
          m = substr(line, RSTART, RLENGTH); sub(/^\[\[/, "", m); sub(/\]\]$/, "", m); sub(/\|.*$/, "", m)
          if (m != "") print m > wf
          line = substr(line, RSTART + RLENGTH)
        }
      }
    ' "$_wiki_md"

    while IFS= read -r _link_target <&5; do
      case "$_link_target" in ''|http://*|https://*|mailto:*|ftp://*|//*|\#*) continue ;; esac
      _link_ok=0
      _lt_clean="${_link_target%/}"
      _lt_base="${_lt_clean##*/}"
      case "$_link_target" in
        /*) _link_ok=0 ;;
        *)
          case "$_lt_base" in
            ''|.|..) _link_ok=0 ;;
            *)
              if _lt_norm="$(normalize_relative_path "${RNEX_WIKI_REL_DIR:-.rnex/wiki}" "$_lt_clean" 2>/dev/null)"; then
                _lt_abs="${RNEX_WORKSPACE_ROOT}/${_lt_norm}"
                if [ -f "$_lt_abs" ] && [ ! -L "$_lt_abs" ]; then
                  _wiki_assert_contained_file "$RNEX_WORKSPACE_ROOT" "$_lt_abs" && _link_ok=1
                elif [ -d "$_lt_abs" ] && [ ! -L "$_lt_abs" ]; then
                  _lt_d_canon="$(cd -P -- "$_lt_abs" 2>/dev/null && pwd -P || true)"
                  case "$_lt_d_canon" in "${_ws_canon_6c}"/?*) _link_ok=1 ;; esac
                fi
              fi
              ;;
          esac
          ;;
      esac
      if [ "$_link_ok" -eq 0 ]; then
        printf 'Lint Error [%s]: Broken or out-of-workspace Markdown link target "%s".\n' "$_base_md" "$_link_target" >&2
        _errors=$((_errors + 1))
      fi
    done 5< "$_links_tmp"

    while IFS= read -r _wl <&6; do
      case "$_wl" in ''|*/*) continue ;; esac
      if [ ! -e "${RNEX_WIKI_ROOT}/${_wl}.md" ] && [ ! -e "${RNEX_WIKI_ROOT}/${_wl}" ]; then
        printf 'Lint Error [%s]: Broken wikilink "[[%s]]".\n' "$_base_md" "$_wl" >&2
        _errors=$((_errors + 1))
      fi
    done 6< "$_wikilinks_tmp"
    rm -f "$_links_tmp" "$_wikilinks_tmp"
  done
}

lint_existing_wiki_directory() {
  _shallow="${1:-0}"; _quiet="${2:-0}"; _prune_symlinks="${3:-0}"
  _fixes_count=0; _errors=0

  RNEX_WIKI_UP_PREFIX="$(resolve_wiki_up_prefix)"
  export RNEX_WIKI_UP_PREFIX

  if [ ! -d "$RNEX_WIKI_ROOT" ]; then
    printf 'Lint Error: Wiki directory "%s" does not exist.\n' "$RNEX_WIKI_REL_DIR" >&2
    return 1
  fi

  _wiki_log_begin_batch || return 1

  _symlinks="$(find "$RNEX_WIKI_ROOT" -type l -print 2>/dev/null || true)"
  if [ -n "$_symlinks" ]; then
    _allow_sym_prune=0
    case "${RNEX_WIKI_REL_DIR:-}" in .rnex|.rnex/*) _allow_sym_prune=1 ;; esac
    [ "$_prune_symlinks" -eq 1 ] && _allow_sym_prune=1
    if [ "$_allow_sym_prune" -eq 1 ]; then
      find "$RNEX_WIKI_ROOT" -type l -exec rm -f {} + 2>/dev/null || { _wiki_log_flush_batch 1; return 1; }
      _fixes_count=$((_fixes_count + 1))
      append_wiki_log_entry "lint" "deleted: prohibited symbolic links in ${RNEX_WIKI_REL_DIR}" || { _wiki_log_flush_batch 1; return 1; }
    else
      printf 'Lint Error: Prohibited symbolic link(s) inside custom wikiDir "%s" (remove manually or pass --prune-symlinks).\n' "$RNEX_WIKI_REL_DIR" >&2
      _errors=$((_errors + 1))
    fi
  fi

  ensure_baseline_flat_shards || { _wiki_log_flush_batch 1; return 1; }
  _lint_prune_and_sort_shards "$_shallow" || { _wiki_log_flush_batch 1; return 1; }
  _lint_reroute_misplaced_shards || { _wiki_log_flush_batch 1; return 1; }

  _consolidated_count="$(consolidate_gapped_sub_shards "lint")" || { _wiki_log_flush_batch 1; return 1; }
  [ -n "$_consolidated_count" ] && [ "$_consolidated_count" -gt 0 ] && _fixes_count=$((_fixes_count + _consolidated_count))

  _splits_count="$(split_oversized_btree_shards "lint")" || { _wiki_log_flush_batch 1; return 1; }
  [ -n "$_splits_count" ] && [ "$_splits_count" -gt 0 ] && _fixes_count=$((_fixes_count + _splits_count))

  _idx_old_sum=""
  [ -f "$RNEX_WIKI_INDEX_FILE" ] && _idx_old_sum="$(cksum < "$RNEX_WIKI_INDEX_FILE" 2>/dev/null || true)"
  compile_root_index_router || { _wiki_log_flush_batch 1; return 1; }
  _idx_new_sum="$(cksum < "$RNEX_WIKI_INDEX_FILE" 2>/dev/null || true)"
  _idx_base="${RNEX_WIKI_INDEX_FILE##*/}"
  if [ "$_idx_old_sum" != "$_idx_new_sum" ]; then
    _fixes_count=$((_fixes_count + 1))
    append_wiki_log_entry "lint" "updated: \`${_idx_base}\` (recompiled root router table)" || { _wiki_log_flush_batch 1; return 1; }
  fi

  _root_lines="$(wc -l < "$RNEX_WIKI_INDEX_FILE" | LC_ALL=C tr -d ' ')"
  if [ "$_root_lines" -gt "$RNEX_WIKI_BTREE_MAX_ROOT_LINES" ]; then
    printf 'Lint Error: "%s/%s" has %s lines (exceeds max %s).\n' "$RNEX_WIKI_REL_DIR" "$_idx_base" "$_root_lines" "$RNEX_WIKI_BTREE_MAX_ROOT_LINES" >&2
    _errors=$((_errors + 1))
  fi

  _symlinks="$(find "$RNEX_WIKI_ROOT" -type l -print 2>/dev/null || true)"
  if [ -n "$_symlinks" ]; then
    printf 'Lint Error: Prohibited symbolic links could not be removed: %s\n' "$_symlinks" >&2
    _errors=$((_errors + 1))
  fi

  _lint_verify_markdown_links || { _wiki_log_flush_batch 1; return 1; }

  for _wiki_md in "${RNEX_WIKI_ROOT}"/*.md; do
    [ -f "$_wiki_md" ] || continue
    _base_md="${_wiki_md##*/}"
    is_wiki_meta_file "$_base_md" && continue
    _rec_cnt="$(LC_ALL=C grep -c '^- \*\*' "$_wiki_md" 2>/dev/null || true)"
    [ -n "$_rec_cnt" ] || _rec_cnt=0
    if [ "$_rec_cnt" -gt "${RNEX_WIKI_BTREE_SHARD_MAX_ENTRIES:-100}" ]; then
      printf 'Lint Error [%s]: Shard has %s records (exceeds max %s).\n' "$_base_md" "$_rec_cnt" "${RNEX_WIKI_BTREE_SHARD_MAX_ENTRIES:-100}" >&2
      _errors=$((_errors + 1))
    fi
  done

  if [ "$_errors" -gt 0 ]; then
    [ "$_fixes_count" -gt 0 ] && append_wiki_log_entry "lint" "Repaired ${_fixes_count} wiki issue(s) before encountering fatal error(s)."
    _wiki_log_flush_batch 1 || true
    printf 'Wiki lint failed with %s error(s) in %s.\n' "$_errors" "$RNEX_WIKI_REL_DIR" >&2
    return 1
  fi

  if [ "$_fixes_count" -gt 0 ]; then
    append_wiki_log_entry "lint" "Repaired ${_fixes_count} wiki issue(s) in ${RNEX_WIKI_REL_DIR}: auto-healed shards, router index, and references."
    _wiki_log_flush_batch 0 || return 1
    [ "$_quiet" -ne 1 ] && printf 'Wiki lint passed: repaired %s issue(s) in %s.\n' "$_fixes_count" "$RNEX_WIKI_REL_DIR"
  else
    _wiki_log_flush_batch 0 || return 1
    [ "$_quiet" -ne 1 ] && printf 'Wiki lint passed: all existing docs and references in %s are valid.\n' "$RNEX_WIKI_REL_DIR"
  fi
  return 0
}
