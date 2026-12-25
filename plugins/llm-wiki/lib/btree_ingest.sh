#!/bin/sh
# shellcheck shell=sh
# shellcheck disable=SC2016
# =============================================================================
# plugins/llm-wiki/lib/btree_ingest.sh — Audit log batching & ingest pipelines
# =============================================================================

if [ "${RNEX_LLM_WIKI_BTREE_INGEST_SH_SOURCED:-0}" = "1" ]; then
  # shellcheck disable=SC2317
  return 0 2>/dev/null || exit 0
fi
RNEX_LLM_WIKI_BTREE_INGEST_SH_SOURCED=1

_WIKI_LOG_BATCH_FILE=""
_WIKI_LOG_BATCH_DATE=""

trim_wiki_log_records() {
  _log_path="$1"; _max_rec="${2:-1000}"
  [ -f "$_log_path" ] || return 0
  _rec_count="$(LC_ALL=C grep -c '^- \*\*' "$_log_path" 2>/dev/null || true)"
  [ -n "$_rec_count" ] || _rec_count=0
  if [ "$_rec_count" -gt "$_max_rec" ]; then
    _to_skip=$((_rec_count - _max_rec))
    _log_tmp="$(_wiki_mktemp_in "${_log_path%/*}" ".trim")" || return 1
    if LC_ALL=C awk -v to_skip="$_to_skip" '
      BEGIN { skipped = 0 }
      /^- \*\*/ { if (skipped < to_skip) { skipped++; next } }
      { print }
    ' "$_log_path" > "$_log_tmp"; then
      _wiki_atomic_write "$_log_path" "$_log_tmp" 0644 || { rm -f "$_log_tmp"; return 1; }
    else
      rm -f "$_log_tmp"; return 1
    fi
  fi
}

_wiki_log_begin_batch() {
  mkdir -p "${RNEX_WORKSPACE_ROOT}/.rnex/tmp" || return 1
  _WIKI_LOG_BATCH_FILE="$(_wiki_mktemp_in "${RNEX_WORKSPACE_ROOT}/.rnex/tmp" ".wlog")" || return 1
  _WIKI_LOG_BATCH_DATE="$(get_iso_utc_date)"
  : > "$_WIKI_LOG_BATCH_FILE"
}

_wiki_log_flush_batch() {
  _wlfb_rc="${1:-0}"
  if [ -n "${_WIKI_LOG_BATCH_FILE:-}" ] && [ -s "$_WIKI_LOG_BATCH_FILE" ]; then
    mkdir -p "$RNEX_WIKI_ROOT" || { rm -f "$_WIKI_LOG_BATCH_FILE"; _WIKI_LOG_BATCH_FILE=""; return 1; }
    _assert_wiki_target_safe "$RNEX_WIKI_LOG_FILE" || {
      printf 'Error [wiki]: Refusing unsafe log target: %s\n' "$RNEX_WIKI_LOG_FILE" >&2
      rm -f "$_WIKI_LOG_BATCH_FILE"; _WIKI_LOG_BATCH_FILE=""; return 1
    }
    _awl_log_tmp="$(_wiki_mktemp_in "${RNEX_WIKI_LOG_FILE%/*}" ".log")" || { rm -f "$_WIKI_LOG_BATCH_FILE"; _WIKI_LOG_BATCH_FILE=""; return 1; }
    if [ -f "$RNEX_WIKI_LOG_FILE" ]; then
      cat "$RNEX_WIKI_LOG_FILE" > "$_awl_log_tmp" || { rm -f "$_awl_log_tmp" "$_WIKI_LOG_BATCH_FILE"; _WIKI_LOG_BATCH_FILE=""; return 1; }
    else
      printf '# Wiki Operational Log\n\n' > "$_awl_log_tmp" || { rm -f "$_awl_log_tmp" "$_WIKI_LOG_BATCH_FILE"; _WIKI_LOG_BATCH_FILE=""; return 1; }
    fi
    cat "$_WIKI_LOG_BATCH_FILE" >> "$_awl_log_tmp" || { rm -f "$_awl_log_tmp" "$_WIKI_LOG_BATCH_FILE"; _WIKI_LOG_BATCH_FILE=""; return 1; }
    _wiki_atomic_write "$RNEX_WIKI_LOG_FILE" "$_awl_log_tmp" 0644 || { rm -f "$_awl_log_tmp" "$_WIKI_LOG_BATCH_FILE"; _WIKI_LOG_BATCH_FILE=""; return 1; }
    trim_wiki_log_records "$RNEX_WIKI_LOG_FILE" "${RNEX_WIKI_LOG_MAX_RECORDS:-1000}" || { rm -f "$_WIKI_LOG_BATCH_FILE"; _WIKI_LOG_BATCH_FILE=""; return 1; }
  fi
  [ -n "${_WIKI_LOG_BATCH_FILE:-}" ] && rm -f "$_WIKI_LOG_BATCH_FILE" 2>/dev/null || true
  _WIKI_LOG_BATCH_FILE=""; _WIKI_LOG_BATCH_DATE=""
  return "$_wlfb_rc"
}

append_wiki_log_entry() {
  _action="$(sanitize_single_line_text "$1")"
  _details="$(sanitize_single_line_text "$2")"
  if [ -n "${_WIKI_LOG_BATCH_FILE:-}" ] && [ -f "$_WIKI_LOG_BATCH_FILE" ]; then
    printf -- '- **%s** | `%s` | %s\n' "${_WIKI_LOG_BATCH_DATE:-$(get_iso_utc_date)}" "$_action" "$_details" >> "$_WIKI_LOG_BATCH_FILE"
    return $?
  fi
  mkdir -p "$RNEX_WIKI_ROOT"
  _assert_wiki_target_safe "$RNEX_WIKI_LOG_FILE" || {
    printf 'Error [wiki]: Refusing unsafe log target: %s\n' "$RNEX_WIKI_LOG_FILE" >&2; return 1
  }
  _awl_log_tmp="$(_wiki_mktemp_in "${RNEX_WIKI_LOG_FILE%/*}" ".log")" || return 1
  if [ -f "$RNEX_WIKI_LOG_FILE" ]; then
    cat "$RNEX_WIKI_LOG_FILE" > "$_awl_log_tmp" || { rm -f "$_awl_log_tmp"; return 1; }
  else
    printf '# Wiki Operational Log\n\n' > "$_awl_log_tmp" || { rm -f "$_awl_log_tmp"; return 1; }
  fi
  printf -- '- **%s** | `%s` | %s\n' "$(get_iso_utc_date)" "$_action" "$_details" >> "$_awl_log_tmp" || { rm -f "$_awl_log_tmp"; return 1; }
  _wiki_atomic_write "$RNEX_WIKI_LOG_FILE" "$_awl_log_tmp" 0644 || { rm -f "$_awl_log_tmp"; return 1; }
  trim_wiki_log_records "$RNEX_WIKI_LOG_FILE" "${RNEX_WIKI_LOG_MAX_RECORDS:-1000}"
}

# Batch-route entries from `<rel>\t<entry_line>` rows into target shards (1 write per shard).
_wiki_batch_upsert_entries() {
  _wbu_rows="$1"; _wbu_mode="$2"
  [ -s "$_wbu_rows" ] || { printf '0\n'; return 0; }
  _wbu_dir="$(mktemp -d "${RNEX_WORKSPACE_ROOT}/.rnex/tmp/wbatch.XXXXXX")" || return 1
  _wbu_tab="$(printf '\t')"
  _wbu_cnt=0
  _wbu_shards_seen=""

  while IFS="$_wbu_tab" read -r _wbu_rel _wbu_line <&4; do
    [ -n "$_wbu_rel" ] || continue
    _wbu_base="$(derive_shard_id_for_workspace_path "$_wbu_rel")"
    _wbu_title="$(extract_entry_title "$_wbu_line")"
    _wbu_tfile="$(resolve_target_btree_shard_file "$_wbu_base" "$_wbu_title" "$_wbu_rel")"
    _wbu_tsid="${_wbu_tfile##*/}"; _wbu_tsid="${_wbu_tsid%.md}"
    _wbu_sfile="${_wbu_dir}/${_wbu_tsid}.batch"

    if [ ! -f "$_wbu_sfile" ]; then
      _wbu_existed=0; [ -f "$_wbu_tfile" ] && _wbu_existed=1
      printf '%s|%s|%s|%s\n' "$_wbu_tsid" "$_wbu_base" "$_wbu_tfile" "$_wbu_existed" >> "${_wbu_dir}/_manifest"
      _wbu_shards_seen="${_wbu_shards_seen} ${_wbu_tsid} "
    else
      _wbu_existed=1
    fi
    printf '%s\n' "$_wbu_line" >> "$_wbu_sfile"
    _wbu_cnt=$((_wbu_cnt + 1))

    if [ "$_wbu_mode" = "create" ]; then
      append_wiki_log_entry "ingest" "created: \`${_wbu_rel}\` (indexed into \`${_wbu_tsid}.md\`)" || { rm -rf "${_wbu_dir:?}"; return 1; }
      if [ "$_wbu_existed" -eq 0 ]; then
        append_wiki_log_entry "ingest" "created: \`${_wbu_tsid}.md\` (new shard)" || { rm -rf "${_wbu_dir:?}"; return 1; }
      else
        append_wiki_log_entry "ingest" "updated: \`${_wbu_tsid}.md\` (appended entry)" || { rm -rf "${_wbu_dir:?}"; return 1; }
      fi
    else
      append_wiki_log_entry "ingest" "updated: \`${_wbu_rel}\` (re-indexed into \`${_wbu_tsid}.md\`)" || { rm -rf "${_wbu_dir:?}"; return 1; }
      if [ "$_wbu_existed" -eq 0 ]; then
        append_wiki_log_entry "ingest" "created: \`${_wbu_tsid}.md\` (new shard)" || { rm -rf "${_wbu_dir:?}"; return 1; }
      else
        append_wiki_log_entry "ingest" "updated: \`${_wbu_tsid}.md\` (updated entry)" || { rm -rf "${_wbu_dir:?}"; return 1; }
      fi
    fi
  done 4< "$_wbu_rows"

  if [ -f "${_wbu_dir}/_manifest" ]; then
    while IFS='|' read -r _wbm_sid _wbm_base _wbm_tfile _wbm_ex <&5; do
      [ -n "$_wbm_sid" ] || continue
      write_btree_shard_entries "$_wbm_tfile" "$_wbm_base" "${_wbu_dir}/${_wbm_sid}.batch" "1" || {
        rm -rf "${_wbu_dir:?}"; return 1
      }
    done 5< "${_wbu_dir}/_manifest"
  fi
  rm -rf "${_wbu_dir:?}" 2>/dev/null || true
  printf '%s\n' "$_wbu_cnt"
}

ingest_missing_sources_into_btree() {
  _missing_file="$1"; _arg_label="$2"
  mkdir -p "$RNEX_WIKI_ROOT" || return 1
  ensure_baseline_flat_shards || return 1

  if [ ! -s "$_missing_file" ] && [ -f "$RNEX_WIKI_INDEX_FILE" ]; then
    _wiki_log_begin_batch || return 1
    _pre_splits="$(split_oversized_btree_shards "ingest")" || { _wiki_log_flush_batch 1; return 1; }
    if [ -z "$_pre_splits" ] || [ "$_pre_splits" -eq 0 ]; then
      _wiki_log_flush_batch 0
      printf 'Wiki is up to date (0 missing sources to ingest in %s).\n' "$RNEX_WIKI_REL_DIR"
      return 0
    fi
    compile_root_index_router || { _wiki_log_flush_batch 1; return 1; }
    append_wiki_log_entry "ingest" "updated: \`index.md\` (recompiled root router table)" || { _wiki_log_flush_batch 1; return 1; }
    _wiki_log_flush_batch 0 || return 1
    printf 'Ingested 0 missing source(s) into %s (rebalanced %s oversized shard(s)).\n' "$RNEX_WIKI_REL_DIR" "$_pre_splits"
    return 0
  fi

  _up_prefix="$(resolve_wiki_up_prefix)"
  _links_mode="${RNEX_WIKI_RELATIVE_LINKS:-rewrite}"
  _wiki_log_begin_batch || return 1

  _ims_rows="$(_wiki_mktemp_in "${RNEX_WORKSPACE_ROOT}/.rnex/tmp" ".ims_rows")" || { _wiki_log_flush_batch 1; return 1; }
  : > "$_ims_rows"
  if [ -s "$_missing_file" ]; then
    while IFS= read -r _rel_path <&3; do
      [ -n "$_rel_path" ] || continue
      _entry_line="$(build_wiki_entry_line "$_rel_path" "$_up_prefix" "$_links_mode")" || continue
      printf '%s\t%s\n' "$_rel_path" "$_entry_line" >> "$_ims_rows"
    done 3< "$_missing_file"
  fi

  _ingested_count="$(_wiki_batch_upsert_entries "$_ims_rows" "create")" || { rm -f "$_ims_rows"; _wiki_log_flush_batch 1; return 1; }
  rm -f "$_ims_rows"

  _splits_count="$(split_oversized_btree_shards "ingest")" || { _wiki_log_flush_batch 1; return 1; }
  if [ "$_ingested_count" -gt 0 ] || [ "${_splits_count:-0}" -gt 0 ] || [ ! -f "$RNEX_WIKI_INDEX_FILE" ]; then
    _idx_existed=0; [ -f "$RNEX_WIKI_INDEX_FILE" ] && _idx_existed=1
    compile_root_index_router || { _wiki_log_flush_batch 1; return 1; }
    if [ "$_idx_existed" -eq 1 ]; then
      append_wiki_log_entry "ingest" "updated: \`index.md\` (recompiled root router table)" || { _wiki_log_flush_batch 1; return 1; }
    else
      append_wiki_log_entry "ingest" "created: \`index.md\` (root router table)" || { _wiki_log_flush_batch 1; return 1; }
    fi
  fi

  if [ "$_ingested_count" -gt 0 ]; then
    append_wiki_log_entry "ingest" "Ingested ${_ingested_count} missing source(s) from ${_arg_label:-configured sources} into ${RNEX_WIKI_REL_DIR}." || { _wiki_log_flush_batch 1; return 1; }
  fi
  _wiki_log_flush_batch 0 || return 1
  printf 'Ingested %s missing source(s) into %s.\n' "$_ingested_count" "$RNEX_WIKI_REL_DIR"
}

force_reingest_sources_into_btree() {
  _fr_cand_file="$1"; _fr_arg_label="$2"
  mkdir -p "$RNEX_WIKI_ROOT" || return 1
  ensure_baseline_flat_shards || return 1

  _fr_up_prefix="$(resolve_wiki_up_prefix)"
  _fr_links_mode="${RNEX_WIKI_RELATIVE_LINKS:-rewrite}"
  _fr_tmp_dir="${RNEX_WORKSPACE_ROOT}/.rnex/tmp"
  mkdir -p "$_fr_tmp_dir" || return 1

  _fr_existing_map="$(_wiki_mktemp_in "$_fr_tmp_dir" ".force_exist")" || return 1
  : > "$_fr_existing_map"
  for _fr_shard in "${RNEX_WIKI_ROOT}"/repo-nexus*.md "${RNEX_WIKI_ROOT}"/repos-*.md; do
    [ -f "$_fr_shard" ] || continue
    _fr_bname="${_fr_shard##*/}"
    is_wiki_meta_file "$_fr_bname" && continue
    _fr_sid="${_fr_bname%.md}"
    LC_ALL=C awk -v sid="$_fr_sid" "${RNEX_WIKI_AWK_LIB}"'
      /^- \*\*/ { rel = get_rel_path($0); if (rel != "") printf "%s\t%s\t%s\n", rel, sid, $0 }
    ' "$_fr_shard" >> "$_fr_existing_map" || { rm -f "$_fr_existing_map"; return 1; }
  done

  _fr_cand_rows="$(_wiki_mktemp_in "$_fr_tmp_dir" ".force_crows")" || { rm -f "$_fr_existing_map"; return 1; }
  : > "$_fr_cand_rows"
  if [ -s "$_fr_cand_file" ]; then
    while IFS= read -r _fr_rel <&3; do
      [ -n "$_fr_rel" ] || continue
      _fr_new_line="$(build_wiki_entry_line "$_fr_rel" "$_fr_up_prefix" "$_fr_links_mode")" || continue
      _fr_base_id="$(derive_shard_id_for_workspace_path "$_fr_rel")"
      _fr_title="$(extract_entry_title "$_fr_new_line")"
      _fr_exp_shard_file="$(resolve_target_btree_shard_file "$_fr_base_id" "$_fr_title" "$_fr_rel")"
      _fr_exp_sid="${_fr_exp_shard_file##*/}"; _fr_exp_sid="${_fr_exp_sid%.md}"
      printf '%s\t%s\t%s\n' "$_fr_rel" "$_fr_exp_sid" "$_fr_new_line" >> "$_fr_cand_rows"
    done 3< "$_fr_cand_file"
  fi

  _fr_remove_paths="$(_wiki_mktemp_in "$_fr_tmp_dir" ".force_rm")" || { rm -f "$_fr_existing_map" "$_fr_cand_rows"; return 1; }
  _fr_update_lines="$(_wiki_mktemp_in "$_fr_tmp_dir" ".force_upd")" || { rm -f "$_fr_existing_map" "$_fr_cand_rows" "$_fr_remove_paths"; return 1; }
  _fr_create_lines="$(_wiki_mktemp_in "$_fr_tmp_dir" ".force_new")" || { rm -f "$_fr_existing_map" "$_fr_cand_rows" "$_fr_remove_paths" "$_fr_update_lines"; return 1; }
  : > "$_fr_remove_paths"; : > "$_fr_update_lines"; : > "$_fr_create_lines"

  # Single-pass O(N) classification joining candidate rows against existing shard map
  if [ -s "$_fr_cand_rows" ]; then
    LC_ALL=C awk -F '\t' \
      -v rm_f="$_fr_remove_paths" -v upd_f="$_fr_update_lines" -v new_f="$_fr_create_lines" '
      NR == FNR {
        rel = $1; sid = $2; line = substr($0, length(rel) + length(sid) + 3)
        cnt[rel]++
        ex_key[rel SUBSEP cnt[rel]] = sid "\t" line
        next
      }
      {
        rel = $1; exp_sid = $2; new_line = substr($0, length(rel) + length(exp_sid) + 3)
        c = cnt[rel] + 0
        if (c == 0) {
          printf "%s\t%s\n", rel, new_line > new_f
        } else if (c == 1 && ex_key[rel SUBSEP 1] == (exp_sid "\t" new_line)) {
          next
        } else {
          print rel > rm_f
          printf "%s\t%s\n", rel, new_line > upd_f
        }
      }
    ' "$_fr_existing_map" "$_fr_cand_rows" || {
      rm -f "$_fr_existing_map" "$_fr_cand_rows" "$_fr_remove_paths" "$_fr_update_lines" "$_fr_create_lines"
      return 1
    }
  fi
  rm -f "$_fr_existing_map" "$_fr_cand_rows"

  _wiki_log_begin_batch || { rm -f "$_fr_remove_paths" "$_fr_update_lines" "$_fr_create_lines"; return 1; }

  if [ -s "$_fr_remove_paths" ]; then
    remove_wiki_entries_for_paths "$_fr_remove_paths" || {
      rm -f "$_fr_remove_paths" "$_fr_update_lines" "$_fr_create_lines"; _wiki_log_flush_batch 1; return 1
    }
  fi
  rm -f "$_fr_remove_paths"

  _fr_created_count="$(_wiki_batch_upsert_entries "$_fr_create_lines" "create")" || {
    rm -f "$_fr_update_lines" "$_fr_create_lines"; _wiki_log_flush_batch 1; return 1
  }
  rm -f "$_fr_create_lines"

  _fr_updated_count="$(_wiki_batch_upsert_entries "$_fr_update_lines" "update")" || {
    rm -f "$_fr_update_lines"; _wiki_log_flush_batch 1; return 1
  }
  rm -f "$_fr_update_lines"

  _fr_pruned=0; _fr_consolidated=0
  if [ "$_fr_updated_count" -gt 0 ]; then
    _fr_pruned="$(prune_empty_btree_shards "ingest")" || { _wiki_log_flush_batch 1; return 1; }
    _fr_consolidated="$(consolidate_gapped_sub_shards "ingest")" || { _wiki_log_flush_batch 1; return 1; }
  fi
  _fr_splits="$(split_oversized_btree_shards "ingest")" || { _wiki_log_flush_batch 1; return 1; }

  _fr_total_changes=$((_fr_created_count + _fr_updated_count))
  if [ "$_fr_total_changes" -eq 0 ] && [ "${_fr_pruned:-0}" -eq 0 ] && [ "${_fr_consolidated:-0}" -eq 0 ] && [ "${_fr_splits:-0}" -eq 0 ] && [ -f "$RNEX_WIKI_INDEX_FILE" ]; then
    _wiki_log_flush_batch 0
    printf 'Wiki is up to date (0 sources changed in %s).\n' "$RNEX_WIKI_REL_DIR"
    return 0
  fi

  _fr_idx_existed=0; [ -f "$RNEX_WIKI_INDEX_FILE" ] && _fr_idx_existed=1
  compile_root_index_router || { _wiki_log_flush_batch 1; return 1; }
  if [ "$_fr_idx_existed" -eq 1 ]; then
    append_wiki_log_entry "ingest" "updated: \`index.md\` (recompiled root router table)" || { _wiki_log_flush_batch 1; return 1; }
  else
    append_wiki_log_entry "ingest" "created: \`index.md\` (root router table)" || { _wiki_log_flush_batch 1; return 1; }
  fi

  if [ "$_fr_total_changes" -gt 0 ]; then
    append_wiki_log_entry "ingest" "Force-ingested ${_fr_total_changes} source(s) (${_fr_created_count} created, ${_fr_updated_count} updated) from ${_fr_arg_label:-configured sources} into ${RNEX_WIKI_REL_DIR}." || { _wiki_log_flush_batch 1; return 1; }
  fi
  _wiki_log_flush_batch 0 || return 1
  printf 'Ingested %s source(s) (%s created, %s updated) into %s.\n' \
    "$_fr_total_changes" "$_fr_created_count" "$_fr_updated_count" "$RNEX_WIKI_REL_DIR"
}
