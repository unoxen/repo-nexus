#!/bin/sh
# shellcheck shell=sh
# ============================================================================
# lib/yaml/lex.sh — YAML file resolution, locking, scalar formatting, and AWK lexer
# ============================================================================

# Resolve default paths for team workspace configuration (rnex.yaml) and
# local overrides (.local.rnex.yaml) if not already set in the environment.
_yaml_resolve_files() {
  _wy="${WORKSPACE_YAML:-}"
  [ -n "$_wy" ] || _wy="${NEXUS_DIR:-${RNEX_ROOT:-.}}/${RNEX_CONFIG_FILE:-rnex.yaml}"
  _wly="${WORKSPACE_LOCAL_YAML:-}"
  [ -n "$_wly" ] || _wly="${NEXUS_DIR:-${RNEX_ROOT:-.}}/${RNEX_LOCAL_CONFIG_FILE:-.local.rnex.yaml}"
}

_yaml_run_under_lock() {
  _RNEX_MANIFEST_LOCK_HELD=1
  export _RNEX_MANIFEST_LOCK_HELD
  "$@"
}

# Serialize manifest YAML writes with rnex_with_lock (nested writes pass straight through).
_yaml_with_lock() {
  _ywl_target="$1"
  shift
  if [ "${_RNEX_MANIFEST_LOCK_HELD:-0}" = "1" ]; then
    "$@"
    return $?
  fi
  _ywl_root="${NEXUS_DIR:-${RNEX_ROOT:-}}"
  if [ -z "$_ywl_root" ]; then
    _ywl_root="${_ywl_target%/*}"
    [ -n "$_ywl_root" ] || _ywl_root="/"
  fi
  if command -v rnex_with_lock >/dev/null 2>&1; then
    rnex_with_lock "$_ywl_root/.rnex/locks/manifest.lock" 30 -- _yaml_run_under_lock "$@"
  else
    _yaml_run_under_lock "$@"
  fi
}

# Validate that a YAML scalar contains no embedded newlines or CR characters.
_yaml_validate_scalar() {
  case "${1:-}" in
    *"${_RNEX_NL:-
}"*|*"${_RNEX_CR:-$(printf '\r')}"*) return 1 ;;
  esac
  return 0
}

# Format a scalar value safely for single-line YAML emission.
_yaml_format_scalar() {
  _yfs_v="${1:-}"
  case "$_yfs_v" in
    true|false|yes|no|null|'{}'|'[]')
      printf '%s' "$_yfs_v"
      return 0
      ;;
  esac
  case "$_yfs_v" in
    ''|*'#'*|*': '*|*':'|*' '*|*'	'*|*'"'*|*"'"*|*'['*|*']'*|*'{'*|*'}'*|*'&'*|*'*'*|*'!'*|*'|'*|*'>'*|*'%'*|*'@'*|*'`'*)
      LC_ALL=C _YFS_IN="$_yfs_v" awk 'BEGIN { s = ENVIRON["_YFS_IN"]; n = length(s); o = "\""; for (i = 1; i <= n; i++) { c = substr(s, i, 1); if (c == "\\") o = o "\\\\"; else if (c == "\"") o = o "\\\""; else o = o c } printf "%s\"", o }'
      ;;
    *)
      printf '%s' "$_yfs_v"
      ;;
  esac
}

# Convert a snake_case or kebab-case identifier to camelCase.
_yaml_to_camel() {
  _ytc_raw="${1:-}"
  [ -n "$_ytc_raw" ] || return 0
  case "$_ytc_raw" in
    *[_-]*)
      printf '%s' "$_ytc_raw" | awk -F'[_-]+' '
        {
          out = $1
          for (i = 2; i <= NF; i++) {
            if ($i != "") out = out toupper(substr($i, 1, 1)) substr($i, 2)
          }
          print out
        }
      '
      ;;
    *)
      printf '%s' "$_ytc_raw"
      ;;
  esac
}

# Shared POSIX AWK lexical primitives (quote-aware comment stripping, mapping
# colon lookup, scalar unquoting, quote/brace-aware flow splitting, sequence detection).
# shellcheck disable=SC2016
_RNEX_YAML_AWK_LEX='
function trim(s) {
  sub(/^[ \t]+/, "", s)
  sub(/[ \t]+$/, "", s)
  return s
}

function is_bool_state(v,    lc) {
  lc = tolower(trim(v))
  return (lc == "true" || lc == "false" || lc == "yes" || lc == "no" || lc == "1" || lc == "0" || lc == "on" || lc == "off" || lc == "enabled" || lc == "disabled" || lc == "none")
}

function strip_comment(line,    len, i, c, prev, sq, dq) {
  sub(/\r$/, "", line)
  len = length(line); sq = 0; dq = 0; prev = ""
  for (i = 1; i <= len; i++) {
    c = substr(line, i, 1)
    if (sq) {
      if (c == "\047") {
        if (substr(line, i + 1, 1) == "\047") { i++; prev = c; continue }
        sq = 0
      }
    } else if (dq) {
      if (c == "\\") { i++; prev = ""; continue }
      if (c == "\"") dq = 0
    } else {
      if (c == "\047") sq = 1
      else if (c == "\"") dq = 1
      else if (c == "#" && (i == 1 || prev == " " || prev == "\t")) {
        line = substr(line, 1, i - 1)
        sub(/[ \t]+$/, "", line)
        return line
      }
    }
    prev = c
  }
  sub(/[ \t]+$/, "", line)
  return line
}

function find_colon(s,    len, i, c, nxt, sq, dq, bd, kd, cq) {
  len = length(s); sq = 0; dq = 0; bd = 0; kd = 0; cq = 0
  for (i = 1; i <= len; i++) {
    c = substr(s, i, 1)
    if (sq) {
      if (c == "\047") {
        if (substr(s, i + 1, 1) == "\047") { i++; continue }
        sq = 0; if (bd == 0 && kd == 0) cq = 1
      }
    } else if (dq) {
      if (c == "\\") { i++; continue }
      if (c == "\"") { dq = 0; if (bd == 0 && kd == 0) cq = 1 }
    } else {
      if (c == "\047") { sq = 1; cq = 0 }
      else if (c == "\"") { dq = 1; cq = 0 }
      else if (c == "{") { bd++; cq = 0 }
      else if (c == "}") { bd--; cq = 0 }
      else if (c == "[") { kd++; cq = 0 }
      else if (c == "]") { kd--; cq = 0 }
      else if (c == ":" && bd == 0 && kd == 0) {
        nxt = substr(s, i + 1, 1)
        if (nxt == "" || nxt == " " || nxt == "\t" || cq) return i
        cq = 0
      } else if (c != " " && c != "\t") { cq = 0 }
    }
  }
  return (sq || dq) ? -1 : 0
}

function unquote_scalar(raw, cmd_mode,    s, len, i, c, esc, out) {
  s = trim(raw); len = length(s)
  if (len >= 2 && substr(s, 1, 1) == "\"" && substr(s, len, 1) == "\"") {
    out = ""
    for (i = 2; i < len; i++) {
      c = substr(s, i, 1)
      if (c == "\\" && i < len - 1) {
        i++; esc = substr(s, i, 1)
        if (cmd_mode) {
          out = (esc == "\"" || esc == "\\") ? (out esc) : (out "\\" esc)
        } else {
          if (esc == "n") out = out "\n"
          else if (esc == "t") out = out "\t"
          else if (esc == "r") out = out "\r"
          else out = out esc
        }
      } else out = out c
    }
    return out
  }
  if (len >= 2 && substr(s, 1, 1) == "\047" && substr(s, len, 1) == "\047") {
    out = ""
    for (i = 2; i < len; i++) {
      c = substr(s, i, 1)
      if (c == "\047" && substr(s, i + 1, 1) == "\047" && i < len - 1) { i++; out = out "\047" }
      else out = out c
    }
    return out
  }
  return s
}

function unquote_val(raw) { return unquote_scalar(raw, 0) }
function unquote_cmd(raw) { return unquote_scalar(raw, 1) }

function is_seq_line(t,    c2) {
  if (t == "-") return 1
  if (substr(t, 1, 1) != "-") return 0
  c2 = substr(t, 2, 1)
  return (c2 == " " || c2 == "\t") ? 1 : 0
}

function extract_inline_bracket(s,    len, i, c, sq, dq, kd) {
  s = trim(strip_comment(s)); len = length(s)
  if (len < 2 || substr(s, 1, 1) != "[") return ""
  sq = 0; dq = 0; kd = 0
  for (i = 1; i <= len; i++) {
    c = substr(s, i, 1)
    if (sq) {
      if (c == "\047") { if (substr(s, i + 1, 1) == "\047") i++; else sq = 0 }
    } else if (dq) {
      if (c == "\\") i++; else if (c == "\"") dq = 0
    } else {
      if (c == "\047") sq = 1
      else if (c == "\"") dq = 1
      else if (c == "[") kd++
      else if (c == "]") { kd--; if (kd == 0) return substr(s, 2, i - 2) }
    }
  }
  return ""
}

# Split an inline flow CSV body into trimmed raw segments in out_arr[1..cnt].
function split_flow_csv(str, out_arr,    len, sq, dq, d, st, i, c, seg, cnt) {
  len = length(str); sq = 0; dq = 0; d = 0; st = 1; cnt = 0
  for (i = 1; i <= len + 1; i++) {
    c = (i <= len) ? substr(str, i, 1) : ","
    if (i <= len) {
      if (sq) {
        if (c == "\047") { if (substr(str, i + 1, 1) == "\047") i++; else sq = 0 }
        continue
      }
      if (dq) { if (c == "\\") i++; else if (c == "\"") dq = 0; continue }
      if (c == "\047") { sq = 1; continue }
      if (c == "\"") { dq = 1; continue }
      if (c == "[" || c == "{") { d++; continue }
      if ((c == "]" || c == "}") && d > 0) { d--; continue }
    }
    if (c == "," && d == 0) {
      seg = trim(substr(str, st, i - st)); st = i + 1
      if (seg != "") out_arr[++cnt] = seg
    }
  }
  return cnt
}

function split_inline_array(str, out_arr, strip_dotslash,    segs, n, i, item, cnt) {
  n = split_flow_csv(str, segs); cnt = 0
  for (i = 1; i <= n; i++) {
    item = trim(unquote_val(segs[i]))
    if (strip_dotslash) sub(/^\.\//, "", item)
    if (length(item) > 0) out_arr[++cnt] = item
  }
  return cnt
}

function parse_inline_array_mode(str, strip_dotslash,    segs, n, i, item) {
  n = split_flow_csv(str, segs)
  for (i = 1; i <= n; i++) {
    item = trim(strip_dotslash ? unquote_val(segs[i]) : unquote_cmd(segs[i]))
    if (strip_dotslash) sub(/^\.\//, "", item)
    if (length(item) > 0) print item
  }
}

function parse_inline_array(str) { parse_inline_array_mode(str, 1) }
function parse_inline_array_raw(str) { parse_inline_array_mode(str, 0) }
'

# Backward-compatible POSIX AWK snippets for external/test consumers
# shellcheck disable=SC2016
_YAML_AWK_UNQUOTE="$_RNEX_YAML_AWK_LEX"'
function unquote(v) { return trim(unquote_cmd(trim(strip_comment(v)))) }
'

# shellcheck disable=SC2016
_YAML_AWK_LIST_LIB="$_RNEX_YAML_AWK_LEX"'
function clean_item(v) {
  v = trim(unquote_val(trim(strip_comment(v))))
  sub(/^\.\//, "", v)
  return v
}
'
