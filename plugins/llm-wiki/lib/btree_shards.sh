#!/bin/sh
# shellcheck shell=sh
# shellcheck disable=SC2016
# =============================================================================
# plugins/llm-wiki/lib/btree_shards.sh — B-Tree shard routing, splitting & index
# =============================================================================

if [ "${RNEX_LLM_WIKI_BTREE_SHARDS_SH_SOURCED:-0}" = "1" ]; then
  # shellcheck disable=SC2317
  return 0 2>/dev/null || exit 0
fi
RNEX_LLM_WIKI_BTREE_SHARDS_SH_SOURCED=1

# Canonical B-Tree sub-shard suffix range matcher shared across router, splitter, and lint.
_WIKI_AWK_BTREE_RANGE='
function btree_parse_suffix(sfx, out,   dash, sp, ep) {
  out["valid"] = 0; out["sp"] = ""; out["ep"] = ""; out["k"] = 0
  if (match(sfx, /^[a-z]+-[a-z]+$/)) {
    dash = index(sfx, "-")
    sp = substr(sfx, 1, dash - 1); ep = substr(sfx, dash + 1)
    if (length(sp) == length(ep) && sp <= ep) {
      out["valid"] = 1; out["sp"] = sp; out["ep"] = ep; out["k"] = length(sp)
    }
  } else if (match(sfx, /^[a-z]+$/)) {
    out["valid"] = 1; out["sp"] = sfx; out["ep"] = sfx; out["k"] = length(sfx)
  }
  return out["valid"]
}
function btree_key_in_range(key, sp, ep, k,   pfx) {
  if (k <= 0) return 1
  pfx = substr(key, 1, k)
  while (length(pfx) < k) pfx = pfx "a"
  return ((sp == "a" && pfx < sp) || (pfx >= sp && (ep == "z" || pfx <= ep)))
}
'

_validate_wiki_base_id() {
  case "${1:-}" in
    ''|.|..|*..*|-*|*/*|*\\*|*[!a-z0-9._-]*) return 1 ;;
    repo-nexus|repo-nexus-[a-z0-9._-]*|repos-[a-z0-9._-]*) return 0 ;;
    *) return 1 ;;
  esac
}

_assert_wiki_target_safe() {
  _awt_path="${1:-}"
  [ -n "$_awt_path" ] || return 1
  case "/$_awt_path/" in */../*) return 1 ;; esac
  [ ! -L "$_awt_path" ] || return 1
  if [ -e "$_awt_path" ] && [ ! -f "$_awt_path" ]; then return 1; fi
  _awt_w_canon="$(cd -P -- "$RNEX_WIKI_ROOT" 2>/dev/null && pwd -P)" || return 1
  _awt_p_canon="$(cd -P -- "${_awt_path%/*}" 2>/dev/null && pwd -P)" || return 1
  case "${_awt_p_canon}/${_awt_path##*/}" in "${_awt_w_canon}"/?*) return 0 ;; *) return 1 ;; esac
}

is_wiki_meta_file() {
  _iwmf_base="$1"
  _iwmf_idx="${RNEX_WIKI_INDEX_FILE##*/}"
  _iwmf_log="${RNEX_WIKI_LOG_FILE##*/}"
  [ "$_iwmf_base" = "$_iwmf_idx" ] || [ "$_iwmf_base" = "$_iwmf_log" ] || \
  [ "$_iwmf_base" = "index.md" ] || [ "$_iwmf_base" = "log.md" ]
}

ensure_baseline_flat_shards() {
  mkdir -p "$RNEX_WIKI_ROOT"
  _has_nexus_shard=0
  for _nf in "${RNEX_WIKI_ROOT}"/repo-nexus*.md; do
    if [ -L "$_nf" ]; then
      printf 'Error [wiki]: Refusing to operate on symbolic link shard: %s\n' "$_nf" >&2
      return 1
    fi
    [ -f "$_nf" ] && { _has_nexus_shard=1; break; }
  done
  if [ "$_has_nexus_shard" -eq 0 ]; then
    _eb_target="${RNEX_WIKI_ROOT}/repo-nexus.md"
    _assert_wiki_target_safe "$_eb_target" || {
      printf 'Error [wiki]: Refusing unsafe baseline shard target: %s\n' "$_eb_target" >&2; return 1
    }
    _eb_tmp="$(_wiki_mktemp_in "$RNEX_WIKI_ROOT" ".tmp.rn")" || return 1
    cat <<'EOF' > "$_eb_tmp" || { rm -f "$_eb_tmp"; return 1; }
# Wiki Shard: repo-nexus

- *(No source pages indexed for `repo-nexus` yet.)*
EOF
    _wiki_atomic_write "$_eb_target" "$_eb_tmp" 0644 || { rm -f "$_eb_tmp"; return 1; }
  fi
}

write_btree_shard_entries() {
  _wb_file="$1"; _wb_base_id="$2"; _wb_source="$3"; _wb_is_file="${4:-0}"
  _assert_wiki_target_safe "$_wb_file" || { printf 'Error [wiki]: Refusing unsafe shard target: %s\n' "$_wb_file" >&2; return 1; }
  _validate_wiki_base_id "$_wb_base_id" || { printf 'Error [wiki]: Refusing unsafe base shard id: %s\n' "$_wb_base_id" >&2; return 1; }

  _wb_dir="${_wb_file%/*}"
  _wb_sid="${_wb_file##*/}"; _wb_sid="${_wb_sid%.md}"
  _wb_merged="$(_wiki_mktemp_in "${RNEX_WORKSPACE_ROOT}/.rnex/tmp" ".mrg")" || return 1
  : > "$_wb_merged"
  [ -f "$_wb_file" ] && { LC_ALL=C grep '^- \*\*' "$_wb_file" >> "$_wb_merged" 2>/dev/null || true; }

  if [ "$_wb_is_file" = "1" ]; then
    [ -f "$_wb_source" ] && cat "$_wb_source" >> "$_wb_merged"
  else
    [ -n "$_wb_source" ] && printf '%s\n' "$_wb_source" >> "$_wb_merged"
  fi
  atomic_sort_unique_file "$_wb_merged" || { rm -f "$_wb_merged"; return 1; }

  _wb_tmp="$(_wiki_mktemp_in "$_wb_dir" ".wb")" || { rm -f "$_wb_merged"; return 1; }
  if ! { printf '# Wiki Index Shard: %s\n<!-- base: %s -->\n\n' "$_wb_sid" "$_wb_base_id" > "$_wb_tmp" && cat "$_wb_merged" >> "$_wb_tmp"; }; then
    rm -f "$_wb_merged" "$_wb_tmp"; return 1
  fi
  rm -f "$_wb_merged"
  _wiki_atomic_write "$_wb_file" "$_wb_tmp" 0644 || { rm -f "$_wb_tmp"; return 1; }
}

heal_entry_title_link_depth() {
  _hl_line="$1"; _hl_rel="$2"
  if [ -n "$_hl_rel" ] && [ -f "${RNEX_WORKSPACE_ROOT}/${_hl_rel}" ]; then
    _hl_expected="${RNEX_WIKI_UP_PREFIX:-../../}${_hl_rel}"
    _hl_curr=""
    case "$_hl_line" in
      '- **['*']('*')**'*)
        _hl_after_br="${_hl_line#*- **\[*\]\(}"
        _hl_curr="${_hl_after_br%%\)***}"
        [ "$_hl_curr" != "$_hl_after_br" ] || _hl_curr=""
        ;;
    esac
    if [ -n "$_hl_curr" ] && [ "$_hl_curr" != "$_hl_expected" ]; then
      _hl_title="$(extract_entry_title "$_hl_line")"
      _hl_rest="${_hl_line#*\*\* (\`"${_hl_rel}"\`)}"
      printf -- '- **[%s](%s)** (`%s`)%s\n' "$_hl_title" "$_hl_expected" "$_hl_rel" "$_hl_rest"
      return 0
    fi
  fi
  printf '%s\n' "$_hl_line"
  return 1
}

_compile_router_section() {
  _crs_title="$1"; _crs_pattern="$2"; _crs_out="$3"
  printf '\n## %s\n\n| Shard | Entries |\n| :--- | :--- |\n' "$_crs_title" >> "$_crs_out"
  _crs_found=0
  for _crs_shard in $_crs_pattern; do
    [ -f "$_crs_shard" ] || continue
    _crs_found=1
    _crs_bname="${_crs_shard##*/}"
    _crs_cnt="$(LC_ALL=C grep -c '^- \*\*' "$_crs_shard" 2>/dev/null || true)"
    printf '| [%s](%s) | %s |\n' "$_crs_bname" "$_crs_bname" "${_crs_cnt:-0}" >> "$_crs_out"
  done
  [ "$_crs_found" -eq 1 ] || printf '| *(none)* | 0 |\n' >> "$_crs_out"
}

compile_root_index_router() {
  ensure_baseline_flat_shards || return 1
  _idx_tmp="$(_wiki_mktemp_in "${RNEX_WIKI_INDEX_FILE%/*}" ".idx")" || return 1
  printf '# Wiki Index\n' > "$_idx_tmp"
  _compile_router_section '1. Repo Nexus Shards (`repo-nexus*.md`)' "${RNEX_WIKI_ROOT}/repo-nexus*.md" "$_idx_tmp"
  _compile_router_section '2. Member Repository Shards (`repos-*.md`)' "${RNEX_WIKI_ROOT}/repos-*.md" "$_idx_tmp"
  _wiki_atomic_write "$RNEX_WIKI_INDEX_FILE" "$_idx_tmp" 0644 || { rm -f "$_idx_tmp"; return 1; }
}

derive_base_id_for_shard() {
  _sid="$1"; _shard_path="${RNEX_WIKI_ROOT}/${_sid}.md"

  if [ -f "$_shard_path" ] && [ ! -L "$_shard_path" ]; then
    _meta_base="$(LC_ALL=C sed -n 's/^<!-- base: \(.*\) -->$/\1/p' "$_shard_path" 2>/dev/null | head -n 1)"
    if [ -n "$_meta_base" ] && _validate_wiki_base_id "$_meta_base"; then
      case "$_sid" in "$_meta_base"|"${_meta_base}-"*) printf '%s\n' "$_meta_base"; return 0 ;; esac
    fi
  fi

  case "$_sid" in
    repo-nexus) printf 'repo-nexus\n'; return 0 ;;
    repo-nexus-*)
      _after_rn="${_sid#repo-nexus-}"; _best_rn_base=""
      for _top_d in "${RNEX_WORKSPACE_ROOT}"/* "${RNEX_WORKSPACE_ROOT}"/.[!.]* "${RNEX_WORKSPACE_ROOT}"/..?*; do
        [ -d "$_top_d" ] || continue
        _top_bname="${_top_d##*/}"
        case "$_top_bname" in .git|.rnex|"${RNEX_CFG_REPOS_DIR:-repos}") continue ;; esac
        _top_slug="$(normalize_slug_id "$_top_bname" 2>/dev/null)" || continue
        case "$_after_rn" in
          "${_top_slug}"|"${_top_slug}-"*)
            _cand_base="repo-nexus-${_top_slug}"
            [ "${#_cand_base}" -gt "${#_best_rn_base}" ] && _best_rn_base="$_cand_base"
            ;;
        esac
      done
      [ -n "$_best_rn_base" ] && { printf '%s\n' "$_best_rn_base"; return 0; }
      ;;
    repos-*)
      _after_rep="${_sid#repos-}"; _rep_dir="${RNEX_CFG_REPOS_DIR:-repos}"; _best_rep_base=""
      for _m_dir in "${RNEX_WORKSPACE_ROOT}/${_rep_dir}"/*; do
        [ -d "$_m_dir" ] || continue
        _m_slug="$(normalize_slug_id "${_m_dir##*/}" 2>/dev/null)" || continue
        case "$_after_rep" in
          "${_m_slug}"|"${_m_slug}-"*)
            _cand_base="repos-${_m_slug}"
            [ "${#_cand_base}" -gt "${#_best_rep_base}" ] && _best_rep_base="$_cand_base"
            for _sub_dir in "$_m_dir"/* "$_m_dir"/.[!.]* "$_m_dir"/..?*; do
              [ -d "$_sub_dir" ] || continue
              _sub_bname="${_sub_dir##*/}"
              case "$_sub_bname" in .git|.rnex) continue ;; esac
              _sub_slug="$(normalize_slug_id "$_sub_bname" 2>/dev/null)" || continue
              case "$_after_rep" in
                "${_m_slug}-${_sub_slug}"|"${_m_slug}-${_sub_slug}-"*)
                  _cand_sub="repos-${_m_slug}-${_sub_slug}"
                  [ "${#_cand_sub}" -gt "${#_best_rep_base}" ] && _best_rep_base="$_cand_sub"
                  ;;
              esac
            done
            ;;
        esac
      done
      [ -n "$_best_rep_base" ] && { printf '%s\n' "$_best_rep_base"; return 0; }
      ;;
  esac

  _stripped="$(printf '%s\n' "$_sid" | LC_ALL=C awk '
    {
      s = $0
      if (match(s, /-[a-z]+-[a-z]+$/)) {
        sfx = substr(s, RSTART + 1); base = substr(s, 1, RSTART - 1)
        dash = index(sfx, "-"); sp = substr(sfx, 1, dash - 1); ep = substr(sfx, dash + 1)
        if (length(sp) == length(ep) && sp <= ep && base != "repo" && base != "repos") { print base; next }
      }
      print s
    }
  ')"
  _final_base="${_stripped:-$_sid}"
  _validate_wiki_base_id "$_final_base" || return 1
  printf '%s\n' "$_final_base"
}

resolve_target_btree_shard_file() {
  _s_id="$1"; _doc_title="$2"; _doc_path="${3:-}"
  _base_file="${RNEX_WIKI_ROOT}/${_s_id}.md"
  _cand_files=""
  for _f in "${RNEX_WIKI_ROOT}/${_s_id}-"*.md; do
    [ -f "$_f" ] || continue
    _f_sid="${_f##*/}"; _f_sid="${_f_sid%.md}"
    [ "$(derive_base_id_for_shard "$_f_sid")" = "$_s_id" ] && _cand_files="${_cand_files}${_f}
"
  done
  if [ -z "$_cand_files" ]; then printf '%s\n' "$_base_file"; return 0; fi

  printf '%s' "$_cand_files" | LC_ALL=C \
    _RTBS_SID="$_s_id" _RTBS_TITLE="$_doc_title" _RTBS_PATH="$_doc_path" _RTBS_DEF="$_base_file" \
    awk "${RNEX_WIKI_AWK_LIB}${_WIKI_AWK_BTREE_RANGE}"'
    BEGIN {
      sid = ENVIRON["_RTBS_SID"]; title = ENVIRON["_RTBS_TITLE"]; path = ENVIRON["_RTBS_PATH"]
      def_file = ENVIRON["_RTBS_DEF"]; t = btree_sort_key(title, path)
      prefix = sid "-"; matched_child = ""; max_match_k = -1
    }
    {
      f = $0; if (f == "" || f == def_file) next
      sub_id = f; sub(/^.*\//, "", sub_id); sub(/\.md$/, "", sub_id)
      if (index(sub_id, prefix) != 1) next
      sub_suffix = substr(sub_id, length(prefix) + 1)
      if (!btree_parse_suffix(sub_suffix, rng)) next
      if (btree_key_in_range(t, rng["sp"], rng["ep"], rng["k"])) {
        if (rng["k"] > max_match_k) { max_match_k = rng["k"]; matched_child = f }
      }
    }
    END { print (matched_child != "") ? matched_child : def_file }
  '
}

upsert_wiki_entry_line() {
  _ue_line="$1"; _ue_base="${2:-}"
  _ue_rel="$(extract_entry_rel_path "$_ue_line")"
  _ue_title="$(extract_entry_title "$_ue_line")"
  [ -n "$_ue_base" ] || _ue_base="$(derive_shard_id_for_workspace_path "$_ue_rel")"
  _ue_target="$(resolve_target_btree_shard_file "$_ue_base" "$_ue_title" "$_ue_rel")"
  _ue_existed=0; [ -f "$_ue_target" ] && _ue_existed=1
  write_btree_shard_entries "$_ue_target" "$_ue_base" "$_ue_line" "0" || return 1
  _ue_tid="${_ue_target##*/}"; _ue_tid="${_ue_tid%.md}"
  printf '%s|%s\n' "$_ue_tid" "$_ue_existed"
}

reroute_wiki_entry_line() {
  _rr_line="$1"; _rr_fallback_base="$2"
  _rr_rel="$(extract_entry_rel_path "$_rr_line")"
  _rr_title="$(extract_entry_title "$_rr_line")"
  _rr_base_id=""; [ -n "$_rr_rel" ] || _rr_base_id="$_rr_fallback_base"
  _rr_line="$(heal_entry_title_link_depth "$_rr_line" "$_rr_rel" || true)"
  _rr_result="$(upsert_wiki_entry_line "$_rr_line" "$_rr_base_id")" || return 1
  printf '%s|%s\n' "${_rr_result%%|*}" "$_rr_title"
}

split_oversized_btree_shards() {
  _action="$1"; _max_entries="${RNEX_WIKI_BTREE_SHARD_MAX_ENTRIES:-100}"
  _iteration=0; _split_occurred=1; _total_splits=0
  _split_tmp_dir="${RNEX_WORKSPACE_ROOT}/.rnex/tmp"

  while [ "$_split_occurred" -eq 1 ] && [ "$_iteration" -lt 500 ]; do
    _split_occurred=0; _iteration=$((_iteration + 1))
    for _shard_cand in "${RNEX_WIKI_ROOT}"/repo-nexus*.md "${RNEX_WIKI_ROOT}"/repos-*.md; do
      [ -f "$_shard_cand" ] || continue
      _s_bname="${_shard_cand##*/}"
      is_wiki_meta_file "$_s_bname" && continue
      _cnt="$(LC_ALL=C grep -c '^- \*\*' "$_shard_cand" 2>/dev/null || true)"
      [ -n "$_cnt" ] || _cnt=0
      [ "$_cnt" -gt "$_max_entries" ] || continue

      _s_id="${_s_bname%.md}"
      _base_id="$(derive_base_id_for_shard "$_s_id")"
      _entries_all="$(_wiki_mktemp_in "$_split_tmp_dir" ".split_all")" || return 1
      LC_ALL=C grep '^- \*\*' "$_shard_cand" > "$_entries_all" 2>/dev/null || : > "$_entries_all"
      [ -s "$_entries_all" ] || { rm -f "$_entries_all"; continue; }

      _part1_tmp="$(_wiki_mktemp_in "$_split_tmp_dir" ".split_p1")" || { rm -f "$_entries_all"; return 1; }
      _part2_tmp="$(_wiki_mktemp_in "$_split_tmp_dir" ".split_p2")" || { rm -f "$_entries_all" "$_part1_tmp"; return 1; }

      _child_names="$(LC_ALL=C awk \
        -v shard_id="$_s_id" -v base_id="$_base_id" \
        -v part1_file="$_part1_tmp" -v part2_file="$_part2_tmp" \
        "${RNEX_WIKI_AWK_LIB}${_WIKI_AWK_BTREE_RANGE}"'
        BEGIN { alpha = "abcdefghijklmnopqrstuvwxyz"; lines_count = 0 }
        { lines_count++; lines[lines_count] = $0; titles[lines_count] = get_title($0); paths[lines_count] = get_path($0) }
        END {
          if (lines_count == 0) exit 0
          for (i = 1; i <= lines_count; i++) keys[i] = btree_sort_key(titles[i], (paths[i] != "" ? paths[i] : ("item" i)))
          suffix = (shard_id == base_id) ? "" : substr(shard_id, length(base_id) + 2)
          if (suffix != "" && btree_parse_suffix(suffix, rng)) { S = rng["sp"]; E = rng["ep"]; K = rng["k"] }
          else { S = "a"; E = "z"; K = 1 }

          L = 1
          while (L <= length(S) && L <= length(E) && substr(S, L, 1) == substr(E, L, 1)) L++
          if (L <= length(S)) K = L
          else { P = S; K = length(S) + 1; S = P "a"; E = P "z" }

          loop_limit = 0
          while (loop_limit++ < 120) {
            min_c = ""; max_c = ""
            for (i = 1; i <= lines_count; i++) {
              c = substr(keys[i], K, 1); if (c < "a" || c > "z") c = "a"
              if (min_c == "" || c < min_c) min_c = c; if (max_c == "" || c > max_c) max_c = c
            }
            if (min_c == max_c && min_c >= "a" && min_c <= "z") {
              P = (K > 1) ? substr(S, 1, K - 1) : ""; K++; S = P min_c "a"; E = P min_c "z"; continue
            }
            if (S != E) {
              P = (K > 1) ? substr(S, 1, K - 1) : ""; S_k = substr(S, 1, K); E_k = substr(E, 1, K)
              ord_S = index(alpha, substr(S_k, K, 1)); ord_E = index(alpha, substr(E_k, K, 1)); len = ord_E - ord_S + 1
              if (len >= 2) {
                mid = ord_S + int(len / 2) - 1
                r1_s = S_k; r1_e = P substr(alpha, mid, 1); r2_s = P substr(alpha, mid + 1, 1); r2_e = E_k
                sfx1 = (r1_s == r1_e) ? r1_s : (r1_s "-" r1_e); sfx2 = (r2_s == r2_e) ? r2_s : (r2_s "-" r2_e)
                cnt1 = 0; cnt2 = 0
                for (i = 1; i <= lines_count; i++) {
                  pfx = substr(keys[i], 1, K); while (length(pfx) < K) pfx = pfx "a"
                  if ((r1_s == (P "a") && pfx < r1_s) || pfx <= r1_e) cnt1++; else cnt2++
                }
                if (cnt1 > 0 && cnt2 > 0) {
                  for (i = 1; i <= lines_count; i++) {
                    pfx = substr(keys[i], 1, K); while (length(pfx) < K) pfx = pfx "a"
                    if ((r1_s == (P "a") && pfx < r1_s) || pfx <= r1_e) print lines[i] >> part1_file
                    else print lines[i] >> part2_file
                  }
                  printf "%s|%s\n", base_id "-" sfx1, base_id "-" sfx2; exit 0
                } else if (cnt1 == lines_count) { S = r1_s; E = r1_e; continue }
                else if (cnt2 == lines_count)   { S = r2_s; E = r2_e; continue }
                else break
              } else { E = S }
            }
            if (S == E) { P = S; K++; S = P "a"; E = P "z" }
          }
        }
      ' "$_entries_all")"
      rm -f "$_entries_all"

      _c1_id="${_child_names%%|*}"; _c2_id="${_child_names#*|}"
      if [ -z "$_c1_id" ] || [ -z "$_c2_id" ] || [ "$_c1_id" = "$_c2_id" ] || [ "$_c1_id" = "$_s_id" ] || [ "$_c2_id" = "$_s_id" ]; then
        rm -f "$_part1_tmp" "$_part2_tmp"; continue
      fi

      _wrote_any=0
      for _cid_pair in "${_c1_id}|${_part1_tmp}" "${_c2_id}|${_part2_tmp}"; do
        _cid="${_cid_pair%%|*}"; _ctmp="${_cid_pair#*|}"
        [ -n "$_cid" ] && [ -s "$_ctmp" ] || continue
        _cfile="${RNEX_WIKI_ROOT}/${_cid}.md"
        _cex=0; [ -f "$_cfile" ] && _cex=1
        write_btree_shard_entries "$_cfile" "$_base_id" "$_ctmp" "1" || { rm -f "$_part1_tmp" "$_part2_tmp"; return 1; }
        if [ "$_cex" -eq 1 ]; then
          append_wiki_log_entry "$_action" "updated: \`${_cid}.md\` (split sub-shard)" || { rm -f "$_part1_tmp" "$_part2_tmp"; return 1; }
        else
          append_wiki_log_entry "$_action" "created: \`${_cid}.md\` (split sub-shard)" || { rm -f "$_part1_tmp" "$_part2_tmp"; return 1; }
        fi
        _wrote_any=1
      done
      rm -f "$_part1_tmp" "$_part2_tmp"
      if [ "$_wrote_any" -eq 1 ]; then
        rm -f "$_shard_cand" || return 1
        append_wiki_log_entry "$_action" "deleted: \`${_s_id}.md\` (split into sub-shards)" || return 1
        _split_occurred=1; _total_splits=$((_total_splits + 1))
      fi
    done
  done
  printf '%s\n' "$_total_splits"
}

consolidate_gapped_sub_shards() {
  _cg_action="${1:-lint}"; _cg_count=0
  for _cg_sub in "${RNEX_WIKI_ROOT}"/repo-nexus*.md "${RNEX_WIKI_ROOT}"/repos-*.md; do
    [ -f "$_cg_sub" ] || continue
    _cg_bname="${_cg_sub##*/}"
    is_wiki_meta_file "$_cg_bname" && continue
    _cg_sid="${_cg_bname%.md}"
    _cg_base="$(derive_base_id_for_shard "$_cg_sid")"
    [ "$_cg_sid" != "$_cg_base" ] || continue
    _cg_base_file="${RNEX_WIKI_ROOT}/${_cg_base}.md"
    if [ -f "$_cg_base_file" ]; then
      _cg_entries="$(_wiki_mktemp_in "${RNEX_WORKSPACE_ROOT}/.rnex/tmp" ".cg_ent")" || return 1
      LC_ALL=C grep '^- \*\*' "$_cg_sub" > "$_cg_entries" 2>/dev/null || : > "$_cg_entries"
      write_btree_shard_entries "$_cg_base_file" "$_cg_base" "$_cg_entries" "1" || { rm -f "$_cg_entries"; return 1; }
      rm -f "$_cg_entries"
      rm -f "$_cg_sub" || return 1
      _cg_count=$((_cg_count + 1))
      append_wiki_log_entry "$_cg_action" "deleted: \`${_cg_bname}\` (consolidated gapped sub-shard into \`${_cg_base}.md\`)" || return 1
    fi
  done
  printf '%s\n' "$_cg_count"
}

remove_wiki_entries_for_paths() {
  _rwe_paths_file="$1"
  [ -s "$_rwe_paths_file" ] || return 0
  for _rwe_shard in "${RNEX_WIKI_ROOT}"/repo-nexus*.md "${RNEX_WIKI_ROOT}"/repos-*.md; do
    [ -f "$_rwe_shard" ] || continue
    is_wiki_meta_file "${_rwe_shard##*/}" && continue
    _rwe_tmp="$(_wiki_mktemp_in "$RNEX_WIKI_ROOT" ".rwe")" || return 1
    _rwe_removed="$(LC_ALL=C awk -v targets_file="$_rwe_paths_file" -v out_file="$_rwe_tmp" "${RNEX_WIKI_AWK_LIB}"'
      BEGIN {
        while ((getline p < targets_file) > 0) { gsub(/\r/, "", p); if (p != "") drop[p] = 1 }
        close(targets_file); removed = 0
      }
      /^- \*\*/ { rel = get_rel_path($0); if (rel != "" && (rel in drop)) { removed++; next } }
      { print $0 > out_file }
      END { print removed }
    ' "$_rwe_shard")" || { rm -f "$_rwe_tmp"; return 1; }
    if [ -n "$_rwe_removed" ] && [ "$_rwe_removed" -gt 0 ]; then
      _wiki_atomic_write "$_rwe_shard" "$_rwe_tmp" 0644 || { rm -f "$_rwe_tmp"; return 1; }
    else
      rm -f "$_rwe_tmp"
    fi
  done
}

touch_base_shard_if_siblings_exist() {
  _tbs_base="$1"
  _validate_wiki_base_id "$_tbs_base" || return 1
  for _tbs_sib in "${RNEX_WIKI_ROOT}/${_tbs_base}-"*.md; do
    if [ -f "$_tbs_sib" ] && [ ! -L "$_tbs_sib" ]; then
      _tbs_base_file="${RNEX_WIKI_ROOT}/${_tbs_base}.md"
      _assert_wiki_target_safe "$_tbs_base_file" || return 1
      if [ ! -f "$_tbs_base_file" ]; then
        _tbs_tmp="$(_wiki_mktemp_in "$RNEX_WIKI_ROOT" ".tmp.tbs")" || return 1
        printf '# Wiki Index Shard: %s\n<!-- base: %s -->\n\n' "$_tbs_base" "$_tbs_base" > "$_tbs_tmp" || { rm -f "$_tbs_tmp"; return 1; }
        _wiki_atomic_write "$_tbs_base_file" "$_tbs_tmp" 0644 || { rm -f "$_tbs_tmp"; return 1; }
      fi
      break
    fi
  done
}

prune_empty_btree_shards() {
  _pes_action="${1:-ingest}"; _pes_removed=0
  for _pes_shard in "${RNEX_WIKI_ROOT}"/repo-nexus*.md "${RNEX_WIKI_ROOT}"/repos-*.md; do
    [ -f "$_pes_shard" ] || continue
    _pes_bname="${_pes_shard##*/}"
    if is_wiki_meta_file "$_pes_bname" || [ "$_pes_bname" = "repo-nexus.md" ]; then continue; fi
    _pes_cnt="$(LC_ALL=C grep -c '^- \*\*' "$_pes_shard" 2>/dev/null || true)"
    [ -n "$_pes_cnt" ] || _pes_cnt=0
    if [ "$_pes_cnt" -eq 0 ]; then
      _pes_sid="${_pes_bname%.md}"
      _pes_base="$(derive_base_id_for_shard "$_pes_sid")" || return 1
      rm -f "$_pes_shard" || return 1
      _pes_removed=$((_pes_removed + 1))
      append_wiki_log_entry "$_pes_action" "deleted: \`${_pes_bname}\` (empty shard pruned)" || return 1
      [ "$_pes_sid" != "$_pes_base" ] && { touch_base_shard_if_siblings_exist "$_pes_base" || return 1; }
    fi
  done
  ensure_baseline_flat_shards || return 1
  printf '%s\n' "$_pes_removed"
}
