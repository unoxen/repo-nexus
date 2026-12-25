#!/bin/sh
# shellcheck shell=sh
# ============================================================================
# lib/yaml/query.sh — Generic N-level YAML path queries, list parsing, and section reads
# ============================================================================

: "${_wy:=}" "${_wly:=}"

# Read a top-level scalar property matching a regex pattern from a YAML file.
_yaml_top_level_from_file() {
  _ytf_f="$1"; _ytf_pat="$2"
  [ -f "$_ytf_f" ] || return 0
  # shellcheck disable=SC2016
  LC_ALL=C _YTF_PAT="^(${_ytf_pat})\$" awk "${_RNEX_YAML_AWK_LEX}"'
    BEGIN { pat = ENVIRON["_YTF_PAT"]; val = "" }
    {
      cl = strip_comment($0)
      if (cl == "" || substr(cl, 1, 1) ~ /[ \t]/) next
      cp = find_colon(cl)
      if (cp <= 0) next
      k = unquote_val(substr(cl, 1, cp - 1))
      if (k !~ pat) next
      rhs = trim(substr(cl, cp + 1))
      if (substr(rhs, 1, 1) == "{" || substr(rhs, 1, 1) == "[") { val = ""; next }
      val = unquote_val(rhs)
    }
    END { if (length(val) > 0) print val }
  ' "$_ytf_f"
}

# Read the top-level reposDir setting from .local.rnex.yaml or rnex.yaml.
yaml_get_repos_dir() {
  _yaml_resolve_files
  _ygrd_val="$(_yaml_top_level_from_file "$_wly" "reposDir")"
  [ -n "$_ygrd_val" ] || _ygrd_val="$(_yaml_top_level_from_file "$_wy" "reposDir")"

  while :; do
    case "$_ygrd_val" in
      [[:space:]]*) _ygrd_val="${_ygrd_val#[[:space:]]}" ;;
      *[[:space:]]) _ygrd_val="${_ygrd_val%[[:space:]]}" ;;
      *) break ;;
    esac
  done

  if command -v clean_rel_subpath >/dev/null 2>&1; then
    _ygrd_val="$(clean_rel_subpath "$_ygrd_val")"
  else
    while [ "${_ygrd_val#./}" != "$_ygrd_val" ]; do _ygrd_val="${_ygrd_val#./}"; done
    while [ "$_ygrd_val" != "${_ygrd_val%/}" ] && [ -n "${_ygrd_val%/}" ]; do _ygrd_val="${_ygrd_val%/}"; done
  fi

  case "$_ygrd_val" in
    ''|.|/*|..|../*|*/..|*/../*) _ygrd_val="repos" ;;
  esac

  printf '%s' "$_ygrd_val"
}

# Extract all item keys defined under a top-level section (block map, sequence, or flow map).
_yaml_section_keys() {
  _ysk_f="$1"; _ysk_sec="$2"
  [ -f "$_ysk_f" ] || return 0
  # shellcheck disable=SC2016
  LC_ALL=C _YSK_SEC="$_ysk_sec" awk "${_RNEX_YAML_AWK_LEX}"'
    function emit_inline_map_keys(pv,    segs, n, i, cp, k) {
      pv = trim(pv)
      if (length(pv) < 2 || substr(pv, 1, 1) != "{" || substr(pv, length(pv), 1) != "}") return
      n = split_flow_csv(substr(pv, 2, length(pv) - 2), segs)
      for (i = 1; i <= n; i++) {
        cp = find_colon(segs[i])
        if (cp > 0) {
          k = unquote_val(substr(segs[i], 1, cp - 1))
          if (length(k) > 0) print k
        }
      }
    }
    BEGIN { sec = ENVIRON["_YSK_SEC"]; in_sec = 0; sec_indent = -1 }
    {
      cl = strip_comment($0)
      if (cl == "") next
      match(cl, /^[ \t]*/); indent = RLENGTH; trimmed = substr(cl, indent + 1)
      if (trimmed == "") next
    }
    indent == 0 && !is_seq_line(trimmed) {
      cp = find_colon(trimmed)
      if (cp > 0 && unquote_val(substr(trimmed, 1, cp - 1)) == sec) {
        pv = trim(substr(trimmed, cp + 1))
        if (pv == "") { in_sec = 1; sec_indent = -1 }
        else if (substr(pv, 1, 1) == "{") { emit_inline_map_keys(pv); in_sec = 0 }
        else in_sec = 0
        next
      }
      in_sec = 0; next
    }
    !in_sec { next }
    in_sec && sec_indent == -1 && indent > 0 { sec_indent = indent }
    in_sec && indent == sec_indent {
      if (sec == "plugins" && is_seq_line(trimmed)) {
        line = trim(substr(trimmed, 2))
        cp = find_colon(line)
        if (cp > 0) line = trim(substr(line, 1, cp - 1))
        line = unquote_val(line)
        if (length(line) > 0) print line
      } else if (!is_seq_line(trimmed)) {
        cp = find_colon(trimmed)
        if (cp > 0) {
          k = unquote_val(substr(trimmed, 1, cp - 1))
          if (length(k) > 0) print k
        }
      }
    }
  ' "$_ysk_f"
}

# Read the direct scalar property ($key) within an item ($item) of a section ($sec).
_yaml_section_get() {
  _ysg_f="$1"; _ysg_sec="$2"; _ysg_item="$3"; _ysg_key="$4"
  [ -f "$_ysg_f" ] || return 0
  # shellcheck disable=SC2016
  LC_ALL=C _YSG_SEC="$_ysg_sec" _YSG_ITEM="$_ysg_item" _YSG_KEY="$_ysg_key" \
    awk "${_RNEX_YAML_AWK_LEX}"'
    function lookup_inline_map(s, target_key,    segs, n, i, cp, k, rv) {
      s = trim(s)
      if (length(s) < 2 || substr(s, 1, 1) != "{" || substr(s, length(s), 1) != "}") return 0
      n = split_flow_csv(substr(s, 2, length(s) - 2), segs)
      for (i = 1; i <= n; i++) {
        cp = find_colon(segs[i])
        if (cp > 0) {
          k = unquote_val(substr(segs[i], 1, cp - 1))
          if (k == target_key) {
            rv = trim(substr(segs[i], cp + 1))
            if (rv != "{" && rv != "[" && substr(rv, 1, 1) != "{") print unquote_val(rv)
            return 1
          }
        }
      }
      return 0
    }
    function lookup_inline_sec(s,    segs, n, i, cp, k, pv, sv) {
      s = trim(s)
      if (length(s) < 2 || substr(s, 1, 1) != "{" || substr(s, length(s), 1) != "}") return 0
      n = split_flow_csv(substr(s, 2, length(s) - 2), segs)
      for (i = 1; i <= n; i++) {
        cp = find_colon(segs[i])
        if (cp > 0 && unquote_val(substr(segs[i], 1, cp - 1)) == item) {
          pv = trim(substr(segs[i], cp + 1))
          if (substr(pv, 1, 1) == "{") {
            if (lookup_inline_map(pv, key)) return 1
          } else if (sec == "plugins" && key == "enabled") {
            sv = unquote_val(pv)
            if (is_bool_state(sv)) { print sv; return 1 }
          }
          return 1
        }
      }
      return 0
    }
    BEGIN {
      sec = ENVIRON["_YSG_SEC"]; item = ENVIRON["_YSG_ITEM"]; key = ENVIRON["_YSG_KEY"]
      in_sec = 0; in_target = 0; item_indent = -1; prop_indent = -1
    }
    {
      cl = strip_comment($0)
      if (cl == "") next
      match(cl, /^[ \t]*/); indent = RLENGTH; trimmed = substr(cl, indent + 1)
      if (trimmed == "") next
    }
    indent == 0 && !is_seq_line(trimmed) {
      cp = find_colon(trimmed)
      if (cp > 0 && unquote_val(substr(trimmed, 1, cp - 1)) == sec) {
        pv0 = trim(substr(trimmed, cp + 1))
        if (pv0 == "") { in_sec = 1; in_target = 0; item_indent = -1; prop_indent = -1 }
        else if (substr(pv0, 1, 1) == "{") { if (lookup_inline_sec(pv0)) exit; in_sec = 0 }
        else in_sec = 0
        next
      }
      in_sec = 0; in_target = 0; next
    }
    !in_sec { next }
    in_target && indent <= item_indent { in_target = 0; prop_indent = -1 }
    !in_target && !is_seq_line(trimmed) {
      cp = find_colon(trimmed)
      if (cp > 0 && unquote_val(substr(trimmed, 1, cp - 1)) == item) {
        pv = trim(substr(trimmed, cp + 1))
        if (pv == "") { in_target = 1; item_indent = indent; prop_indent = -1; next }
        if (substr(pv, 1, 1) == "{") { lookup_inline_map(pv, key); exit }
        if (sec == "plugins" && key == "enabled") {
          sv = unquote_val(pv)
          if (is_bool_state(sv)) { print sv; exit }
        }
      }
    }
    in_target && indent > item_indent && !is_seq_line(trimmed) {
      if (prop_indent == -1 || indent < prop_indent) prop_indent = indent
      if (indent == prop_indent) {
        cp = find_colon(trimmed)
        if (cp > 0 && unquote_val(substr(trimmed, 1, cp - 1)) == key) {
          print unquote_val(trim(substr(trimmed, cp + 1)))
          exit
        }
      }
    }
  ' "$_ysg_f"
}

# Multi-level YAML path query engine ("has"|"extract"|"is_map"|"is_seq"|"keys").
_rnex_yaml_path_query() {
  [ $# -ge 3 ] && [ -f "$2" ] || return 1
  _ryp_mode="$1"
  _ryp_file="$2"
  shift 2

  _ryp_sep="$(printf '\034')"
  _ryp_joined=""
  _ryp_cnt=0
  for _ryp_seg in "$@"; do
    [ -n "$_ryp_seg" ] || return 1
    _ryp_cnt=$((_ryp_cnt + 1))
    _ryp_joined="${_ryp_joined:+${_ryp_joined}${_ryp_sep}}$_ryp_seg"
  done

  # shellcheck disable=SC2016
  LC_ALL=C _RYP_MODE="$_ryp_mode" _RYP_PATH="$_ryp_joined" \
    awk "${_RNEX_YAML_AWK_LEX}"'
    function emit_keys_flow(s,    segs, n, i, cp, k) {
      s = trim(s)
      if (length(s) < 2 || substr(s, 1, 1) != "{" || substr(s, length(s), 1) != "}") return
      n = split_flow_csv(substr(s, 2, length(s) - 2), segs)
      for (i = 1; i <= n; i++) {
        cp = find_colon(segs[i])
        if (cp > 0) {
          k = unquote_val(substr(segs[i], 1, cp - 1))
          if (length(k) > 0 && !seen_k[k]++) print k
        }
      }
    }
    function scan_inline_path(s, idx,    segs, n, i, cp, rv) {
      s = trim(s)
      if (length(s) < 2 || substr(s, 1, 1) != "{" || substr(s, length(s), 1) != "}") return 0
      n = split_flow_csv(substr(s, 2, length(s) - 2), segs)
      for (i = 1; i <= n; i++) {
        cp = find_colon(segs[i])
        if (cp > 0 && unquote_val(substr(segs[i], 1, cp - 1)) == P[idx]) {
          rv = trim(substr(segs[i], cp + 1))
          if (idx == DEPTH) {
            found = 1
            if (MODE == "has") exit 0
            if (MODE == "keys") { if (substr(rv, 1, 1) == "{") emit_keys_flow(rv); exit 0 }
            if (MODE == "is_map") {
              if (rv == "" || (substr(rv, 1, 1) == "{" && substr(rv, length(rv), 1) == "}")) exit 0
              bad_type = 1; exit 2
            }
            if (MODE == "is_seq") {
              if (rv == "" || (substr(rv, 1, 1) == "[" && substr(rv, length(rv), 1) == "]")) exit 0
              bad_type = 1; exit 2
            }
            if (MODE == "extract" && rv != "") print rv
            exit 0
          }
          if (substr(rv, 1, 1) == "{") {
            if (scan_inline_path(rv, idx + 1)) return 1
          }
          return 0
        }
      }
      return 0
    }

    BEGIN {
      MODE = ENVIRON["_RYP_MODE"]
      DEPTH = split(ENVIRON["_RYP_PATH"], P, "\034")
      found = 0; bad_type = 0; cur_d = 0; in_ext = 0; ext_ind = -1; keys_col = -1
    }
    {
      cl = strip_comment($0)
      if (cl == "") next
      match(cl, /^[ \t]*/); ind = RLENGTH; ws = substr(cl, 1, ind); tr = substr(cl, ind + 1)
      if (tr == "") next

      if (in_ext) {
        if (ind == 0 && (tr == "---" || tr == "...")) exit 0
        if (MODE == "keys") {
          if (ind <= ext_ind) exit 0
          if (!is_seq_line(tr)) {
            if (keys_col == -1) keys_col = ind
            if (ind == keys_col) {
              cp = find_colon(tr)
              if (cp > 0) {
                k = unquote_val(substr(tr, 1, cp - 1))
                if (length(k) > 0 && !seen_k[k]++) print k
              }
            }
          }
          next
        }
        if (MODE == "is_map") {
          if (ws ~ /\t/) { bad_type = 1; exit 2 }
          if (ind > ext_ind) {
            if (is_seq_line(tr)) { bad_type = 1; exit 2 }
            if (find_colon(tr) > 0) exit 0
            bad_type = 1; exit 2
          }
          if (ind == ext_ind && is_seq_line(tr)) { bad_type = 1; exit 2 }
          exit 0
        }
        if (MODE == "is_seq") {
          if (ws ~ /\t/) { bad_type = 1; exit 2 }
          if (ind > ext_ind) {
            if (is_seq_line(tr)) exit 0
            bad_type = 1; exit 2
          }
          if (ind == ext_ind && is_seq_line(tr)) exit 0
          exit 0
        }
        if (ws ~ /\t/ || ind > ext_ind || (ind == ext_ind && is_seq_line(tr))) {
          print cl; next
        }
        exit 0
      }

      if (ind == 0 && (tr == "---" || tr == "...")) { cur_d = 0; next }
      while (cur_d >= 1 && ind <= match_ind[cur_d]) cur_d--
      if (cur_d == 0) {
        if (ind != 0) next
      } else {
        if (child_col[cur_d] == -1) {
          if (is_seq_line(tr)) next
          child_col[cur_d] = ind
        }
        if (ind != child_col[cur_d]) next
      }

      if (is_seq_line(tr)) next
      cp = find_colon(tr)
      if (cp <= 0) next
      if (unquote_val(substr(tr, 1, cp - 1)) != P[cur_d + 1]) next

      val = trim(substr(tr, cp + 1))
      if (cur_d + 1 == DEPTH) {
        found = 1
        if (MODE == "has") exit 0
        if (MODE == "keys") {
          if (val == "") { in_ext = 1; ext_ind = ind; keys_col = -1; next }
          if (substr(val, 1, 1) == "{") emit_keys_flow(val)
          exit 0
        }
        if (MODE == "is_map") {
          if (val == "") { in_ext = 1; ext_ind = ind; next }
          if (substr(val, 1, 1) == "{" && substr(val, length(val), 1) == "}") exit 0
          bad_type = 1; exit 2
        }
        if (MODE == "is_seq") {
          if (val == "") { in_ext = 1; ext_ind = ind; next }
          if (substr(val, 1, 1) == "[" && substr(val, length(val), 1) == "]") exit 0
          bad_type = 1; exit 2
        }
        if (val != "") { print val; exit 0 }
        in_ext = 1; ext_ind = ind; next
      }

      if (val == "") {
        cur_d++
        match_ind[cur_d] = ind
        child_col[cur_d] = -1
        next
      }
      if (substr(val, 1, 1) == "{") scan_inline_path(val, cur_d + 2)
    }
    END {
      if (bad_type) exit 2
      exit (found ? 0 : 1)
    }
  ' "$_ryp_file"
}

rnex_yaml_has_path()           { _rnex_yaml_path_query "has" "$@"; }
rnex_yaml_extract_path_block() { _rnex_yaml_path_query "extract" "$@"; }
rnex_yaml_is_path_mapping()    { _rnex_yaml_path_query "is_map" "$@"; }
rnex_yaml_is_path_sequence()   { _rnex_yaml_path_query "is_seq" "$@"; }

rnex_yaml_get_path_scalar() {
  rnex_yaml_has_path "$@" || return 1
  _rygps_raw="$(rnex_yaml_extract_path_block "$@")" || return 2
  # shellcheck disable=SC2016
  printf '%s\n' "$_rygps_raw" | LC_ALL=C awk "${_RNEX_YAML_AWK_LEX}"'
    BEGIN { n = 0; v = "" }
    { s = trim($0); if (s == "") next; n++; if (n > 1) exit 2; v = s }
    END {
      if (n == 0) exit 0
      if (is_seq_line(v)) exit 2
      fc = substr(v, 1, 1); len = length(v)
      if (fc == "{" || fc == "[" || fc == "&" || fc == "*" || fc == "!") exit 2
      if (fc == "\"" && (len < 2 || substr(v, len, 1) != "\"")) exit 2
      if (fc == "\047" && (len < 2 || substr(v, len, 1) != "\047")) exit 2
      if (fc != "\"" && fc != "\047" && find_colon(v) != 0) exit 2
      printf "%s", unquote_val(v)
    }
  '
}

# Shared parser for an extracted list or command YAML block on stdin.
# mode="list": path/item mode (unquotes with unquote_val, strips leading ./).
# mode="cmd":  command mode (unquotes with unquote_cmd, honors enabled: false / false / true / {}).
_yaml_parse_list_block() {
  _yplb_mode="${1:-list}"
  # shellcheck disable=SC2016
  LC_ALL=C _YPLB_MODE="$_yplb_mode" awk "${_RNEX_YAML_AWK_LEX}"'
    BEGIN { mode = ENVIRON["_YPLB_MODE"]; first = 0 }
    {
      tr = trim(strip_comment($0))
      if (tr == "") next
      if (mode == "cmd" && tr ~ /^enabled:[ \t]*false([ \t]|$|#)/) exit
      if (!first) {
        first = 1
        fc = substr(tr, 1, 1)
        if (fc == "[") {
          parse_inline_array_mode(extract_inline_bracket(tr), mode == "list" ? 1 : 0)
          exit
        }
        if (!is_seq_line(tr)) {
          if (tr == "null" || tr == "~" || fc == "{") exit
          if (mode == "list" && find_colon(tr) > 0) exit
          if (mode == "cmd") {
            item = trim(unquote_cmd(tr))
            if (item == "false" || item == "true" || item == "none" || item == "off" || item == "0") exit
          } else {
            item = trim(unquote_val(tr))
            sub(/^\.\//, "", item)
          }
          if (length(item) > 0) print item
          exit
        }
      }
      if (is_seq_line(tr)) {
        rest = trim(substr(tr, 2))
        if (rest == "") next
        if (mode == "cmd") {
          item = trim(unquote_cmd(rest))
        } else {
          item = trim(unquote_val(rest))
          sub(/^\.\//, "", item)
        }
        if (length(item) > 0) print item
      }
    }
  '
}

# Extract a list/command setting at an arbitrary path via rnex_yaml_extract_path_block.
_yaml_extract_list_at_path() {
  _yelap_mode="$1"
  shift
  _yelap_blk="$(rnex_yaml_extract_path_block "$@" 2>/dev/null || true)"
  [ -n "$_yelap_blk" ] || return 0
  printf '%s\n' "$_yelap_blk" | _yaml_parse_list_block "$_yelap_mode"
}
