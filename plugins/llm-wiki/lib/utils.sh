#!/bin/sh
# shellcheck shell=sh
# shellcheck disable=SC2016
# =============================================================================
# plugins/llm-wiki/lib/utils.sh — Pure POSIX string/path/AWK utilities
# =============================================================================

if [ "${RNEX_LLM_WIKI_UTILS_SH_SOURCED:-0}" = "1" ]; then
  # shellcheck disable=SC2317
  return 0 2>/dev/null || exit 0
fi
RNEX_LLM_WIKI_UTILS_SH_SOURCED=1

if ! command -v rnex_sdk_mktemp_in >/dev/null 2>&1; then
  for _wl_sdk_cand in \
    "${RNEX_LIB_DIR:+$RNEX_LIB_DIR/sdk.sh}" \
    "${RNEX_WORKSPACE_ROOT:+$RNEX_WORKSPACE_ROOT/lib/sdk.sh}" \
    "${RNEX_ROOT:+$RNEX_ROOT/lib/sdk.sh}"; do
    if [ -n "$_wl_sdk_cand" ] && [ -f "$_wl_sdk_cand" ]; then
      # shellcheck source=/dev/null
      . "$_wl_sdk_cand" 2>/dev/null || true
      break
    fi
  done
fi

# Shared AWK Library Contract reused across B-Tree routing, shard splitting, and linting.
# shellcheck disable=SC2089
RNEX_WIKI_AWK_LIB='
function clean_alpha_key(str,   res, i, c, d) {
  res = ""
  for (i = 1; i <= length(str); i++) {
    c = substr(str, i, 1)
    if (c >= "a" && c <= "z") res = res c
    else if (c >= "A" && c <= "Z") res = res tolower(c)
    else if (c >= "0" && c <= "9") {
      d = c + 0
      if (d == 0) res = res "zero"; else if (d == 1) res = res "one"
      else if (d == 2) res = res "two"; else if (d == 3) res = res "three"
      else if (d == 4) res = res "four"; else if (d == 5) res = res "five"
      else if (d == 6) res = res "six"; else if (d == 7) res = res "seven"
      else if (d == 8) res = res "eight"; else if (d == 9) res = res "nine"
    }
  }
  return res
}
function btree_hash_suffix(raw,   i, n, h, k, out, alpha, ch) {
  alpha = "abcdefghijklmnopqrstuvwxyz"
  if (!_ord_init) { for (k = 1; k < 256; k++) _ORD[sprintf("%c", k)] = k; _ord_init = 1 }
  h = 5381; n = length(raw)
  for (i = 1; i <= n; i++) { ch = substr(raw, i, 1); h = (h * 33 + _ORD[ch] + 1) % 308915776 }
  out = ""
  for (i = 0; i < 6; i++) { out = substr(alpha, (h % 26) + 1, 1) out; h = int(h / 26) }
  return out
}
function btree_sort_key(title, path,   kt, kp, base) {
  kt = clean_alpha_key(tolower(title)); kp = clean_alpha_key(tolower(path))
  if (kt != "") base = kt kp; else if (kp != "") base = kp; else base = "untitled"
  return base btree_hash_suffix(title "\037" path)
}
function get_title(line,   m) {
  if (match(line, /^- \*\*\[[^]]+\]/)) { m = substr(line, 6); sub(/\].*$/, "", m); return m }
  if (match(line, /^- \*\*[^*]+\*\*/)) { m = substr(line, 5); sub(/\*\*.*$/, "", m); return m }
  return ""
}
function get_rel_path(line,   m) {
  if (match(line, /\*\* \(`[^`]+`\)/)) { return substr(line, RSTART + 5, RLENGTH - 7) }
  if (match(line, /\(`[^`]+`\)/))     { return substr(line, RSTART + 2, RLENGTH - 4) }
  return ""
}
function get_path(line,   m) {
  m = get_rel_path(line); if (m != "") return m
  if (match(line, /\]\([^)]+\)/)) return substr(line, RSTART + 2, RLENGTH - 3)
  return ""
}
function normalize_slug(s,   r) {
  r = tolower(s); gsub(/[^a-z0-9._-]+/, "-", r); gsub(/--+/, "-", r); gsub(/^-+|-+$/, "", r)
  return (r != "") ? r : "unknown"
}
function expected_base_shard(rel_path, rdir,   rest, n, parts) {
  if (rel_path == "") return ""
  sub(/\/$/, "", rdir)
  if (index(rel_path, rdir "/") == 1) {
    rest = substr(rel_path, length(rdir) + 2); n = split(rest, parts, "/")
    if (n >= 3) return "repos-" normalize_slug(parts[1]) "-" normalize_slug(parts[2])
    return "repos-" normalize_slug(parts[1])
  }
  if (index(rel_path, "/") > 0) { n = split(rel_path, parts, "/"); return "repo-nexus-" normalize_slug(parts[1]) }
  return "repo-nexus"
}
function is_utf8_cont(b) { return (b >= "\200" && b <= "\277") }
function sanitize_utf8(str,   out, i, n, b1, b2, b3, b4) {
  out = ""; n = length(str); i = 1
  while (i <= n) {
    b1 = substr(str, i, 1)
    if (b1 < "\200") { out = out b1; i++ }
    else if (b1 >= "\302" && b1 <= "\337" && (i + 1) <= n) {
      b2 = substr(str, i + 1, 1); if (is_utf8_cont(b2)) { out = out b1 b2; i += 2 } else i++
    } else if (b1 >= "\340" && b1 <= "\357" && (i + 2) <= n) {
      b2 = substr(str, i + 1, 1); b3 = substr(str, i + 2, 1)
      if (is_utf8_cont(b2) && is_utf8_cont(b3)) { out = out b1 b2 b3; i += 3 } else i++
    } else if (b1 >= "\360" && b1 <= "\364" && (i + 3) <= n) {
      b2 = substr(str, i + 1, 1); b3 = substr(str, i + 2, 1); b4 = substr(str, i + 3, 1)
      if (is_utf8_cont(b2) && is_utf8_cont(b3) && is_utf8_cont(b4)) { out = out b1 b2 b3 b4; i += 4 } else i++
    } else i++
  }
  return out
}
'
# shellcheck disable=SC2090
export RNEX_WIKI_AWK_LIB

get_iso_utc_date() { date -u +"%Y-%m-%d"; }

normalize_slug_id() {
  case "${1:-}" in
    ''|*[!a-z0-9._-]*|*--*|-*|*-) ;;
    *) printf '%s\n' "$1"; return 0 ;;
  esac
  _slug="$(printf '%s' "$1" | LC_ALL=C tr '[:upper:]' '[:lower:]' | LC_ALL=C sed 's/[^a-z0-9._-]/-/g; s/--*/-/g; s/^-//; s/-$//')"
  [ -n "$_slug" ] || return 1
  printf '%s\n' "$_slug"
}

normalize_workspace_rel_path() {
  _ws_root="${1%/}"
  _raw_path="$2"
  _cr="${_RNEX_CR:-$(printf '\r')}"
  case "$_raw_path" in
    *"$_cr"*) _raw_path="$(printf '%s' "$_raw_path" | LC_ALL=C tr -d '\r')" ;;
  esac
  case "$_raw_path" in
    "${_ws_root}/"*) _rel="${_raw_path#"${_ws_root}/"}" ;;
    /*) return 1 ;;
    *)  _rel="$_raw_path" ;;
  esac
  while [ "${_rel#./}" != "$_rel" ]; do _rel="${_rel#./}"; done
  case "$_rel" in
    *//*) _rel="$(printf '%s' "$_rel" | LC_ALL=C sed 's#///*#/#g')" ;;
  esac
  _rel="${_rel%/}"
  case "$_rel" in ''|*..*|/*) return 1 ;; esac
  printf '%s\n' "$_rel"
}

match_globstar_path() {
  _candidate_path="$1"; _target_pat="$2"; _ws_prefix="${3:-}"
  case "$_target_pat" in
    *[\"\'\	\ ]*)
      _target_pat="$(printf '%s' "$_target_pat" | LC_ALL=C awk '{
        sub(/^[ \t]+/, ""); sub(/[ \t]+$/, "")
        if (length($0) >= 2 && ((substr($0, 1, 1) == "\"" && substr($0, length($0), 1) == "\"") || (substr($0, 1, 1) == "\047" && substr($0, length($0), 1) == "\047"))) $0 = substr($0, 2, length($0) - 2)
        print
      }')"
      ;;
  esac
  while [ "${_candidate_path#./}" != "$_candidate_path" ]; do _candidate_path="${_candidate_path#./}"; done
  while [ "${_target_pat#./}" != "$_target_pat" ]; do _target_pat="${_target_pat#./}"; done
  _target_pat="${_target_pat%/}"
  [ -n "$_ws_prefix" ] && _candidate_path="${_candidate_path#"${_ws_prefix%/}/"}"
  if [ "$_candidate_path" = "$_target_pat" ] || [ "$_target_pat" = "**" ]; then return 0; fi

  LC_ALL=C _MGP_CAND="$_candidate_path" _MGP_PAT="$_target_pat" awk '
    BEGIN {
      cand = ENVIRON["_MGP_CAND"]; pat = ENVIRON["_MGP_PAT"]; n = length(pat); re = "^"; i = 1
      while (i <= n) {
        c = substr(pat, i, 1)
        if (c == "*" && substr(pat, i + 1, 1) == "*") {
          if (substr(pat, i + 2, 1) == "/") { re = re "(.*/)?"; i += 3 } else { re = re ".*"; i += 2 }
        } else if (c == "*") { re = re "[^/]*"; i++ }
        else if (c == "?") { re = re "[^/]"; i++ }
        else if (c == "[") {
          j = i + 1; cls_neg = ""
          if (j <= n && (substr(pat, j, 1) == "!" || substr(pat, j, 1) == "^")) { cls_neg = "^"; j++ }
          cls_start = j; if (j <= n && substr(pat, j, 1) == "]") j++
          while (j <= n && substr(pat, j, 1) != "]") j++
          if (j <= n) { re = re "[" cls_neg substr(pat, cls_start, j - cls_start) "]"; i = j + 1 }
          else { re = re "\\["; i++ }
        } else if (index(".+^$(){}|\\", c) > 0) { re = re "\\" c; i++ }
        else { re = re c; i++ }
      }
      exit (cand ~ (re "$")) ? 0 : 1
    }
  '
}

compute_upward_rel_prefix() {
  _cd="${1#./}"; _cd="${_cd%/}"
  [ -n "$_cd" ] && [ "$_cd" != "." ] || return 0
  _pfx=""
  while [ -n "$_cd" ]; do
    case "$_cd" in
      */*) _seg="${_cd%%/*}"; _cd="${_cd#*/}" ;;
      *)   _seg="$_cd"; _cd="" ;;
    esac
    [ -n "$_seg" ] && [ "$_seg" != "." ] && _pfx="${_pfx}../"
  done
  [ -n "$_pfx" ] && printf '%s\n' "$_pfx"
}

extract_entry_rel_path() {
  case "$1" in
    *'`'*'`)'*)
      _eerp="${1#*\*\* (\`}"
      if [ "$_eerp" != "$1" ]; then
        _eerp_tail="${_eerp#*\`\)}"
        if [ "$_eerp_tail" != "$_eerp" ]; then
          _eerp_val="${_eerp%"\`)$_eerp_tail"}"
          case "$_eerp_val" in
            ''|*\`*) ;;
            *) printf '%s\n' "$_eerp_val"; return 0 ;;
          esac
        fi
      fi
      ;;
  esac
  printf '%s\n' "$1" | LC_ALL=C awk 'match($0, /\*\* \(`[^`]+`\)/) { print substr($0, RSTART + 5, RLENGTH - 7) }'
}

extract_entry_title() {
  case "$1" in
    '- **['*']'*)
      _eet="${1#'- **['}"
      _eet_tail="${_eet#*]*}"
      if [ "$_eet_tail" != "$_eet" ]; then
        _eet_t="${_eet%"]$_eet_tail"}"
        [ -n "$_eet_t" ] && { printf '%s\n' "$_eet_t"; return 0; }
      fi
      ;;
    '- **'*'**'*)
      _eet="${1#'- **'}"
      _eet_tail="${_eet#*\*\*}"
      if [ "$_eet_tail" != "$_eet" ]; then
        _eet_t="${_eet%"**$_eet_tail"}"
        [ -n "$_eet_t" ] && { printf '%s\n' "$_eet_t"; return 0; }
      fi
      ;;
  esac
  printf 'untitled\n'
}

normalize_relative_path() {
  _base_dir="$1"; _target_path="$2"
  _res="$(LC_ALL=C _NRP_BASE="$_base_dir" _NRP_TARGET="$_target_path" awk '
    BEGIN {
      base_dir = ENVIRON["_NRP_BASE"]; target = ENVIRON["_NRP_TARGET"]
      if (substr(target, 1, 1) == "/") combined = substr(target, 2)
      else if (base_dir != "" && base_dir != ".") combined = base_dir "/" target
      else combined = target
      gsub(/\/+/, "/", combined); sub(/^\//, "", combined); sub(/\/$/, "", combined)
      n = split(combined, parts, "/"); top = 0
      for (i = 1; i <= n; i++) {
        seg = parts[i]
        if (seg == "" || seg == ".") continue
        if (seg == "..") { if (top > 0) top--; else exit 1 }
        else stack[++top] = seg
      }
      res = ""
      for (i = 1; i <= top; i++) res = (i == 1) ? stack[i] : res "/" stack[i]
      print res
    }
  ' 2>/dev/null)" || return 1
  [ -n "$_res" ] || return 1
  printf '%s\n' "$_res"
}

sanitize_markdown_summary() {
  [ -n "$1" ] || return 0
  _sms_max="${2:-100}"
  case "$_sms_max" in ''|*[!0-9]*|0) _sms_max=100 ;; esac
  printf '%s\n' "$1" \
    | LC_ALL=C tr '\t\r\n|' '    ' \
    | LC_ALL=C sed 's/  */ /g; s/^ //; s/ $//' \
    | LC_ALL=C awk -v max_len="$_sms_max" "
      ${RNEX_WIKI_AWK_LIB}
      function safe_truncate(s, m_len,   sub_s, i, ch, p, p_bra, p_open, anchor, pfx_end) {
        s = sanitize_utf8(s)
        if (length(s) <= m_len) return s
        sub_s = sanitize_utf8(substr(s, 1, m_len))
        p = 0
        for (i = length(sub_s); i >= 1; i--) {
          ch = substr(sub_s, i, 1); if (ch == \"]\") break; if (ch == \"[\") { p = i; break }
        }
        if (p > 0) {
          if (p > 1 && substr(sub_s, p - 1, 1) == \"[\") p--
          if (p > 1 && substr(sub_s, p - 1, 1) == \"!\") p--
          if (p > 1) sub_s = substr(sub_s, 1, p - 1); else sub(/^!?\[\[?/, \"\", sub_s)
        } else {
          p_bra = 0
          for (i = length(sub_s); i >= 1; i--) {
            if (substr(sub_s, i, 1) == \")\") break
            if (substr(sub_s, i, 2) == \"](\") { p_bra = i; break }
          }
          if (p_bra > 0) {
            p_open = 0
            for (i = p_bra; i >= 1; i--) { if (substr(sub_s, i, 1) == \"[\") { p_open = i; break } }
            if (p_open > 0) {
              anchor = substr(sub_s, p_open + 1, p_bra - p_open - 1); pfx_end = p_open - 1
              if (pfx_end >= 1 && substr(sub_s, pfx_end, 1) == \"!\") pfx_end--
              if (pfx_end >= 1) sub_s = substr(sub_s, 1, pfx_end); else sub_s = anchor
            }
          }
        }
        sub(/[[:space:]]+\$/, \"\", sub_s)
        return sub_s
      }
      { print safe_truncate(\$0, max_len + 0) }
    "
}

sanitize_single_line_text() {
  printf '%s' "$1" | LC_ALL=C tr '\t\r\n' '   ' | LC_ALL=C sed 's/  */ /g; s/^ //; s/ $//'
}

_wiki_mktemp_in() {
  mkdir -p "$1" || return 1
  if command -v rnex_sdk_mktemp_in >/dev/null 2>&1; then
    rnex_sdk_mktemp_in "$1" "${2:-.tmp}"
    return $?
  fi
  mktemp "${1%/}/${2:-.tmp}.XXXXXX"
}

_wiki_atomic_write() {
  if command -v rnex_sdk_atomic_write >/dev/null 2>&1; then
    rnex_sdk_atomic_write "$1" "$2" "${3:-0644}"
    return $?
  fi
  chmod "${3:-0644}" "$2" 2>/dev/null || true
  mv "$2" "$1"
}

atomic_sort_unique_file() {
  _target="$1"
  [ -f "$_target" ] || return 1
  _tmp="$(_wiki_mktemp_in "${_target%/*}" ".sort")" || return 1
  if LC_ALL=C sort -u "$_target" > "$_tmp"; then
    _wiki_atomic_write "$_target" "$_tmp" 0644 || { rm -f "$_tmp"; return 1; }
    rm -f "$_tmp" 2>/dev/null || true
    return 0
  fi
  rm -f "$_tmp"
  return 1
}

_wiki_assert_contained_file() {
  if command -v rnex_sdk_assert_contained_file >/dev/null 2>&1; then
    rnex_sdk_assert_contained_file "$1" "$2"
    return $?
  fi
  [ -n "$1" ] && [ -n "$2" ] || return 1
  case "/$2/" in */../*) return 1 ;; esac
  [ -f "$2" ] && [ ! -L "$2" ] || return 1
  _wac_ws_canon="$(cd -P -- "$1" 2>/dev/null && pwd -P)" || return 1
  _wac_p_canon="$(cd -P -- "${2%/*}" 2>/dev/null && pwd -P)" || return 1
  case "${_wac_p_canon}/${2##*/}" in "${_wac_ws_canon}"/?*) return 0 ;; *) return 1 ;; esac
}

acquire_wiki_lock() {
  if command -v rnex_lock_acquire >/dev/null 2>&1; then rnex_lock_acquire "$1" 30; return $?; fi
  printf 'Error [lock]: rnex_lock_acquire unavailable (lib/core.sh not loaded).\n' >&2
  return 1
}

release_wiki_lock() {
  if command -v rnex_lock_release >/dev/null 2>&1; then rnex_lock_release "$1"; return $?; fi
  return 0
}
