#!/bin/sh
# shellcheck shell=sh
# ============================================================================
# lib/yaml.sh — YAML Parser / Manipulator (for rnex.yaml & .local.rnex.yaml)
# ============================================================================

# ---- Config Path & File Initialization Helpers -----------------------------

# Resolve default paths for team workspace configuration (rnex.yaml) and
# local overrides (.local.rnex.yaml) if not already set in the environment.
_yaml_resolve_files() {
  _wy="${WORKSPACE_YAML:-}"
  [ -n "$_wy" ] || _wy="${NEXUS_DIR:-${RNEX_ROOT:-.}}/${RNEX_CONFIG_FILE:-rnex.yaml}"
  _wly="${WORKSPACE_LOCAL_YAML:-}"
  [ -n "$_wly" ] || _wly="${NEXUS_DIR:-${RNEX_ROOT:-.}}/${RNEX_LOCAL_CONFIG_FILE:-.local.rnex.yaml}"
}

# Create a skeletal .local.rnex.yaml file with explanatory comments if it does not yet exist.
_ensure_local_yaml_file_unlocked() {
  _ely_sec="${1:-}"
  if [ ! -f "$WORKSPACE_LOCAL_YAML" ]; then
    _ely_tmp="$(rnex_mktemp_in "$(dirname -- "$WORKSPACE_LOCAL_YAML")" ".rnex_local_yaml")" || return 1
    cat <<EOF > "$_ely_tmp"
# ==============================================================================
# .local.rnex.yaml — Repo Nexus Local Configuration (Machine-Specific)
# ==============================================================================
# This file is gitignored. Use it to specify local repository paths, overrides,
# and enable/disable states for this workstation.
${_ely_sec:+
${_ely_sec}:}
EOF
    rnex_atomic_write_file "$WORKSPACE_LOCAL_YAML" "$_ely_tmp"
    return $?
  fi
  return 0
}

_ensure_local_yaml_file() {
  [ -f "$WORKSPACE_LOCAL_YAML" ] && return 0
  _yaml_with_lock "$WORKSPACE_LOCAL_YAML" _ensure_local_yaml_file_unlocked "${1:-}"
}

# Serialize manifest YAML writes with the canonical POSIX directory mutex (rnex_lock_acquire)
# isolated inside a subshell so outer EXIT/INT/TERM/HUP traps and _RNEX_LOCK_OWNER are preserved.
_yaml_with_lock() {
  _ywl_target="$1"
  shift
  if [ "${_RNEX_MANIFEST_LOCK_HELD:-0}" = "1" ]; then
    "$@"
    return $?
  fi
  _ywl_root="${NEXUS_DIR:-${RNEX_ROOT:-}}"
  if [ -z "$_ywl_root" ]; then
    _ywl_root="$(dirname -- "$_ywl_target")"
  fi
  _ywl_lock="$_ywl_root/.rnex/locks/manifest.lock"
  (
    _RNEX_LOCK_OWNER=""
    _ywl_locked=0
    _ywl_cleanup() {
      if [ "$_ywl_locked" -eq 1 ] && command -v rnex_lock_release >/dev/null 2>&1; then
        rnex_lock_release "$_ywl_lock"
      fi
    }
    trap '_ywl_cleanup' EXIT
    trap '_ywl_cleanup; exit 130' INT
    trap '_ywl_cleanup; exit 143' TERM
    trap '_ywl_cleanup; exit 129' HUP
    if command -v rnex_lock_acquire >/dev/null 2>&1; then
      rnex_lock_acquire "$_ywl_lock" 30 || exit 1
      _ywl_locked=1
    fi
    _RNEX_MANIFEST_LOCK_HELD=1
    export _RNEX_MANIFEST_LOCK_HELD
    "$@"
  )
}

# ---- Shared AWK Snippets (DRY Primitives) ----------------------------------

# Shared POSIX awk lexical helpers (quote-aware comment stripping, mapping
# colon lookup, scalar unquoting, inline array splitting, and sequence detection).
# shellcheck disable=SC2016
_RNEX_YAML_AWK_LEX='
function trim(s) {
  sub(/^[ \t]+/, "", s)
  sub(/[ \t]+$/, "", s)
  return s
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

# Locate top-level mapping colon outside quotes/brackets.
# Returns >0 (1-based index), 0 (none), or -1 (unterminated quote).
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

function unquote_val(raw,    s, len, i, c, esc, out) {
  s = trim(raw); len = length(s)
  if (len >= 2 && substr(s, 1, 1) == "\"" && substr(s, len, 1) == "\"") {
    out = ""
    for (i = 2; i < len; i++) {
      c = substr(s, i, 1)
      if (c == "\\" && i < len - 1) {
        i++; esc = substr(s, i, 1)
        if (esc == "n") out = out "\n"
        else if (esc == "t") out = out "\t"
        else if (esc == "r") out = out "\r"
        else out = out esc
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

function is_seq_line(t,    c2) {
  if (t == "-") return 1
  if (substr(t, 1, 1) != "-") return 0
  c2 = substr(t, 2, 1)
  return (c2 == " " || c2 == "\t") ? 1 : 0
}

# Unquote a single-line command/hook scalar without turning \n/\t/\r into control chars.
# Unescapes double-quoted escapes and doubled single quotes while keeping \n intact for shell eval.
function unquote_cmd(raw,    s, len, i, c, esc, out) {
  s = trim(raw); len = length(s)
  if (len >= 2 && substr(s, 1, 1) == "\"" && substr(s, len, 1) == "\"") {
    out = ""
    for (i = 2; i < len; i++) {
      c = substr(s, i, 1)
      if (c == "\\" && i < len - 1) {
        i++; esc = substr(s, i, 1)
        if (esc == "\"" || esc == "\\") out = out esc
        else out = out "\\" esc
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

# Extract the body inside matching [...] outside quotes/escapes, ignoring trailing comments.
function extract_inline_bracket(s,    len, i, c, sq, dq, kd) {
  s = trim(strip_comment(s))
  len = length(s)
  if (len < 2 || substr(s, 1, 1) != "[") return ""
  sq = 0; dq = 0; kd = 0
  for (i = 1; i <= len; i++) {
    c = substr(s, i, 1)
    if (sq) {
      if (c == "\047") {
        if (substr(s, i + 1, 1) == "\047") { i++; continue }
        sq = 0
      }
    } else if (dq) {
      if (c == "\\") { i++; continue }
      if (c == "\"") dq = 0
    } else {
      if (c == "\047") sq = 1
      else if (c == "\"") dq = 1
      else if (c == "[") kd++
      else if (c == "]") {
        kd--
        if (kd == 0) return substr(s, 2, i - 2)
      }
    }
  }
  return ""
}

# Parse an inline comma-separated flow list body with full quote, escape, and brace/bracket nesting support.
# strip_dotslash=1 strips leading "./" (for path lists); strip_dotslash=0 preserves verbatim commands.
function parse_inline_array_mode(str, strip_dotslash,    len, sq, dq, depth, st, i, c, seg, item) {
  len = length(str); sq = 0; dq = 0; depth = 0; st = 1
  for (i = 1; i <= len + 1; i++) {
    c = (i <= len) ? substr(str, i, 1) : ","
    if (i <= len) {
      if (sq) {
        if (c == "\047") {
          if (substr(str, i + 1, 1) == "\047") { i++; continue }
          sq = 0
        }
        continue
      }
      if (dq) {
        if (c == "\\") { i++; continue }
        if (c == "\"") dq = 0
        continue
      }
      if (c == "\047") { sq = 1; continue }
      if (c == "\"") { dq = 1; continue }
      if (c == "[" || c == "{") { depth++; continue }
      if ((c == "]" || c == "}") && depth > 0) { depth--; continue }
    }
    if (c == "," && depth == 0) {
      seg = trim(substr(str, st, i - st)); st = i + 1
      if (seg == "") continue
      item = trim(strip_dotslash ? unquote_val(seg) : unquote_cmd(seg))
      if (strip_dotslash) sub(/^\.\//, "", item)
      if (length(item) > 0) print item
    }
  }
}

function parse_inline_array(str) {
  parse_inline_array_mode(str, 1)
}

function parse_inline_array_raw(str) {
  parse_inline_array_mode(str, 0)
}

# Split an inline comma-separated flow list body into out_arr[1..n] (quote/brace-aware).
function split_inline_array(str, out_arr, strip_dotslash,    len, sq, dq, depth, st, i, c, seg, item, cnt) {
  len = length(str); sq = 0; dq = 0; depth = 0; st = 1; cnt = 0
  for (i = 1; i <= len + 1; i++) {
    c = (i <= len) ? substr(str, i, 1) : ","
    if (i <= len) {
      if (sq) {
        if (c == "\047") {
          if (substr(str, i + 1, 1) == "\047") { i++; continue }
          sq = 0
        }
        continue
      }
      if (dq) {
        if (c == "\\") { i++; continue }
        if (c == "\"") dq = 0
        continue
      }
      if (c == "\047") { sq = 1; continue }
      if (c == "\"") { dq = 1; continue }
      if (c == "[" || c == "{") { depth++; continue }
      if ((c == "]" || c == "}") && depth > 0) { depth--; continue }
    }
    if (c == "," && depth == 0) {
      seg = trim(substr(str, st, i - st)); st = i + 1
      if (seg == "") continue
      item = trim(unquote_val(seg))
      if (strip_dotslash) sub(/^\.\//, "", item)
      if (length(item) > 0) out_arr[++cnt] = item
    }
  }
  return cnt
}
'

# Backward-compatible POSIX AWK unquote function (quote-aware, preserves '#' and '\n' in shell cmds).
# shellcheck disable=SC2016
_YAML_AWK_UNQUOTE="$_RNEX_YAML_AWK_LEX"'
function unquote(v) {
  return trim(unquote_cmd(trim(strip_comment(v))))
}
'

# Shared POSIX AWK list item cleaner and quote-aware inline flow array parser.
# shellcheck disable=SC2016
_YAML_AWK_LIST_LIB="$_RNEX_YAML_AWK_LEX"'
function clean_item(v) {
  v = trim(unquote_val(trim(strip_comment(v))))
  sub(/^\.\//, "", v)
  return v
}
'

# ---- Generic Top-Level & Section YAML Primitives ---------------------------

# Read a top-level scalar property matching a regex pattern from a YAML file.
# Quote-aware: preserves '#' inside quoted scalars and ignores flow collections/nested keys.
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

# Read a top-level configuration key, checking .local.rnex.yaml first (local override),
# then falling back to rnex.yaml, and finally the provided default value.
yaml_get_top_level() {
  _ygt_pat="$1"; _ygt_def="${2:-}"
  _yaml_resolve_files
  _ygt_val="$(_yaml_top_level_from_file "$_wly" "$_ygt_pat")"
  [ -n "$_ygt_val" ] || _ygt_val="$(_yaml_top_level_from_file "$_wy" "$_ygt_pat")"
  if [ -n "$_ygt_val" ]; then
    printf '%s' "$_ygt_val"
  elif [ -n "$_ygt_def" ]; then
    printf '%s' "$_ygt_def"
  fi
}

# Read the top-level reposDir setting from .local.rnex.yaml or rnex.yaml.
# Normalizes relative paths (stripping leading './' and trailing slashes).
# Enforces safe directory paths (preventing path traversal escaping workspace root).
# Defaults to "repos" if unset, empty, or invalid.
yaml_get_repos_dir() {
  _yaml_resolve_files
  _ygrd_val="$(_yaml_top_level_from_file "$_wly" "reposDir")"
  [ -n "$_ygrd_val" ] || _ygrd_val="$(_yaml_top_level_from_file "$_wy" "reposDir")"

  # Strip surrounding whitespace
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

  # Security / validation: reject empty, '.', absolute paths, or path traversal escaping workspace root
  case "$_ygrd_val" in
    ''|.|/*|..|../*|*/..|*/../*)
      _ygrd_val="repos"
      ;;
  esac

  printf '%s' "$_ygrd_val"
}

# Return the absolute path to the member repositories root folder
get_repos_root() {
  _grr_dir="${NEXUS_DIR:-${RNEX_ROOT:-.}}"
  printf '%s/%s' "$_grr_dir" "$(yaml_get_repos_dir)"
}

# Resolve filesystem path for a specific member repository
get_repo_path() {
  _grp_name="$1"
  _grp_custom="$(yaml_get "$_grp_name" "path" 2>/dev/null || true)"
  if [ -n "$_grp_custom" ]; then
    case "$_grp_custom" in
      /*) printf '%s' "$_grp_custom" ;;
      *)  printf '%s/%s' "${NEXUS_DIR:-${RNEX_ROOT:-.}}" "$_grp_custom" ;;
    esac
  else
    printf '%s/%s' "$(get_repos_root)" "$_grp_name"
  fi
}

# Extract all item keys defined under a given top-level section (e.g., 'repos' or 'plugins').
# Handles block mappings ("  name:"), sequence items ("  - name"), and inline flow maps ("plugins: { a: true }").
_yaml_section_keys() {
  _ysk_f="$1"; _ysk_sec="$2"
  [ -f "$_ysk_f" ] || return 0
  # shellcheck disable=SC2016
  LC_ALL=C _YSK_SEC="$_ysk_sec" awk "${_RNEX_YAML_AWK_LEX}"'
    function emit_inline_map_keys(pv,    len, i, c, sq, dq, d, st, seg, cp, k) {
      pv = trim(pv); len = length(pv)
      if (len < 2 || substr(pv, 1, 1) != "{" || substr(pv, len, 1) != "}") return
      pv = substr(pv, 2, len - 2); len = length(pv)
      sq = 0; dq = 0; d = 0; st = 1
      for (i = 1; i <= len + 1; i++) {
        c = (i <= len) ? substr(pv, i, 1) : ","
        if (i <= len) {
          if (sq) { if (c == "\047") { if (substr(pv, i + 1, 1) == "\047") i++; else sq = 0 } continue }
          if (dq) { if (c == "\\") i++; else if (c == "\"") dq = 0; continue }
          if (c == "\047") { sq = 1; continue }
          if (c == "\"") { dq = 1; continue }
          if (c == "{" || c == "[") { d++; continue }
          if ((c == "}" || c == "]") && d > 0) { d--; continue }
        }
        if (c == "," && d == 0) {
          seg = trim(substr(pv, st, i - st)); st = i + 1
          if (seg == "") continue
          cp = find_colon(seg)
          if (cp > 0) {
            k = unquote_val(substr(seg, 1, cp - 1))
            if (length(k) > 0) print k
          }
        }
      }
    }
    BEGIN { sec = ENVIRON["_YSK_SEC"]; in_sec = 0; sec_indent = -1 }
    {
      cl = strip_comment($0)
      if (cl == "") next
      match(cl, /^[ \t]*/)
      indent = RLENGTH
      trimmed = substr(cl, indent + 1)
      if (trimmed == "") next
    }
    indent == 0 && !is_seq_line(trimmed) {
      cp = find_colon(trimmed)
      if (cp > 0 && unquote_val(substr(trimmed, 1, cp - 1)) == sec) {
        pv = trim(substr(trimmed, cp + 1))
        if (pv == "") { in_sec = 1; sec_indent = -1 }
        else if (substr(pv, 1, 1) == "{") { emit_inline_map_keys(pv); in_sec = 0 }
        else { in_sec = 0 }
        next
      }
      in_sec = 0
      next
    }
    !in_sec { next }

    in_sec && (sec_indent == -1) && (indent > 0) {
      sec_indent = indent
    }

    in_sec && (indent == sec_indent) {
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
# Tracks direct child indentation (prop_indent), inline flow maps (item: { enabled: false }),
# and boolean shorthand on plugins (e.g. `plugins: { my-plugin: false }` or `my-plugin: false`).
# Example: _yaml_section_get "rnex.yaml" "repos" "backend" "url"
_yaml_section_get() {
  _ysg_f="$1"; _ysg_sec="$2"; _ysg_item="$3"; _ysg_key="$4"
  [ -f "$_ysg_f" ] || return 0
  # shellcheck disable=SC2016
  LC_ALL=C _YSG_SEC="$_ysg_sec" _YSG_ITEM="$_ysg_item" _YSG_KEY="$_ysg_key" \
    awk "${_RNEX_YAML_AWK_LEX}"'
    function is_bool_state(v,    lc) {
      lc = tolower(trim(v))
      return (lc == "true" || lc == "false" || lc == "yes" || lc == "no" || lc == "1" || lc == "0" || lc == "on" || lc == "off" || lc == "enabled" || lc == "disabled" || lc == "none")
    }
    function lookup_inline_map(s, target_key,    len, i, c, sq, dq, d, st, seg, cp, k, rv) {
      s = trim(s); len = length(s)
      if (len < 2 || substr(s, 1, 1) != "{" || substr(s, len, 1) != "}") return 0
      s = substr(s, 2, len - 2); len = length(s)
      sq = 0; dq = 0; d = 0; st = 1
      for (i = 1; i <= len + 1; i++) {
        c = (i <= len) ? substr(s, i, 1) : ","
        if (i <= len) {
          if (sq) { if (c == "\047") { if (substr(s, i + 1, 1) == "\047") i++; else sq = 0 } continue }
          if (dq) { if (c == "\\") i++; else if (c == "\"") dq = 0; continue }
          if (c == "\047") { sq = 1; continue }
          if (c == "\"") { dq = 1; continue }
          if (c == "{" || c == "[") { d++; continue }
          if ((c == "}" || c == "]") && d > 0) { d--; continue }
        }
        if (c == "," && d == 0) {
          seg = trim(substr(s, st, i - st)); st = i + 1
          if (seg == "") continue
          cp = find_colon(seg)
          if (cp > 0) {
            k = unquote_val(substr(seg, 1, cp - 1))
            if (k == target_key) {
              rv = trim(substr(seg, cp + 1))
              if (rv != "{" && rv != "[" && substr(rv, 1, 1) != "{") {
                print unquote_val(rv)
              }
              return 1
            }
          }
        }
      }
      return 0
    }
    function lookup_inline_sec(s,    len, i, c, sq, dq, d, st, seg, cp, k, pv, sv) {
      s = trim(s); len = length(s)
      if (len < 2 || substr(s, 1, 1) != "{" || substr(s, len, 1) != "}") return 0
      s = substr(s, 2, len - 2); len = length(s)
      sq = 0; dq = 0; d = 0; st = 1
      for (i = 1; i <= len + 1; i++) {
        c = (i <= len) ? substr(s, i, 1) : ","
        if (i <= len) {
          if (sq) { if (c == "\047") { if (substr(s, i + 1, 1) == "\047") i++; else sq = 0 } continue }
          if (dq) { if (c == "\\") i++; else if (c == "\"") dq = 0; continue }
          if (c == "\047") { sq = 1; continue }
          if (c == "\"") { dq = 1; continue }
          if (c == "{" || c == "[") { d++; continue }
          if ((c == "}" || c == "]") && d > 0) { d--; continue }
        }
        if (c == "," && d == 0) {
          seg = trim(substr(s, st, i - st)); st = i + 1
          if (seg == "") continue
          cp = find_colon(seg)
          if (cp > 0) {
            k = unquote_val(substr(seg, 1, cp - 1))
            if (k == item) {
              pv = trim(substr(seg, cp + 1))
              if (substr(pv, 1, 1) == "{") {
                if (lookup_inline_map(pv, key)) return 1
              } else if (sec == "plugins" && key == "enabled") {
                sv = unquote_val(pv)
                if (is_bool_state(sv)) { print sv; return 1 }
              }
              return 1
            }
          }
        }
      }
      return 0
    }
    BEGIN {
      sec = ENVIRON["_YSG_SEC"]
      item = ENVIRON["_YSG_ITEM"]
      key = ENVIRON["_YSG_KEY"]
      in_sec = 0; in_target = 0; item_indent = -1; prop_indent = -1
    }
    {
      cl = strip_comment($0)
      if (cl == "") next
      match(cl, /^[ \t]*/)
      indent = RLENGTH
      trimmed = substr(cl, indent + 1)
      if (trimmed == "") next
    }
    indent == 0 && !is_seq_line(trimmed) {
      cp = find_colon(trimmed)
      if (cp > 0 && unquote_val(substr(trimmed, 1, cp - 1)) == sec) {
        pv0 = trim(substr(trimmed, cp + 1))
        if (pv0 == "") {
          in_sec = 1; in_target = 0; item_indent = -1; prop_indent = -1
        } else if (substr(pv0, 1, 1) == "{") {
          if (lookup_inline_sec(pv0)) exit
          in_sec = 0
        } else {
          in_sec = 0
        }
        next
      }
      in_sec = 0; in_target = 0
      next
    }
    !in_sec { next }

    in_target && (indent <= item_indent) {
      in_target = 0
      prop_indent = -1
    }

    !in_target {
      if (!is_seq_line(trimmed)) {
        cp = find_colon(trimmed)
        if (cp > 0) {
          k = unquote_val(substr(trimmed, 1, cp - 1))
          pv = trim(substr(trimmed, cp + 1))
          if (k == item) {
            if (pv == "") {
              in_target = 1
              item_indent = indent
              prop_indent = -1
              next
            } else if (substr(pv, 1, 1) == "{") {
              lookup_inline_map(pv, key)
              exit
            } else if (sec == "plugins" && key == "enabled") {
              sv = unquote_val(pv)
              if (is_bool_state(sv)) { print sv; exit }
            }
          }
        }
      }
    }

    in_target && (indent > item_indent) {
      if (!is_seq_line(trimmed)) {
        if (prop_indent == -1 || indent < prop_indent) {
          prop_indent = indent
        }
        if (indent == prop_indent) {
          cp = find_colon(trimmed)
          if (cp > 0) {
            k = unquote_val(substr(trimmed, 1, cp - 1))
            if (k == key) {
              val = trim(substr(trimmed, cp + 1))
              print unquote_val(val)
              exit
            }
          }
        }
      }
    }
  ' "$_ysg_f"
}

# Update or insert a key-value property ($field: $value) under a specific item ($item)
# within a top-level section ($sec). Matches keys literally (safe for names containing '.')
# and passes values via ENVIRON to preserve backslashes.
# Validate that a YAML scalar contains no embedded newlines or CR characters.
_yaml_validate_scalar() {
  case "${1:-}" in
    *"
"*|*"$(printf '\r')"*) return 1 ;;
  esac
  return 0
}

# Format a scalar value safely for single-line YAML emission (quotes values with special chars).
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

_yaml_section_set_unlocked() {
  _yss_file="$1"; _yss_sec="$2"; _yss_item="$3"; _yss_field="$4"; _yss_value="$5"
  _yaml_validate_scalar "$_yss_item" || { log_err "Unsafe newline in YAML key"; return 1; }
  _yaml_validate_scalar "$_yss_field" || { log_err "Unsafe newline in YAML field"; return 1; }
  _yaml_validate_scalar "$_yss_value" || { log_err "Unsafe newline in YAML value"; return 1; }
  _yss_item_fmt="$(_yaml_format_scalar "$_yss_item")"
  _yss_value="$(_yaml_format_scalar "$_yss_value")"

  if [ ! -s "$_yss_file" ]; then
    _tmp="$(rnex_mktemp_in "$(dirname -- "$_yss_file")" ".rnex_yaml")" || return 1
    printf '%s:\n  %s:\n    %s: %s\n' "$_yss_sec" "$_yss_item_fmt" "$_yss_field" "$_yss_value" > "$_tmp" && \
      rnex_atomic_write_file "$_yss_file" "$_tmp"
    return $?
  fi

  _tmp="$(rnex_mktemp_in "$(dirname -- "$_yss_file")" ".rnex_yaml")" || return 1
  # shellcheck disable=SC2016
  if LC_ALL=C _YSS_SEC="$_yss_sec" _YSS_ITEM="$_yss_item" _YSS_ITEM_FMT="$_yss_item_fmt" \
    _YSS_FIELD="$_yss_field" _YSS_VAL="$_yss_value" \
    awk "${_RNEX_YAML_AWK_LEX}"'
    function is_empty_rhs(rhs,    lc) {
      lc = tolower(trim(rhs))
      return (lc == "" || lc == "{}" || lc == "[]" || lc == "null" || lc == "~")
    }
    function is_bool_state(v,    lc) {
      lc = tolower(trim(v))
      return (lc == "true" || lc == "false" || lc == "yes" || lc == "no" || lc == "1" || lc == "0" || lc == "on" || lc == "off" || lc == "enabled" || lc == "disabled" || lc == "none")
    }
    function expand_inline_map_set(s, ipad, ppad, field, value,    len, i, c, sq, dq, d, st, seg, cp, rk, rv, updated) {
      len = length(s)
      s = substr(s, 2, len - 2); len = length(s)
      sq = 0; dq = 0; d = 0; st = 1; updated = 0
      printf "%s%s:\n", ipad, ITEM_FMT
      for (i = 1; i <= len + 1; i++) {
        c = (i <= len) ? substr(s, i, 1) : ","
        if (i <= len) {
          if (sq) { if (c == "\047") { if (substr(s, i + 1, 1) == "\047") i++; else sq = 0 } continue }
          if (dq) { if (c == "\\") i++; else if (c == "\"") dq = 0; continue }
          if (c == "\047") { sq = 1; continue }
          if (c == "\"") { dq = 1; continue }
          if (c == "{" || c == "[") { d++; continue }
          if ((c == "}" || c == "]") && d > 0) { d--; continue }
        }
        if (c == "," && d == 0) {
          seg = trim(substr(s, st, i - st)); st = i + 1
          if (seg == "") continue
          cp = find_colon(seg)
          if (cp > 0) {
            rk = trim(substr(seg, 1, cp - 1))
            rv = trim(substr(seg, cp + 1))
            if (unquote_val(rk) == field) {
              printf "%s%s: %s\n", ppad, field, value
              updated = 1
            } else {
              printf "%s%s: %s\n", ppad, rk, rv
            }
          }
        }
      }
      if (!updated) {
        printf "%s%s: %s\n", ppad, field, value
      }
    }
    BEGIN {
      sec = ENVIRON["_YSS_SEC"]
      item = ENVIRON["_YSS_ITEM"]
      ITEM_FMT = ENVIRON["_YSS_ITEM_FMT"]
      field = ENVIRON["_YSS_FIELD"]
      value = ENVIRON["_YSS_VAL"]
      p1_in_sec = 0; p1_sec_ind = -1; has_item = 0; seen_sec = 0; p1_prop_ind = -1; p1_in_target = 0
      p2_in_sec = 0; p2_in_target = 0; p2_field_set = 0; p2_added = 0; p2_blank_cnt = 0
    }
    NR == FNR {
      cl = strip_comment($0)
      if (cl == "") next
      match(cl, /^[ \t]*/); ind = RLENGTH; tr = substr(cl, ind + 1)
      if (tr == "") next
      if (ind == 0 && !is_seq_line(tr)) {
        cp = find_colon(tr)
        if (cp > 0 && unquote_val(substr(tr, 1, cp - 1)) == sec) {
          seen_sec = 1
          p1_in_sec = 1; p1_in_target = 0
        } else {
          p1_in_sec = 0; p1_in_target = 0
        }
        next
      }
      if (!p1_in_sec) next
      if (p1_sec_ind == -1 && ind > 0) p1_sec_ind = ind
      if (p1_in_target && ind <= p1_sec_ind) p1_in_target = 0
      if (ind == p1_sec_ind) {
        if (sec == "plugins" && is_seq_line(tr)) {
          sv = trim(substr(tr, 2))
          cp = find_colon(sv)
          if (cp > 0) sv = trim(substr(sv, 1, cp - 1))
          if (unquote_val(sv) == item) has_item = 1
        } else if (!is_seq_line(tr)) {
          cp = find_colon(tr)
          if (cp > 0 && unquote_val(substr(tr, 1, cp - 1)) == item) {
            has_item = 1
            if (trim(substr(tr, cp + 1)) == "") p1_in_target = 1
          }
        }
        next
      }
      if (p1_in_target && ind > p1_sec_ind && !is_seq_line(tr)) {
        if (p1_prop_ind == -1 || ind < p1_prop_ind) p1_prop_ind = ind
      }
      next
    }
    FNR == 1 {
      sec_ind = (p1_sec_ind > 0) ? p1_sec_ind : 2
      prop_ind = (p1_prop_ind > sec_ind) ? p1_prop_ind : (sec_ind + 2)
      ipad = ""; for (_i = 1; _i <= sec_ind; _i++) ipad = ipad " "
      ppad = ""; for (_i = 1; _i <= prop_ind; _i++) ppad = ppad " "
    }
    {
      cl = strip_comment($0)
      if (cl == "") {
        if (p2_in_target) {
          p2_blank_cnt++
          p2_blanks[p2_blank_cnt] = $0
          next
        }
        print
        next
      }
      match(cl, /^[ \t]*/); ind = RLENGTH; tr = substr(cl, ind + 1)
      if (tr == "") { print; next }

      if (ind == 0 && !is_seq_line(tr)) {
        if (p2_in_target && !p2_field_set) {
          printf "%s%s: %s\n", ppad, field, value
          p2_field_set = 1
        }
        if (p2_in_target) {
          for (_b = 1; _b <= p2_blank_cnt; _b++) print p2_blanks[_b]
          p2_blank_cnt = 0
        }
        p2_in_target = 0
        cp = find_colon(tr)
        if (cp > 0 && unquote_val(substr(tr, 1, cp - 1)) == sec) {
          p2_in_sec = 1
          pv0 = trim(substr(tr, cp + 1))
          if (!has_item && !p2_added) {
            if (is_empty_rhs(pv0)) {
              printf "%s:\n%s%s:\n%s%s: %s\n", sec, ipad, ITEM_FMT, ppad, field, value
            } else {
              print
              printf "%s%s:\n%s%s: %s\n", ipad, ITEM_FMT, ppad, field, value
            }
            p2_added = 1
            next
          }
          if (is_empty_rhs(pv0)) {
            printf "%s:\n", sec
            next
          }
          print
          next
        }
        p2_in_sec = 0
        print
        next
      }

      if (p2_in_sec && ind == sec_ind) {
        if (p2_in_target && !p2_field_set) {
          printf "%s%s: %s\n", ppad, field, value
          p2_field_set = 1
        }
        if (p2_in_target) {
          for (_b = 1; _b <= p2_blank_cnt; _b++) print p2_blanks[_b]
          p2_blank_cnt = 0
          p2_in_target = 0
        }
        if (has_item && sec == "plugins" && is_seq_line(tr)) {
          sv = trim(substr(tr, 2))
          cp = find_colon(sv)
          if (cp > 0) sv = trim(substr(sv, 1, cp - 1))
          if (unquote_val(sv) == item) {
            printf "%s%s:\n%s%s: %s\n", ipad, ITEM_FMT, ppad, field, value
            p2_field_set = 1
            next
          }
        } else if (has_item && !is_seq_line(tr)) {
          cp = find_colon(tr)
          if (cp > 0 && unquote_val(substr(tr, 1, cp - 1)) == item) {
            pv = trim(substr(tr, cp + 1))
            if (pv == "") {
              p2_in_target = 1
              p2_field_set = 0
              print
              next
            } else if (is_empty_rhs(pv)) {
              printf "%s%s:\n%s%s: %s\n", ipad, ITEM_FMT, ppad, field, value
              p2_field_set = 1
              next
            } else if (substr(pv, 1, 1) == "{" && substr(pv, length(pv), 1) == "}") {
              expand_inline_map_set(pv, ipad, ppad, field, value)
              p2_field_set = 1
              next
            } else if (sec == "plugins" && is_bool_state(unquote_val(pv))) {
              prev_b = unquote_val(pv)
              printf "%s%s:\n", ipad, ITEM_FMT
              if (field != "enabled") {
                printf "%senabled: %s\n", ppad, prev_b
              }
              printf "%s%s: %s\n", ppad, field, value
              p2_field_set = 1
              next
            }
          }
        }
        print
        next
      }

      if (p2_in_target) {
        if (ind < sec_ind) {
          if (!p2_field_set) {
            printf "%s%s: %s\n", ppad, field, value
            p2_field_set = 1
          }
          for (_b = 1; _b <= p2_blank_cnt; _b++) print p2_blanks[_b]
          p2_blank_cnt = 0
          p2_in_target = 0
          print
          next
        }
        for (_b = 1; _b <= p2_blank_cnt; _b++) print p2_blanks[_b]
        p2_blank_cnt = 0
        if (ind == prop_ind && !is_seq_line(tr)) {
          cp = find_colon(tr)
          if (cp > 0 && unquote_val(substr(tr, 1, cp - 1)) == field) {
            printf "%s%s: %s\n", ppad, field, value
            p2_field_set = 1
            next
          }
        }
        print
        next
      }

      print
    }
    END {
      if (p2_in_target && !p2_field_set) {
        printf "%s%s: %s\n", ppad, field, value
        p2_field_set = 1
      }
      if (p2_in_target) {
        for (_b = 1; _b <= p2_blank_cnt; _b++) print p2_blanks[_b]
        p2_blank_cnt = 0
      }
      if (!seen_sec && !p2_added) {
        printf "\n%s:\n%s%s:\n%s%s: %s\n", sec, ipad, ITEM_FMT, ppad, field, value
      }
    }
  ' "$_yss_file" "$_yss_file" > "$_tmp"; then
    rnex_atomic_write_file "$_yss_file" "$_tmp"
    return $?
  fi
  rm -f "$_tmp"
  return 1
}

_yaml_section_set() {
  _yaml_with_lock "$1" _yaml_section_set_unlocked "$@"
}

_yaml_section_remove_unlocked() {
  _ysr_file="$1"; _ysr_sec="$2"; _ysr_name="$3"
  [ -f "$_ysr_file" ] || return 0
  [ -s "$_ysr_file" ] || return 0
  _tmp="$(rnex_mktemp_in "$(dirname -- "$_ysr_file")" ".rnex_yaml")" || return 1
  # shellcheck disable=SC2016
  if LC_ALL=C _YSR_SEC="$_ysr_sec" _YSR_NAME="$_ysr_name" awk "${_RNEX_YAML_AWK_LEX}"'
    BEGIN {
      sec = ENVIRON["_YSR_SEC"]; name = ENVIRON["_YSR_NAME"]
      in_sec = 0; sec_indent = -1; skip = 0; skip_indent = -1
    }
    {
      cl = strip_comment($0)
      if (cl == "") {
        if (!skip) print
        next
      }
      match(cl, /^[ \t]*/); ind = RLENGTH; tr = substr(cl, ind + 1)
      if (tr == "") {
        if (!skip) print
        next
      }

      if (ind == 0 && !is_seq_line(tr)) {
        skip = 0; skip_indent = -1
        cp = find_colon(tr)
        if (cp > 0 && unquote_val(substr(tr, 1, cp - 1)) == sec) {
          in_sec = 1; sec_indent = -1
        } else {
          in_sec = 0; sec_indent = -1
        }
        print
        next
      }

      if (!in_sec) {
        print
        next
      }

      if (sec_indent == -1 && ind > 0) sec_indent = ind

      if (skip) {
        if (ind > skip_indent) next
        skip = 0; skip_indent = -1
      }

      if (ind == sec_indent) {
        if (is_seq_line(tr)) {
          sv = trim(substr(tr, 2))
          cp = find_colon(sv)
          if (cp > 0) sv = trim(substr(sv, 1, cp - 1))
          if (unquote_val(sv) == name) {
            skip = 1; skip_indent = ind
            next
          }
        } else {
          cp = find_colon(tr)
          if (cp > 0 && unquote_val(substr(tr, 1, cp - 1)) == name) {
            skip = 1; skip_indent = ind
            next
          }
        }
      }

      print
    }
  ' "$_ysr_file" > "$_tmp"; then
    rnex_atomic_write_file "$_ysr_file" "$_tmp"
    return $?
  fi
  rm -f "$_tmp"
  return 1
}

_yaml_section_remove() {
  [ -f "$1" ] || return 0
  _yaml_with_lock "$1" _yaml_section_remove_unlocked "$@"
}

# ---- Git Configuration Operations (git.ignore & git.hooks) -----------------

# Extract list items under git.ignore from a YAML file.
_yaml_git_ignore_from_file() {
  _ygif_f="$1"
  [ -f "$_ygif_f" ] || return 0
  # shellcheck disable=SC2016
  LC_ALL=C awk "${_YAML_AWK_LIST_LIB}"'
    /^git:[ \t]*(#.*)?$/ { in_git=1; in_ignore=0; next }
    in_git && /^[^ \t#]/ { exit }
    !in_git { next }
    {
      cl = strip_comment($0)
      if (cl == "") next
      match(cl, /^[ \t]*/)
      indent = RLENGTH
      trimmed = substr(cl, indent + 1)
    }
    trimmed == "" { next }

    in_ignore {
      if (indent > ignore_indent || (indent == ignore_indent && is_seq_line(trimmed))) {
        if (is_seq_line(trimmed)) {
          item = clean_item(substr(trimmed, 2))
          if (length(item) > 0) print item
        }
        next
      }
      in_ignore = 0
    }

    !in_ignore {
      cp = find_colon(trimmed)
      if (cp > 0 && unquote_val(substr(trimmed, 1, cp - 1)) == "ignore") {
        ignore_indent = indent
        val = trim(substr(trimmed, cp + 1))
        if (val == "") {
          in_ignore = 1
          next
        }
        if (substr(val, 1, 1) == "[") {
          parse_inline_array(extract_inline_bracket(val))
          exit
        }
        item = clean_item(val)
        if (length(item) > 0) print item
        exit
      }
    }
  ' "$_ygif_f"
}

# Read list items under git.ignore merged from rnex.yaml and .local.rnex.yaml.
yaml_get_git_ignore() {
  _yaml_resolve_files
  {
    _yaml_git_ignore_from_file "$_wy"
    _yaml_git_ignore_from_file "$_wly"
  } | awk '!seen[$0]++'
}

# Parse Git hook declarations under git.hooks from a single YAML file, filtering by state.
# Supports nested maps (git.hooks.<hook>: [cmds] | false | enabled: false), block sequences,
# and inline arrays.
#
# @param $1 Path to YAML file.
# @param $2 Filter mode: "enabled" (default) or "disabled".
# @returns Newline-delimited list of matching hook names.
# @pure
_yaml_parse_git_hooks_by_state() {
  _ypghs_f="$1"
  _ypghs_mode="${2:-enabled}"
  [ -f "$_ypghs_f" ] || return 0
  # shellcheck disable=SC2016
  LC_ALL=C awk -v mode="$_ypghs_mode" "${_YAML_AWK_UNQUOTE}"'
    /^git:[ \t]*(#.*)?$/ { in_git=1; next }
    in_git && /^[^ \t#]/ { exit }
    !in_git { next }

    {
      cl = strip_comment($0)
      if (cl == "") next
      match(cl, /^[ \t]*/)
      indent = RLENGTH
      trimmed = substr(cl, indent + 1)
    }
    trimmed == "" { next }

    in_hooks && (indent <= hooks_indent) { in_hooks=0 }

    !in_hooks {
      if (trimmed ~ /^hooks:[ \t]*/) {
        in_hooks = 1
        hooks_indent = indent
        hook_item_indent = -1
        current_hook = ""
        val = trimmed
        sub(/^hooks:[ \t]*/, "", val)
        val = trim(val)
        if (substr(val, 1, 1) == "[") {
          n = split_inline_array(extract_inline_bracket(val), parts, 0)
          for (i = 1; i <= n; i++) {
            item = parts[i]
            if (item ~ /^[a-z][a-z0-9-]*$/) {
              if (!(item in hook_seen)) {
                hook_seen[item] = 1
                hook_names[++hook_count] = item
              }
              hook_enabled[item] = 1
            }
          }
          in_hooks = 0
        }
      }
      next
    }

    in_hooks {
      if (hook_item_indent == -1) {
        hook_item_indent = indent
      }

      if (indent == hook_item_indent) {
        if (trimmed ~ /^-([ \t]|$)/) {
          current_hook = ""
          item = unquote(substr(trimmed, 2))
          if (item ~ /^[a-z][a-z0-9-]*$/) {
            if (!(item in hook_seen)) {
              hook_seen[item] = 1
              hook_names[++hook_count] = item
            }
            hook_enabled[item] = 1
          }
          next
        }

        if (trimmed ~ /^[a-z0-9"\047][^:]*:[ \t]*/) {
          k = trimmed
          sub(/:.*/, "", k)
          k = unquote(k)
          if (k ~ /^[a-z][a-z0-9-]*$/) {
            current_hook = k
            if (!(k in hook_seen)) {
              hook_seen[k] = 1
              hook_names[++hook_count] = k
            }
            val = trimmed
            sub(/^[^:]*:[ \t]*/, "", val)
            val = unquote(val)
            if (val == "false" || val ~ /^\{[ \t]*enabled:[ \t]*false[ \t]*\}/) {
              hook_enabled[k] = 0
            } else {
              hook_enabled[k] = 1
            }
          } else {
            current_hook = ""
          }
          next
        }
      }

      if (current_hook != "" && indent > hook_item_indent) {
        if (trimmed ~ /^enabled:[ \t]*false([ \t]|$|#)/) {
          hook_enabled[current_hook] = 0
        }
      }
    }

    END {
      want = (mode == "disabled") ? 0 : 1
      for (i = 1; i <= hook_count; i++) {
        h = hook_names[i]
        if (hook_enabled[h] == want) {
          print h
        }
      }
    }
  ' "$_ypghs_f"
}

# Extract list of enabled hook names defined under git.hooks from a single YAML file.
_yaml_parse_git_hooks_from_file() {
  _yaml_parse_git_hooks_by_state "$1" "enabled"
}

# Extract list of explicitly disabled hook names under git.hooks from a single YAML file.
_yaml_parse_disabled_git_hooks_from_file() {
  _yaml_parse_git_hooks_by_state "$1" "disabled"
}

# Enumerate configured hook names under git.hooks merged from rnex.yaml and .local.rnex.yaml.
# Respects .local.rnex.yaml priority: hooks explicitly disabled in .local.rnex.yaml are excluded.
# Results are strictly deduplicated and sorted deterministically.
yaml_get_git_hooks() {
  _yaml_resolve_files
  _local_hooks=""
  _local_disabled=""
  if [ -f "$_wly" ]; then
    _local_hooks="$(_yaml_parse_git_hooks_from_file "$_wly")"
    _local_disabled="$(_yaml_parse_disabled_git_hooks_from_file "$_wly")"
  fi
  _base_hooks=""
  if [ -f "$_wy" ]; then
    _base_hooks="$(_yaml_parse_git_hooks_from_file "$_wy")"
  fi
  {
    printf '%s\n' "$_local_hooks"
    if [ -n "$_base_hooks" ]; then
      printf '%s\n' "$_base_hooks" | while read -r _bh; do
        [ -n "$_bh" ] || continue
        if [ -n "$_local_disabled" ] && printf '%s\n' "$_local_disabled" | grep -Fxq -- "$_bh"; then
          continue
        fi
        printf '%s\n' "$_bh"
      done
    fi
  } | awk 'NF' | LC_ALL=C sort -u
}

# Extract command list for a specific hook under git.hooks.<hook_name> from a YAML file.
_yaml_git_hook_commands_from_file() {
  _yghc_f="$1"; _yghc_hook="$2"
  [ -f "$_yghc_f" ] || return 0
  # shellcheck disable=SC2016
  LC_ALL=C awk -v target_hook="$_yghc_hook" "${_YAML_AWK_UNQUOTE}"'
    /^git:[ \t]*(#.*)?$/ { in_git=1; next }
    in_git && /^[^ \t#]/ { exit }
    !in_git { next }
    {
      cl = strip_comment($0)
      if (cl == "") next
      match(cl, /^[ \t]*/)
      indent = RLENGTH
      trimmed = substr(cl, indent + 1)
    }
    trimmed == "" { next }

    in_hook_cmds {
      if (indent > target_indent) {
        if (trimmed ~ /^enabled:[ \t]*false([ \t]|$|#)/) {
          exit
        }
        if (is_seq_line(trimmed)) {
          item = unquote(substr(trimmed, 2))
          if (length(item) > 0) print item
        }
        next
      }
      exit
    }

    in_hooks && (indent <= hooks_indent) { in_hooks=0 }

    !in_hooks {
      if (trimmed ~ /^hooks:[ \t]*(#.*)?$/) {
        in_hooks = 1
        hooks_indent = indent
      }
      next
    }

    in_hooks {
      cp = find_colon(trimmed)
      if (cp > 0 && unquote_val(substr(trimmed, 1, cp - 1)) == target_hook) {
        target_indent = indent
        val = trim(substr(trimmed, cp + 1))
        if (unquote(val) == "false") {
          exit
        }
        if (val == "") {
          in_hook_cmds = 1
          next
        }
        if (substr(val, 1, 1) == "[") {
          parse_inline_array_raw(extract_inline_bracket(val))
          exit
        }
        uval = unquote(val)
        if (uval != "true" && substr(uval, 1, 1) != "{" && length(uval) > 0) {
          print uval
        }
        exit
      }
    }
  ' "$_yghc_f"
}

# Read command list for a specific hook under git.hooks.<hook_name>
# with .local.rnex.yaml override priority.
#
# @param $1 Hook name to query (e.g., pre-commit, post-merge).
# @returns Shell commands to execute for the given hook.
# @pure
yaml_get_git_hook_commands() {
  _hook_name="$1"
  _yaml_resolve_files
  if [ -f "$_wly" ]; then
    if _yaml_parse_disabled_git_hooks_from_file "$_wly" | grep -Fxq -- "$_hook_name"; then
      return 0
    fi
    if _yaml_parse_git_hooks_from_file "$_wly" | grep -Fxq -- "$_hook_name"; then
      _yaml_git_hook_commands_from_file "$_wly" "$_hook_name"
      return 0
    fi
  fi
  if [ -f "$_wy" ]; then
    _yaml_git_hook_commands_from_file "$_wy" "$_hook_name"
  fi
}

# ---- Lifecycle Hooks Configuration Operations (rnexHooks) ---------------

# ==============================================================================
# _yaml_to_camel
#
# Summary:
#   Converts a snake_case or kebab-case identifier to camelCase while preserving
#   identifiers that are already camelCase cleanly.
#
# @param $1 raw_ident Identifier string (e.g. "before_repo_add" or "beforeRepoAdd").
# @returns camelCase identifier on stdout.
# @pure
# ==============================================================================
_yaml_to_camel() {
  _ytc_raw="${1:-}"
  [ -n "$_ytc_raw" ] || return 0
  case "$_ytc_raw" in
    *[_-]*)
      printf '%s' "$_ytc_raw" | awk -F'[_-]+' '
        {
          out = $1
          for (i = 2; i <= NF; i++) {
            if ($i != "") {
              out = out toupper(substr($i, 1, 1)) substr($i, 2)
            }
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

# Extract list of hook/event names defined under rnexHooks from a YAML file.
_yaml_rnex_hooks_list_from_file() {
  _yrhl_f="$1"
  [ -f "$_yrhl_f" ] || return 0
  awk '
    /^[ \t]*#/ || /^[ \t]*$/ { next }
    {
      match($0, /^[ \t]*/)
      indent = RLENGTH
      trimmed = substr($0, indent + 1)
    }
    trimmed ~ /^([#]|$)/ { next }

    # Detect top-level rnexHooks section header
    indent == 0 && trimmed ~ /^rnexHooks:[ \t]*(#.*)?$/ {
      in_hooks = 1
      hooks_indent = indent
      next
    }
    indent == 0 && trimmed ~ /^[a-zA-Z0-9_.-]+:/ {
      in_hooks = 0
      next
    }

    in_hooks && (indent <= hooks_indent) {
      in_hooks = 0
      next
    }

    in_hooks {
      if (trimmed ~ /^-([ \t]|$)/) next
      if (trimmed ~ /^[a-zA-Z0-9_.-]+:[ \t]*/) {
        k = trimmed
        sub(/:.*/, "", k)
        gsub(/^["\047]|["\047]$/, "", k)
        gsub(/[[:space:]]/, "", k)
        if (length(k) > 0) print k
      }
    }
  ' "$_yrhl_f" | awk '!seen[$0]++'
}

# Extract command list for a specific hook under rnexHooks.<event_name> from a YAML file.
_yaml_rnex_hook_commands_from_file() {
  _yrhc_f="$1"; _yrhc_hook="$2"
  [ -f "$_yrhc_f" ] || return 0
  # shellcheck disable=SC2016
  LC_ALL=C awk -v target_hook="$_yrhc_hook" "${_YAML_AWK_UNQUOTE}"'
    BEGIN {
      in_hooks = 0
      in_hook_cmds = 0
    }
    {
      cl = strip_comment($0)
      if (cl == "") next
      match(cl, /^[ \t]*/)
      indent = RLENGTH
      trimmed = substr(cl, indent + 1)
    }
    trimmed == "" { next }

    in_hook_cmds {
      if (indent > target_indent || (indent == target_indent && is_seq_line(trimmed))) {
        if (is_seq_line(trimmed)) {
          item = unquote(substr(trimmed, 2))
          if (length(item) > 0) print item
        }
        next
      }
      in_hook_cmds = 0
    }

    indent == 0 && trimmed ~ /^rnexHooks:[ \t]*(#.*)?$/ {
      in_hooks = 1
      hooks_indent = indent
      next
    }

    indent == 0 && !is_seq_line(trimmed) && find_colon(trimmed) > 0 {
      in_hooks = 0
      next
    }

    in_hooks && (indent <= hooks_indent) {
      in_hooks = 0
      next
    }

    in_hooks {
      cp = find_colon(trimmed)
      if (cp > 0 && unquote_val(substr(trimmed, 1, cp - 1)) == target_hook) {
        target_indent = indent
        val = trim(substr(trimmed, cp + 1))
        if (val == "") {
          in_hook_cmds = 1
          next
        }
        if (substr(val, 1, 1) == "[") {
          parse_inline_array_raw(extract_inline_bracket(val))
          next
        }
        item = unquote(val)
        if (length(item) > 0) print item
        next
      }
    }
  ' "$_yrhc_f"
}

# ==============================================================================
# rnex_yaml_get_rnex_hooks
#
# Summary:
#   Reads lifecycle hook commands for a specified stage from rnexHooks.<stage>
#   with strict .local.rnex.yaml override priority over rnex.yaml.
#   Adheres to strict opt-in execution: if the stage is not explicitly configured
#   or is set to an empty list / false, zero commands are returned.
#
# Architectural Layer:
#   Configuration Parser Layer (YAML Reader)
#
# Design Pattern:
#   Strategy / Information Expert (reads parsed YAML models deterministically)
#
# Arguments:
#   $1 - Optional workspace root directory (defaults to NEXUS_DIR or .).
#   $2 - Lifecycle stage name (e.g. "preSync", "postSync", "afterSync", "beforeSync").
#
# Returns:
#   Outputs newline-delimited hook command strings to stdout.
#   Returns 0 on success.
#
# Purity:
#   @pure (stateless file inspection, zero side effects)
# ==============================================================================
rnex_yaml_get_rnex_hooks() {
  _rygh_ws="${1:-${NEXUS_DIR:-${RNEX_ROOT:-.}}}"
  _rygh_stage="${2:-}"
  [ -n "$_rygh_stage" ] || return 0

  _rygh_stage_norm="$(_yaml_to_camel "$_rygh_stage")"

  # Stage aliases: preSync <-> beforeSync; postSync <-> afterSync
  _rygh_alias=""
  case "$_rygh_stage_norm" in
    preSync)    _rygh_alias="beforeSync" ;;
    beforeSync) _rygh_alias="preSync" ;;
    postSync)   _rygh_alias="afterSync" ;;
    afterSync)  _rygh_alias="postSync" ;;
  esac

  if [ -n "${1:-}" ]; then
    _rygh_wly="$_rygh_ws/${RNEX_LOCAL_CONFIG_FILE:-.local.rnex.yaml}"
    _rygh_wy="$_rygh_ws/${RNEX_CONFIG_FILE:-rnex.yaml}"
  else
    _rygh_wly="${WORKSPACE_LOCAL_YAML:-$_rygh_ws/${RNEX_LOCAL_CONFIG_FILE:-.local.rnex.yaml}}"
    _rygh_wy="${WORKSPACE_YAML:-$_rygh_ws/${RNEX_CONFIG_FILE:-rnex.yaml}}"
  fi

  # 1. Check .local.rnex.yaml (highest priority)
  if [ -f "$_rygh_wly" ]; then
    _local_stages="$(_yaml_rnex_hooks_list_from_file "$_rygh_wly")"
    if printf '%s\n' "$_local_stages" | grep -Fxq -- "$_rygh_stage_norm"; then
      _yaml_rnex_hook_commands_from_file "$_rygh_wly" "$_rygh_stage_norm"
      return 0
    elif [ -n "$_rygh_alias" ] && printf '%s\n' "$_local_stages" | grep -Fxq -- "$_rygh_alias"; then
      _yaml_rnex_hook_commands_from_file "$_rygh_wly" "$_rygh_alias"
      return 0
    fi
  fi

  # 2. Fall back to rnex.yaml
  if [ -f "$_rygh_wy" ]; then
    _base_stages="$(_yaml_rnex_hooks_list_from_file "$_rygh_wy")"
    if printf '%s\n' "$_base_stages" | grep -Fxq -- "$_rygh_stage_norm"; then
      _yaml_rnex_hook_commands_from_file "$_rygh_wy" "$_rygh_stage_norm"
      return 0
    elif [ -n "$_rygh_alias" ] && printf '%s\n' "$_base_stages" | grep -Fxq -- "$_rygh_alias"; then
      _yaml_rnex_hook_commands_from_file "$_rygh_wy" "$_rygh_alias"
      return 0
    fi
  fi

  return 0
}

# Backward compatibility wrapper for rnex_yaml_get_rnex_hooks
yaml_get_rnex_hook_commands() {
  rnex_yaml_get_rnex_hooks "${NEXUS_DIR:-${RNEX_ROOT:-.}}" "$1"
}

# ---- Plugin Configuration Operations ---------------------------------------

_yaml_list_plugins_from_file() {
  _yaml_section_keys "$1" "plugins"
}

yaml_list_plugins() {
  _yaml_resolve_files
  {
    _yaml_list_plugins_from_file "$_wy"
    _yaml_list_plugins_from_file "$_wly"
  } | awk '!seen[$0]++'
}

_yaml_plugin_get_from_file() {
  _yaml_section_get "$1" "plugins" "$2" "$3"
}

# ==============================================================================
# yaml_get_plugin_config
#
# Query a scalar plugin configuration setting (plugins.<plugin>.<key>) with
# strict two-level source-of-truth hierarchy and plugin defaults fallback:
#   1. .local.rnex.yaml ($NEXUS_LOCAL_CONFIG or $WORKSPACE_LOCAL_YAML)
#   2. rnex.yaml        ($NEXUS_CONFIG or $WORKSPACE_YAML)
#   3. <resolved_plugin_dir>/plugin.yaml (config_defaults.<key>)
#
# @param $1 plugin_name Target plugin name (e.g. "my-plugin").
# @param $2 key_name    Property key name (e.g. "path", "wiki_dir", "enabled").
# @returns 0 and value string if resolved; 1 if unset/not found.
# @pure Read-only configuration query.
# ==============================================================================
yaml_get_plugin_config() {
  _ygpc_plugin="$1"
  _ygpc_key="$2"
  _yaml_resolve_files

  _ygpc_local="${NEXUS_LOCAL_CONFIG:-$_wly}"
  _ygpc_main="${NEXUS_CONFIG:-$_wy}"

  # 1. Query .local.rnex.yaml first
  if [ -f "$_ygpc_local" ]; then
    _val="$(_yaml_plugin_get_from_file "$_ygpc_local" "$_ygpc_plugin" "$_ygpc_key")"
    if [ -n "$_val" ]; then
      printf '%s' "$_val"
      return 0
    fi
  fi

  # 2. Query rnex.yaml next
  if [ -f "$_ygpc_main" ]; then
    _val="$(_yaml_plugin_get_from_file "$_ygpc_main" "$_ygpc_plugin" "$_ygpc_key")"
    if [ -n "$_val" ]; then
      printf '%s' "$_val"
      return 0
    fi
  fi

  # 3. Fall back to resolved plugin directory plugin.yaml config_defaults
  # Do not recurse if querying "path"
  if [ "$_ygpc_key" != "path" ]; then
    _ygpc_pdir=""
    if command -v plugin_resolve_dir >/dev/null 2>&1; then
      _ygpc_pdir="$(plugin_resolve_dir "$_ygpc_plugin" 2>/dev/null || true)"
    elif command -v find_plugin_dir >/dev/null 2>&1; then
      _ygpc_pdir="$(find_plugin_dir "$_ygpc_plugin" 2>/dev/null || true)"
    fi

    if [ -n "$_ygpc_pdir" ] && [ -f "$_ygpc_pdir/plugin.yaml" ]; then
      # shellcheck disable=SC2016
      _def_val="$(LC_ALL=C _YGPC_K="$_ygpc_key" awk "${_RNEX_YAML_AWK_LEX}"'
        BEGIN { k = ENVIRON["_YGPC_K"]; in_c = 0 }
        {
          cl = strip_comment($0)
          if (cl == "") next
          match(cl, /^[ \t]*/); ind = RLENGTH; tr = substr(cl, ind + 1)
          if (tr == "") next
          if (ind == 0 && !is_seq_line(tr)) {
            cp = find_colon(tr)
            in_c = (cp > 0 && unquote_val(substr(tr, 1, cp - 1)) == "config_defaults") ? 1 : 0
            next
          }
          if (!in_c || is_seq_line(tr)) next
          cp = find_colon(tr)
          if (cp > 0 && unquote_val(substr(tr, 1, cp - 1)) == k) {
            rhs = trim(substr(tr, cp + 1))
            if (substr(rhs, 1, 1) != "{" && substr(rhs, 1, 1) != "[") {
              print unquote_val(rhs)
            }
            exit
          }
        }
      ' "$_ygpc_pdir/plugin.yaml")"
      if [ -n "$_def_val" ]; then
        printf '%s' "$_def_val"
        return 0
      fi
    fi
  fi

  return 1
}

yaml_plugin_get() {
  yaml_get_plugin_config "$1" "$2"
}

# ==============================================================================
# _yaml_parse_plugin_list_from_file
#
# Parse a list-valued plugin configuration setting (plugins.<plugin>.<key>) from
# a single YAML file. Supports both inline flow sequences (e.g. `[a, "b"]`) and
# multi-line YAML block sequences (e.g. `sources:` followed by `- "a"`).
#
# Parsing Algorithm:
# 1. Locate the top-level `plugins:` block.
# 2. Locate `<plugin_name>:` nested under `plugins:`.
# 3. Locate `<key_name>:` nested under `<plugin_name>:`.
# 4. Inline Array Mode:
#    If the remainder of the `<key_name>:` line (after stripping inline `#`
#    comments) matches `[...]`, strip `[` and `]`, split on commas outside
#    quotes, trim leading/trailing whitespace, strip surrounding `"` or `'`,
#    strip leading `./`, and print one non-empty item per line.
# 5. Block Sequence Mode:
#    If the remainder of the `<key_name>:` line is empty, read subsequent lines
#    while their indentation is greater than `<plugin_name>:`'s indentation
#    (or equal to `<key_name>:`'s indentation for `- ` items). For each item
#    starting with `-`, strip `- `, strip inline comments, trim whitespace and
#    surrounding quotes (`"` or `'`), strip leading `./`, and output one item per line.
#    Stop at the next sibling key or lower-indented block.
#
# @param $1 file_path   Path to the YAML configuration file.
# @param $2 plugin_name Name of the target plugin under `plugins:`.
# @param $3 key_name    Name of the property under `<plugin_name>:`.
# @returns Newline-separated list of parsed string items.
# @pure Does not mutate filesystem or global environment.
# ==============================================================================
_yaml_parse_plugin_list_from_file() {
  _yppl_file="$1"
  _yppl_plugin="$2"
  _yppl_key="$3"
  [ -f "$_yppl_file" ] || return 0
  awk -v plugin="$_yppl_plugin" -v key="$_yppl_key" "${_YAML_AWK_LIST_LIB}"'
    # Step 1: Detect top-level plugins: block
    /^plugins:[ \t]*(#.*)?$/ {
      in_plugins = 1
      in_target_plugin = 0
      in_list = 0
      match($0, /^[ \t]*/)
      plugins_indent = RLENGTH
      next
    }

    # If leaving plugins section at same or lesser indentation, exit
    in_plugins && /^[^ \t#]/ {
      if (in_list) exit
      in_plugins = 0
      in_target_plugin = 0
      next
    }

    !in_plugins { next }

    {
      match($0, /^[ \t]*/)
      indent = RLENGTH
      trimmed = substr($0, indent + 1)
    }

    # Step 2: In block list mode, process list items or detect termination
    in_list {
      # Skip empty lines or pure comment lines
      if (trimmed ~ /^([#]|$)/) next

      # Check if indentation has dropped to or below plugin level
      if (indent <= plugin_indent) exit

      # Check if this line is a list item starting with hyphen
      if (trimmed ~ /^-([ \t]|$)/) {
        line = trimmed
        sub(/^-+[ \t]*/, "", line)
        item = clean_item(line)
        if (length(item) > 0) print item
        next
      }

      # If indentation is greater than plugin_indent but does not start with "-",
      # it is a sibling key or non-list line: terminate block list mode
      exit
    }

    # Skip comments and blank lines outside list mode
    trimmed ~ /^([#]|$)/ { next }

    # Step 3: Handle target plugin boundary
    in_target_plugin && (indent <= plugin_indent) {
      in_target_plugin = 0
    }

    # Step 4: Search for target plugin key under plugins:
    !in_target_plugin {
      k = trimmed
      sub(/:.*/, "", k)
      gsub(/^["\047]|["\047]$/, "", k)
      gsub(/[[:space:]]/, "", k)
      if (k == plugin && trimmed ~ /:[ \t]*(#.*)?$/) {
        in_target_plugin = 1
        plugin_indent = indent
      }
      next
    }

    # Step 5: Inside target plugin, look for target key
    in_target_plugin && (indent > plugin_indent) {
      k = trimmed
      sub(/:.*/, "", k)
      gsub(/^["\047]|["\047]$/, "", k)
      gsub(/[[:space:]]/, "", k)
      if (k != key) next

      # Extract value after key:
      val = trimmed
      sub(/^[^:]*:[ \t]*/, "", val)

      # Check for inline flow array: [ ... ]
      if (substr(val, 1, 1) == "[") {
        parse_inline_array(extract_inline_bracket(val))
        exit
      }

      # Strip inline comment and whitespace to check if empty
      v_clean = trim(strip_comment(val))

      if (v_clean == "") {
        # Key line has no inline value -> enter block sequence mode
        in_list = 1
        key_indent = indent
        next
      } else if (v_clean == "null" || v_clean == "~") {
        exit
      } else {
        # Single scalar value on the same line
        item = clean_item(v_clean)
        if (length(item) > 0) print item
        exit
      }
    }
  ' "$_yppl_file"
}

# ==============================================================================
# yaml_get_plugin_list
#
# Query a list-valued plugin configuration setting (plugins.<plugin>.<key>) with
# strict two-level source-of-truth hierarchy and plugin defaults fallback:
#   1. .local.rnex.yaml ($NEXUS_LOCAL_CONFIG or $WORKSPACE_LOCAL_YAML)
#   2. rnex.yaml        ($NEXUS_CONFIG or $WORKSPACE_YAML)
#   3. plugins/<plugin_name>/plugin.yaml (config_defaults.<key>)
#
# Evaluates sources in priority order; an explicitly declared list (including `[]`)
# overrides lower-precedence sources instead of falling back to defaults.
#
# @param $1 plugin_name Target plugin name (e.g. "my-plugin").
# @param $2 key_name    Property key name (e.g. "sources").
# @returns 0 and newline-delimited items if resolved; 1 if unset/not found.
# @pure Read-only configuration query.
# ==============================================================================
yaml_get_plugin_list() {
  _ygpl_plugin="$1"
  _ygpl_key="$2"
  _yaml_resolve_files

  _ygpl_local="${NEXUS_LOCAL_CONFIG:-$_wly}"
  _ygpl_main="${NEXUS_CONFIG:-$_wy}"

  # 1. Query $NEXUS_LOCAL_CONFIG (.local.rnex.yaml) first.
  if [ -f "$_ygpl_local" ] && rnex_yaml_has_path "$_ygpl_local" "plugins" "$_ygpl_plugin" "$_ygpl_key" 2>/dev/null; then
    _ygpl_out="$(_yaml_parse_plugin_list_from_file "$_ygpl_local" "$_ygpl_plugin" "$_ygpl_key")"
    [ -z "$_ygpl_out" ] || printf '%s\n' "$_ygpl_out"
    return 0
  fi

  # 2. Otherwise query $NEXUS_CONFIG (rnex.yaml).
  if [ -f "$_ygpl_main" ] && rnex_yaml_has_path "$_ygpl_main" "plugins" "$_ygpl_plugin" "$_ygpl_key" 2>/dev/null; then
    _ygpl_out="$(_yaml_parse_plugin_list_from_file "$_ygpl_main" "$_ygpl_plugin" "$_ygpl_key")"
    [ -z "$_ygpl_out" ] || printf '%s\n' "$_ygpl_out"
    return 0
  fi

  # 3. Otherwise fall back to resolved plugin.yaml under config_defaults:
  _ygpl_pdir=""
  if command -v plugin_resolve_dir >/dev/null 2>&1; then
    _ygpl_pdir="$(plugin_resolve_dir "$_ygpl_plugin" 2>/dev/null || true)"
  elif command -v find_plugin_dir >/dev/null 2>&1; then
    _ygpl_pdir="$(find_plugin_dir "$_ygpl_plugin" 2>/dev/null || true)"
  fi
  if [ -z "$_ygpl_pdir" ]; then
    for _cand in \
      "${NEXUS_DIR:-${RNEX_ROOT:-.}}/plugins/$_ygpl_plugin" \
      "${RNEX_ROOT:-}/plugins/$_ygpl_plugin" \
      "plugins/$_ygpl_plugin" \
      "${NEXUS_DIR:-${RNEX_ROOT:-.}}/.rnex/plugins/$_ygpl_plugin"; do
      if [ -f "$_cand/plugin.yaml" ]; then
        _ygpl_pdir="$_cand"
        break
      fi
    done
  fi

  if [ -n "$_ygpl_pdir" ] && [ -f "$_ygpl_pdir/plugin.yaml" ]; then
    _ygpl_out="$(_yaml_parse_plugin_default_from_manifest "$_ygpl_pdir/plugin.yaml" "$_ygpl_key")"
    if [ -n "$_ygpl_out" ]; then
      printf '%s\n' "$_ygpl_out"
      return 0
    fi
  fi

  return 1
}

# Get a list-valued plugin setting as newline-separated items.
# Precedence: .local.rnex.yaml > rnex.yaml > plugin.yaml config_defaults.
get_plugin_config_list() {
  yaml_get_plugin_list "$1" "$2" 2>/dev/null || true
}

# Audit a single YAML configuration file for deprecated top-level schema keys and
# malformed YAML hook list syntax that would otherwise be silently skipped.
#
# @param $1 file_path Path to rnex.yaml or .local.rnex.yaml.
# @returns Emits structured findings (<CODE>|<line>|<detail>) on stdout.
# @pure Read-only configuration inspection.
_yaml_audit_config_file() {
  _yacf_f="$1"
  [ -f "$_yacf_f" ] || return 0
  awk '
    /^[ \t]*#/ || /^[ \t]*$/ { next }
    {
      match($0, /^[ \t]*/)
      indent = RLENGTH
      trimmed = substr($0, indent + 1)
    }
    trimmed ~ /^([#]|$)/ { next }

    # Detect deprecated top-level keys removed in current camelCase schema
    indent == 0 && trimmed ~ /^repos_dir:[ \t]*/ {
      printf "LEGACY_REPOS_DIR|%d|repos_dir\n", NR
      in_rnex_hooks = 0; in_plugins = 0; plugin_entry_indent = -1; plugin_setting_indent = -1
      next
    }
    indent == 0 && trimmed ~ /^rnex_hooks:[ \t]*(#.*)?$/ {
      printf "LEGACY_RNEX_HOOKS|%d|%s\n", NR, trimmed
      in_rnex_hooks = 0; in_plugins = 0; plugin_entry_indent = -1; plugin_setting_indent = -1
      next
    }
    indent == 0 && trimmed ~ /^rnex-hooks:[ \t]*(#.*)?$/ {
      printf "LEGACY_RNEX_HOOKS_KEBAB|%d|%s\n", NR, trimmed
      in_rnex_hooks = 0; in_plugins = 0; plugin_entry_indent = -1; plugin_setting_indent = -1
      next
    }
    indent == 0 && trimmed ~ /^git_hooks:[ \t]*/ {
      printf "LEGACY_GIT_HOOKS|%d|%s\n", NR, trimmed
      in_rnex_hooks = 0; in_plugins = 0; plugin_entry_indent = -1; plugin_setting_indent = -1
      next
    }
    indent == 0 && trimmed ~ /^sources:[ \t]*/ {
      printf "LEGACY_ROOT_SOURCES|%d|%s\n", NR, trimmed
      in_rnex_hooks = 0; in_plugins = 0; plugin_entry_indent = -1; plugin_setting_indent = -1
      next
    }

    # Track plugins section generically (plugin-agnostic camelCase setting validation)
    indent == 0 && trimmed ~ /^plugins:[ \t]*(#.*)?$/ {
      in_plugins = 1
      plugins_child_indent = -1
      plugin_entry_indent = -1
      plugin_setting_indent = -1
      in_rnex_hooks = 0
      in_hooks_sub = 0
      next
    }

    # Track rnexHooks section for malformed YAML list items and deprecated stage keys
    indent == 0 && trimmed ~ /^rnexHooks:[ \t]*(#.*)?$/ {
      in_rnex_hooks = 1
      hooks_child_indent = -1
      in_hooks_sub = 0
      in_plugins = 0
      plugin_entry_indent = -1
      plugin_setting_indent = -1
      next
    }
    indent == 0 && trimmed ~ /^[a-zA-Z0-9_.-]+:/ {
      in_rnex_hooks = 0
      in_hooks_sub = 0
      in_plugins = 0
      plugin_entry_indent = -1
      plugin_setting_indent = -1
      next
    }

    in_plugins {
      if (plugins_child_indent < 0) plugins_child_indent = indent
      if (indent == plugins_child_indent && trimmed ~ /^[a-zA-Z0-9_.-]+:[ \t]*(\{\})?[ \t]*(#.*)?$/) {
        plugin_entry_indent = indent
        plugin_setting_indent = -1
        in_hooks_sub = 0
        next
      }
      if (plugin_entry_indent >= 0 && indent > plugin_entry_indent) {
        if (trimmed !~ /^-/ && plugin_setting_indent < 0) {
          plugin_setting_indent = indent
        }
        if (indent == plugin_setting_indent && trimmed !~ /^-/ && trimmed ~ /^[a-zA-Z0-9_.-]+:[ \t]*/) {
          k = trimmed
          sub(/:.*/, "", k)
          if (k ~ /_/) {
            printf "LEGACY_PLUGIN_KEY|%d|%s\n", NR, k
          }
        }
      }
    }

    # Track nested git.hooks or plugins.<p>.hooks sections for malformed list syntax
    trimmed ~ /^hooks:[ \t]*(#.*)?$/ && indent > 0 {
      in_hooks_sub = 1
      hooks_sub_indent = indent
      next
    }
    in_hooks_sub && indent <= hooks_sub_indent {
      in_hooks_sub = 0
    }

    in_rnex_hooks {
      if (trimmed !~ /^-/ && trimmed ~ /^[a-zA-Z0-9_.-]+:[ \t]*/) {
        if (hooks_child_indent < 0) hooks_child_indent = indent
        if (indent == hooks_child_indent) {
          k = trimmed
          sub(/:.*/, "", k)
          if (k ~ /[_-]/) {
            printf "LEGACY_RNEX_HOOK_STAGE|%d|%s\n", NR, k
          }
        }
      }
    }

    in_rnex_hooks || in_hooks_sub {
      # Flag inline sequence syntax immediately attached to hyphen (e.g. -"cmd" instead of - "cmd")
      if (trimmed ~ /^-[^ \t-]/) {
        printf "MALFORMED_HOOK_ITEM|%d|%s\n", NR, trimmed
        next
      }
      if (trimmed ~ /^[a-zA-Z0-9_.-]+:[ \t]*-[^ \t-]/) {
        printf "MALFORMED_HOOK_ITEM|%d|%s\n", NR, trimmed
        next
      }
    }
  ' "$_yacf_f"
}

# Collect plugin-declared `deprecated_top_level_keys` mappings across available plugins.
# Emits `<deprecated_key>|<plugin_name>|<target_path>` lines without hardcoding any plugin in core.
_yaml_collect_plugin_deprecated_keys() {
  _ycpdk_dirs=""
  if command -v list_all_available_plugin_dirs >/dev/null 2>&1; then
    _ycpdk_dirs="$(list_all_available_plugin_dirs 2>/dev/null || true)"
  else
    _ycpdk_pdir="${RNEX_PLUGINS_DIR:-${PLUGINS_DIR:-}}"
    if [ -n "$_ycpdk_pdir" ] && [ -d "$_ycpdk_pdir" ]; then
      for _ycpdk_d in "$_ycpdk_pdir"/*; do
        [ -d "$_ycpdk_d" ] || continue
        _ycpdk_dirs="${_ycpdk_dirs}${_ycpdk_dirs:+
}${_ycpdk_d}"
      done
    fi
  fi
  [ -n "$_ycpdk_dirs" ] || return 0
  while IFS= read -r _ycpdk_dir || [ -n "$_ycpdk_dir" ]; do
    [ -n "$_ycpdk_dir" ] && [ -f "$_ycpdk_dir/plugin.yaml" ] || continue
    _ycpdk_pname="$(basename -- "$_ycpdk_dir")"
    # shellcheck disable=SC2016
    LC_ALL=C _YCPDK_P="$_ycpdk_pname" awk "${_RNEX_YAML_AWK_LEX}"'
      BEGIN { pname = ENVIRON["_YCPDK_P"]; in_dep = 0; dep_ind = -1 }
      {
        cl = strip_comment($0)
        if (cl == "") next
        match(cl, /^[ \t]*/); ind = RLENGTH; tr = substr(cl, ind + 1)
        if (tr == "") next
        if (ind == 0 && !is_seq_line(tr)) {
          cp = find_colon(tr)
          in_dep = (cp > 0 && unquote_val(substr(tr, 1, cp - 1)) == "deprecated_top_level_keys") ? 1 : 0
          dep_ind = -1
          next
        }
        if (!in_dep || is_seq_line(tr)) next
        if (dep_ind == -1) dep_ind = ind
        if (ind == dep_ind) {
          cp = find_colon(tr)
          if (cp > 0) {
            dk = unquote_val(substr(tr, 1, cp - 1))
            dv = unquote_val(substr(tr, cp + 1))
            if (length(dk) > 0 && length(dv) > 0) printf "%s|%s|%s\n", dk, pname, dv
          }
        }
      }
    ' "$_ycpdk_dir/plugin.yaml" 2>/dev/null || true
  done <<EOF_YCPDK
$_ycpdk_dirs
EOF_YCPDK
}

# ==============================================================================
# yaml_check_deprecated_manifest_keys
# ==============================================================================
# Fail-Fast manifest schema audit detecting removed top-level workspace keys
# (`version` and any keys declared via plugin `deprecated_top_level_keys`) in
# `rnex.yaml` and `.local.rnex.yaml`. Emits actionable migration diagnostics and
# returns 1 when any removed key is present.
#
# @returns 0 if no removed top-level keys exist; 1 if any removed key is found.
# @sideEffects Writes non-suppressible migration errors via log_err (stderr).
# ==============================================================================
yaml_check_deprecated_manifest_keys() {
  _yaml_resolve_files
  _ycd_err=0
  _ycd_plugin_map="$(_yaml_collect_plugin_deprecated_keys 2>/dev/null || true)"
  for _ycd_file in "${NEXUS_CONFIG:-$_wy}" "${NEXUS_LOCAL_CONFIG:-$_wly}"; do
    [ -f "$_ycd_file" ] || continue
    _ycd_name="$(basename -- "$_ycd_file")"
    # shellcheck disable=SC2016
    _ycd_hits="$(LC_ALL=C _YCD_PMAP="$_ycd_plugin_map" awk "${_RNEX_YAML_AWK_LEX}"'
      BEGIN {
        n = split(ENVIRON["_YCD_PMAP"], rows, "\n")
        for (i = 1; i <= n; i++) {
          if (rows[i] == "") continue
          split(rows[i], cols, "|")
          if (cols[1] != "") {
            dep_owner[cols[1]] = cols[2]
            dep_target[cols[1]] = cols[3]
          }
        }
      }
      {
        cl = strip_comment($0)
        if (cl == "" || substr(cl, 1, 1) ~ /[ \t]/) next
        cp = find_colon(cl)
        if (cp <= 0) next
        k = unquote_val(substr(cl, 1, cp - 1))
        if (k == "version") {
          printf "%d|%s||\n", NR, k
        } else if (k in dep_target) {
          printf "%d|%s|%s|%s\n", NR, k, dep_owner[k], dep_target[k]
        }
      }
    ' "$_ycd_file" 2>/dev/null || true)"
    [ -n "$_ycd_hits" ] || continue

    while IFS='|' read -r _ycd_line _ycd_key _ycd_owner _ycd_target; do
      [ -n "$_ycd_key" ] || continue
      case "$_ycd_key" in
        version)
          log_err "Removed top-level key 'version:' at ${_ycd_name}:${_ycd_line} — top-level 'version' is no longer used in ${_ycd_name}; please remove it."
          ;;
        *)
          log_err "Removed top-level key '${_ycd_key}:' at ${_ycd_name}:${_ycd_line} — migrate configuration under '${_ycd_target}' (declared by plugin '${_ycd_owner}')."
          ;;
      esac
      _ycd_err=1
    done <<EOF_YCD
$_ycd_hits
EOF_YCD
  done
  return "$_ycd_err"
}

# Validate merged workspace configuration files (rnex.yaml and .local.rnex.yaml)
# against deprecated keys and malformed YAML hook list syntax.
#
# @returns 0 if valid; 1 if any deprecated key or malformed syntax is detected.
# @sideEffects Writes diagnostic errors via log_err (stderr, always visible).
validate_workspace_config() {
  _yaml_resolve_files
  _vwc_err=0
  for _vwc_file in "${NEXUS_CONFIG:-$_wy}" "${NEXUS_LOCAL_CONFIG:-$_wly}"; do
    [ -f "$_vwc_file" ] || continue
    _vwc_name="$(basename "$_vwc_file")"
    _vwc_findings="$(_yaml_audit_config_file "$_vwc_file" 2>/dev/null || true)"
    [ -n "$_vwc_findings" ] || continue

    _vwc_rc_tmp=0
    while IFS='|' read -r _f_code _f_line _f_detail; do
      [ -n "$_f_code" ] || continue
      case "$_f_code" in
        LEGACY_REPOS_DIR)
          log_err "Deprecated configuration key 'repos_dir:' at $_vwc_name:$_f_line — rename it to 'reposDir:'."
          _vwc_rc_tmp=1
          ;;
        LEGACY_RNEX_HOOKS)
          log_err "Deprecated configuration key 'rnex_hooks:' at $_vwc_name:$_f_line — rename it to 'rnexHooks:'."
          _vwc_rc_tmp=1
          ;;
        LEGACY_RNEX_HOOKS_KEBAB)
          log_err "Deprecated configuration key 'rnex-hooks:' at $_vwc_name:$_f_line — rename it to 'rnexHooks:'."
          _vwc_rc_tmp=1
          ;;
        LEGACY_RNEX_HOOK_STAGE)
          _f_camel="$(_yaml_to_camel "$_f_detail")"
          log_err "Deprecated hook event '$_f_detail:' under 'rnexHooks:' at $_vwc_name:$_f_line — rename it to '$_f_camel:'."
          _vwc_rc_tmp=1
          ;;
        LEGACY_PLUGIN_KEY)
          _f_camel="$(_yaml_to_camel "$_f_detail")"
          log_err "Deprecated plugin configuration setting '$_f_detail:' at $_vwc_name:$_f_line — rename it to '$_f_camel:'."
          _vwc_rc_tmp=1
          ;;
        LEGACY_GIT_HOOKS)
          log_err "Deprecated configuration key 'git_hooks:' at $_vwc_name:$_f_line — move Git hooks under 'git: hooks:'."
          _vwc_rc_tmp=1
          ;;
        LEGACY_ROOT_SOURCES)
          log_err "Deprecated top-level key 'sources:' at $_vwc_name:$_f_line — move 'sources:' under the owning plugin section (plugins.<name>.sources)."
          _vwc_rc_tmp=1
          ;;
        MALFORMED_HOOK_ITEM)
          log_err "Malformed YAML hook entry at $_vwc_name:$_f_line ('$_f_detail'): add a space after '-' (e.g. '- \"...\"')."
          _vwc_rc_tmp=1
          ;;
      esac
    done <<EOF_VWC
$_vwc_findings
EOF_VWC
    [ "$_vwc_rc_tmp" -eq 0 ] || _vwc_err=1
  done
  yaml_check_deprecated_manifest_keys || _vwc_err=1
  return "$_vwc_err"
}

# Emit a plugin's config_defaults block from plugin.yaml, re-indented for insertion
# under plugins.<name> in rnex.yaml by shifting indentation +2 spaces and resolving
# workspace {reposDir} placeholders deterministically.
#
# @param $1 plugin_yaml Path to plugin.yaml manifest.
# @param $2 repos_dir   Optional relative repos directory (defaults to configured reposDir).
# @returns Re-indented YAML block lines on stdout.
# @pure Read-only manifest inspection.
plugin_config_default_lines() {
  _pcd_file="$1"
  _pcd_rdir="${2:-}"
  if [ -z "$_pcd_rdir" ] && command -v yaml_get_repos_dir >/dev/null 2>&1; then
    _pcd_rdir="$(yaml_get_repos_dir 2>/dev/null || true)"
  fi
  [ -n "$_pcd_rdir" ] || _pcd_rdir="repos"
  [ -f "$_pcd_file" ] || return 0
  awk -v rdir="$_pcd_rdir" '
    /^config_defaults:[ ]*$/ || /^config_defaults:[ ]*#/ { in_c=1; next }
    in_c && /^[^ #]/ { exit }
    in_c && /^[ ]*#/ { next }
    in_c && /^[ ]*$/ { next }
    in_c {
      line = $0
      gsub(/\{reposDir\}/, rdir, line)
      print "  " line
    }
  ' "$_pcd_file"
}

# Check whether plugins.<plugin>.hooks is explicitly defined in a YAML file.
_yaml_plugin_hooks_defined_in_file() {
  _yphd_f="$1"; _yphd_plugin="$2"
  [ -f "$_yphd_f" ] || return 1
  awk -v plugin="$_yphd_plugin" '
    BEGIN { found = 0 }
    /^plugins:[ \t]*(#.*)?$/ {
      in_plugins = 1
      in_plugin = 0
      match($0, /^[ \t]*/)
      plugins_indent = RLENGTH
      next
    }
    in_plugins && /^[^ \t#]/ { in_plugins = 0; in_plugin = 0; next }
    !in_plugins { next }
    {
      match($0, /^[ \t]*/)
      indent = RLENGTH
      trimmed = substr($0, indent + 1)
    }
    trimmed ~ /^([#]|$)/ { next }
    in_plugin && (indent <= plugin_indent) { in_plugin = 0 }
    !in_plugin {
      k = trimmed
      sub(/:.*/, "", k)
      gsub(/^["\047]|["\047]$/, "", k)
      gsub(/[[:space:]]/, "", k)
      if (k == plugin && trimmed ~ /:[ \t]*(#.*)?$/) {
        in_plugin = 1
        plugin_indent = indent
      }
      next
    }
    in_plugin && (indent > plugin_indent) {
      k = trimmed
      sub(/:.*/, "", k)
      gsub(/^["\047]|["\047]$/, "", k)
      gsub(/[[:space:]]/, "", k)
      if (k == "hooks" && trimmed ~ /:[ \t]*/) {
        found = 1
        exit
      }
    }
    END { exit(found ? 0 : 1) }
  ' "$_yphd_f"
}

# Extract list of hook event names under plugins.<plugin>.hooks from a YAML file.
_yaml_plugin_hooks_list_from_file() {
  _yphl_f="$1"; _yphl_plugin="$2"
  [ -f "$_yphl_f" ] || return 0
  awk -v plugin="$_yphl_plugin" '
    /^plugins:[ \t]*(#.*)?$/ {
      in_plugins = 1
      in_plugin = 0
      in_hooks = 0
      next
    }
    in_plugins && /^[^ \t#]/ { in_plugins = 0; in_plugin = 0; in_hooks = 0; next }
    !in_plugins { next }
    {
      match($0, /^[ \t]*/)
      indent = RLENGTH
      trimmed = substr($0, indent + 1)
    }
    trimmed ~ /^([#]|$)/ { next }
    in_hooks && (indent <= hooks_indent) { in_hooks = 0 }
    in_plugin && (indent <= plugin_indent) { in_plugin = 0; in_hooks = 0 }
    !in_plugin {
      k = trimmed
      sub(/:.*/, "", k)
      gsub(/^["\047]|["\047]$/, "", k)
      gsub(/[[:space:]]/, "", k)
      if (k == plugin && trimmed ~ /:[ \t]*(#.*)?$/) {
        in_plugin = 1
        plugin_indent = indent
      }
      next
    }
    in_plugin && !in_hooks && (indent > plugin_indent) {
      k = trimmed
      sub(/:.*/, "", k)
      gsub(/^["\047]|["\047]$/, "", k)
      gsub(/[[:space:]]/, "", k)
      if (k == "hooks" && trimmed ~ /:[ \t]*(#.*)?$/) {
        in_hooks = 1
        hooks_indent = indent
        hook_item_indent = -1
      }
      next
    }
    in_hooks && (indent > hooks_indent) {
      if (trimmed ~ /^-([ \t]|$)/) next
      if (hook_item_indent == -1 || indent <= hook_item_indent) {
        hook_item_indent = indent
        k = trimmed
        sub(/:.*/, "", k)
        gsub(/^["\047]|["\047]$/, "", k)
        gsub(/[[:space:]]/, "", k)
        if (length(k) > 0) print k
      }
    }
  ' "$_yphl_f" | awk '!seen[$0]++'
}

# Extract command list for plugins.<plugin>.hooks.<event> from a YAML file.
_yaml_plugin_hook_commands_from_file() {
  _yphc_f="$1"; _yphc_plugin="$2"; _yphc_event="$3"
  [ -f "$_yphc_f" ] || return 0
  # shellcheck disable=SC2016
  LC_ALL=C awk -v plugin="$_yphc_plugin" -v target_event="$_yphc_event" "${_YAML_AWK_UNQUOTE}"'
    /^plugins:[ \t]*(#.*)?$/ {
      in_plugins = 1
      in_plugin = 0
      in_hooks = 0
      in_cmds = 0
      next
    }
    in_plugins && /^[^ \t#]/ { in_plugins = 0; in_plugin = 0; in_hooks = 0; in_cmds = 0; next }
    !in_plugins { next }
    {
      cl = strip_comment($0)
      if (cl == "") next
      match(cl, /^[ \t]*/)
      indent = RLENGTH
      trimmed = substr(cl, indent + 1)
    }
    trimmed == "" { next }
    in_cmds {
      if (indent > event_indent || (indent == event_indent && is_seq_line(trimmed))) {
        if (is_seq_line(trimmed)) {
          item = unquote(substr(trimmed, 2))
          if (length(item) > 0) print item
        }
        next
      }
      in_cmds = 0
    }
    in_hooks && (indent <= hooks_indent) { in_hooks = 0 }
    in_plugin && (indent <= plugin_indent) { in_plugin = 0; in_hooks = 0 }
    !in_plugin {
      cp = find_colon(trimmed)
      if (cp > 0 && unquote_val(substr(trimmed, 1, cp - 1)) == plugin && trim(substr(trimmed, cp + 1)) == "") {
        in_plugin = 1
        plugin_indent = indent
      }
      next
    }
    in_plugin && !in_hooks && (indent > plugin_indent) {
      cp = find_colon(trimmed)
      if (cp > 0 && unquote_val(substr(trimmed, 1, cp - 1)) == "hooks" && trim(substr(trimmed, cp + 1)) == "") {
        in_hooks = 1
        hooks_indent = indent
      }
      next
    }
    in_hooks && (indent > hooks_indent) {
      cp = find_colon(trimmed)
      if (cp > 0) {
        k = unquote_val(substr(trimmed, 1, cp - 1))
        if (k == target_event || tolower(k) == tolower(target_event)) {
          event_indent = indent
          val = trim(substr(trimmed, cp + 1))
          if (val == "") {
            in_cmds = 1
            next
          }
          if (substr(val, 1, 1) == "[") {
            parse_inline_array_raw(extract_inline_bracket(val))
            next
          }
          item = unquote(val)
          if (length(item) > 0 && item != "false" && item != "none" && item != "off" && item != "0" && item != "{}") print item
          next
        }
      }
    }
  ' "$_yphc_f"
}

# Resolve the winning workspace config file (.local.rnex.yaml > rnex.yaml) that
# explicitly defines active hooks for plugins.<plugin>.hooks.
# @param $1 Workspace root path (or empty for ambient globals).
# @param $2 Plugin identifier name.
# @returns Winning YAML file path on stdout and 0 if active; returns 1 if absent/disabled.
# @pure
_yaml_resolve_active_plugin_hooks_file() {
  _yraph_arg1="${1:-}"
  _yraph_ws="${_yraph_arg1:-${NEXUS_DIR:-${RNEX_ROOT:-.}}}"
  _yraph_plugin="${2:-}"
  [ -n "$_yraph_plugin" ] || return 1

  if [ -n "$_yraph_arg1" ]; then
    _yraph_wly="$_yraph_ws/${RNEX_LOCAL_CONFIG_FILE:-.local.rnex.yaml}"
    _yraph_wy="$_yraph_ws/${RNEX_CONFIG_FILE:-rnex.yaml}"
  else
    _yraph_wly="${WORKSPACE_LOCAL_YAML:-$_yraph_ws/${RNEX_LOCAL_CONFIG_FILE:-.local.rnex.yaml}}"
    _yraph_wy="${WORKSPACE_YAML:-$_yraph_ws/${RNEX_CONFIG_FILE:-rnex.yaml}}"
  fi

  for _yraph_cand in "$_yraph_wly" "$_yraph_wy"; do
    if [ -f "$_yraph_cand" ] && _yaml_plugin_hooks_defined_in_file "$_yraph_cand" "$_yraph_plugin"; then
      _scalar_h="$(_yaml_plugin_get_from_file "$_yraph_cand" "$_yraph_plugin" "hooks")"
      case "$_scalar_h" in
        false|off|none|0|"{}"|"[]") return 1 ;;
      esac
      printf '%s' "$_yraph_cand"
      return 0
    fi
  done
  return 1
}

# ==============================================================================
# rnex_yaml_get_plugin_hook_events
#
# Summary:
#   Extracts list of hook event names declared strictly under
#   plugins.<plugin_name>.hooks from rnex.yaml or .local.rnex.yaml.
#   Adheres to strict opt-in execution: NEVER merges or falls back to
#   plugin.yaml manifest defaults.
# ==============================================================================
rnex_yaml_get_plugin_hook_events() {
  _rygpe_plugin="${2:-}"
  [ -n "$_rygpe_plugin" ] || return 0
  _rygpe_file="$(_yaml_resolve_active_plugin_hooks_file "${1:-}" "$_rygpe_plugin")" || return 0
  _yaml_plugin_hooks_list_from_file "$_rygpe_file" "$_rygpe_plugin"
}

# Backward compatibility alias for rnex_yaml_get_plugin_hook_events
yaml_list_plugin_hooks() {
  rnex_yaml_get_plugin_hook_events "${NEXUS_DIR:-${RNEX_ROOT:-.}}" "$1"
}

# ==============================================================================
# rnex_yaml_get_plugin_hook_commands
#
# Summary:
#   Extracts command list for plugins.<plugin_name>.hooks.<event_name> strictly
#   from rnex.yaml or .local.rnex.yaml.
#   Adheres to strict opt-in execution: NEVER merges or falls back to
#   plugin.yaml manifest defaults.
# ==============================================================================
rnex_yaml_get_plugin_hook_commands() {
  _rygpc_plugin="${2:-}"
  _rygpc_event="${3:-}"
  [ -n "$_rygpc_plugin" ] && [ -n "$_rygpc_event" ] || return 0
  _rygpc_file="$(_yaml_resolve_active_plugin_hooks_file "${1:-}" "$_rygpc_plugin")" || return 0
  _yaml_plugin_hook_commands_from_file "$_rygpc_file" "$_rygpc_plugin" "$_rygpc_event"
}

# Backward compatibility alias for rnex_yaml_get_plugin_hook_commands
yaml_get_plugin_hook_commands() {
  _ygphc_p="$1"; _ygphc_ev="$2"
  rnex_yaml_get_plugin_hook_commands "${NEXUS_DIR:-${RNEX_ROOT:-.}}" "$_ygphc_p" "$_ygphc_ev"
}

yaml_has_plugin() {
  yaml_list_plugins | grep -Fxq -- "$1" 2>/dev/null
}

yaml_plugin_enabled() {
  _plugin="$1"
  yaml_has_plugin "$_plugin" || return 1
  is_enabled_val "$(yaml_plugin_get "$_plugin" "enabled")"
}

provider_plugin_enabled() {
  yaml_plugin_enabled "$1"
}

provider_option_enabled() {
  _p="$1"; _opt="$2"
  provider_plugin_enabled "$_p" || return 1
  is_enabled_val "$(yaml_plugin_get "$_p" "$_opt")"
}

_yaml_plugin_set_in_file() {
  _yaml_section_set "$1" "plugins" "$2" "$3" "$4"
}

_yaml_plugin_set_local_locked() {
  _ensure_local_yaml_file_unlocked "plugins" || return 1
  _yaml_section_set_unlocked "$WORKSPACE_LOCAL_YAML" "plugins" "$1" "$2" "$3"
}

yaml_plugin_set_local() {
  _yaml_with_lock "$WORKSPACE_LOCAL_YAML" _yaml_plugin_set_local_locked "$1" "$2" "$3"
}

_yaml_enable_plugin_unlocked() {
  _name="$1"
  _target_file="${2:-$WORKSPACE_YAML}"
  _target_dir="$(dirname -- "$_target_file")"
  if ! _yaml_list_plugins_from_file "$_target_file" | grep -Fxq -- "$_name" 2>/dev/null; then
    _pdir=""
    if command -v find_plugin_dir >/dev/null 2>&1; then
      _pdir="$(find_plugin_dir "$_name" 2>/dev/null || true)"
    fi
    _cfg_lines=""
    if [ -n "$_pdir" ] && [ -f "$_pdir/plugin.yaml" ]; then
      _cfg_lines="$(plugin_config_default_lines "$_pdir/plugin.yaml")"
    fi

    _name_fmt="$(_yaml_format_scalar "$_name")"
    _tmp="$(rnex_mktemp_in "$_target_dir" ".rnex_yaml")" || return 1
    if [ ! -s "$_target_file" ]; then
      if [ -n "$_cfg_lines" ]; then
        printf 'plugins:\n  %s:\n%s\n' "$_name_fmt" "$_cfg_lines" > "$_tmp"
      else
        printf 'plugins:\n  %s: {}\n' "$_name_fmt" > "$_tmp"
      fi
      rnex_atomic_write_file "$_target_file" "$_tmp"
      return $?
    fi

    _cfg_tmp=""
    if [ -n "$_cfg_lines" ]; then
      _cfg_tmp="$(rnex_mktemp_in "$_target_dir" ".rnex_cfg")" || { rm -f "$_tmp"; return 1; }
      printf '%s\n' "$_cfg_lines" > "$_cfg_tmp"
    fi
    # shellcheck disable=SC2016
    if LC_ALL=C _YEP_NAME="$_name_fmt" _YEP_CFG="$_cfg_tmp" awk "${_RNEX_YAML_AWK_LEX}"'
      BEGIN { name = ENVIRON["_YEP_NAME"]; cfg_file = ENVIRON["_YEP_CFG"]; added = 0 }
      !added {
        cl = strip_comment($0)
        if (cl != "" && substr(cl, 1, 1) !~ /[ \t]/) {
          cp = find_colon(cl)
          if (cp > 0 && unquote_val(substr(cl, 1, cp - 1)) == "plugins") {
            pv = tolower(trim(substr(cl, cp + 1)))
            if (pv == "" || pv == "{}" || pv == "[]" || pv == "null" || pv == "~") {
              print "plugins:"
              if (cfg_file != "") {
                printf "  %s:\n", name
                while ((getline line < cfg_file) > 0) print line
                close(cfg_file)
              } else {
                printf "  %s: {}\n", name
              }
              added = 1
              next
            }
          }
        }
      }
      { print }
      END {
        if (!added) {
          printf "\nplugins:\n"
          if (cfg_file != "") {
            printf "  %s:\n", name
            while ((getline line < cfg_file) > 0) print line
            close(cfg_file)
          } else {
            printf "  %s: {}\n", name
          }
        }
      }
    ' "$_target_file" > "$_tmp"; then
      [ -n "$_cfg_tmp" ] && rm -f "$_cfg_tmp"
      rnex_atomic_write_file "$_target_file" "$_tmp"
      return $?
    fi
    [ -n "$_cfg_tmp" ] && rm -f "$_cfg_tmp"
    rm -f "$_tmp"
    return 1
  elif [ -f "$_target_file" ]; then
    _yaml_section_set_unlocked "$_target_file" "plugins" "$_name" "enabled" "true"
  fi
}

yaml_enable_plugin() {
  _yaml_with_lock "${2:-$WORKSPACE_YAML}" _yaml_enable_plugin_unlocked "$1" "${2:-$WORKSPACE_YAML}"
}

_yaml_disable_plugin_in_file() {
  _yaml_section_remove "$1" "plugins" "$2"
}

yaml_disable_plugin() {
  _name="$1"
  _yaml_with_lock "$WORKSPACE_YAML" _yaml_disable_plugin_in_file "$WORKSPACE_YAML" "$_name" || return 1
  _yaml_with_lock "$WORKSPACE_LOCAL_YAML" _yaml_disable_plugin_in_file "$WORKSPACE_LOCAL_YAML" "$_name"
}

# ---- Repository Configuration Operations -----------------------------------

# Parse list of repos from a single config file
_yaml_list_repos_from_file() {
  _yaml_section_keys "$1" "repos"
}

# Parse list of repos merged from repo and local configs (order preserved, deduplicated)
yaml_list_repos() {
  _yaml_resolve_files
  {
    _yaml_list_repos_from_file "$_wy"
    _yaml_list_repos_from_file "$_wly"
  } | awk '!seen[$0]++'
}

# Get a field value for a repo from a specific config file
_yaml_get_from_file() {
  _yaml_section_get "$1" "repos" "$2" "$3"
}

# Get field value (local config overrides repo config)
yaml_get() {
  _repo="$1"; _field="$2"
  _yaml_resolve_files
  _val="$(_yaml_get_from_file "$_wly" "$_repo" "$_field")"
  if [ -n "$_val" ]; then
    printf '%s' "$_val"
    return 0
  fi
  _yaml_get_from_file "$_wy" "$_repo" "$_field"
}

yaml_has_repo() {
  yaml_list_repos | grep -Fxq -- "$1" 2>/dev/null
}

# Check if a repo is enabled: default is true unless explicitly set to false/no/0/disabled
yaml_repo_enabled() {
  is_enabled_val "$(yaml_get "$1" "enabled")"
}

# Check if a repo is readonly: default is false unless explicitly set to true/yes/1
yaml_repo_readonly() {
  is_truthy "$(yaml_get "$1" "readonly")"
}

# Get configured target branch for a repo (from .local.rnex.yaml or rnex.yaml)
yaml_get_repo_branch() {
  yaml_get "$1" "branch"
}

# ---- Deterministic Merged-Config Queries -----------------------------------
# Precedence: .local.rnex.yaml > rnex.yaml > defaults. Output ordering is
# byte-wise (LC_ALL=C) so results are identical across BSD/GNU platforms.

# List all repository keys from both config files, deduplicated and sorted.
yaml_list_all_repos_sorted() {
  yaml_list_repos | LC_ALL=C sort -u
}

# Resolve repos.<repo>.<field> (local > project), falling back to <default>.
yaml_get_merged_repo_field() {
  _ygmr_val="$(yaml_get "$1" "$2")"
  [ -n "$_ygmr_val" ] || _ygmr_val="${3:-}"
  printf '%s' "$_ygmr_val"
}

# ==============================================================================
# _yaml_parse_plugin_default_from_manifest
#
# Extract a list or scalar default setting under `config_defaults.<key>` from a
# plugin manifest file (`plugin.yaml`). Supports both inline flow sequences
# (`[a, "b"]`) and multi-line block sequences (`- "a"`).
#
# @param $1 manifest_file Path to plugin.yaml manifest.
# @param $2 key_name      Target property key under `config_defaults:`.
# @returns Newline-separated list of items.
# @pure Does not mutate filesystem or global environment.
# ==============================================================================
_yaml_parse_plugin_default_from_manifest() {
  _ypdm_f="$1"
  _ypdm_key="$2"
  [ -f "$_ypdm_f" ] || return 0
  awk -v key="$_ypdm_key" "${_YAML_AWK_LIST_LIB}"'
    /^config_defaults:[ \t]*(#.*)?$/ { in_defaults = 1; next }
    in_defaults && /^[^ \t#]/ { exit }
    !in_defaults { next }

    in_list {
      match($0, /^[ \t]*/)
      indent = RLENGTH
      trimmed = substr($0, indent + 1)
      if (trimmed ~ /^([#]|$)/) next
      if (trimmed ~ /^-([ \t]|$)/) {
        line = trimmed
        sub(/^-+[ \t]*/, "", line)
        item = clean_item(line)
        if (length(item) > 0) print item
        next
      }
      exit
    }

    {
      match($0, /^[ \t]*/)
      indent = RLENGTH
      trimmed = substr($0, indent + 1)
      if (trimmed ~ /^([#]|$)/) next

      k = trimmed
      sub(/:.*/, "", k)
      gsub(/^["\047]|["\047]$/, "", k)
      gsub(/[[:space:]]/, "", k)
      if (k != key) next

      val = trimmed
      sub(/^[^:]*:[ \t]*/, "", val)

      if (substr(val, 1, 1) == "[") {
        parse_inline_array(extract_inline_bracket(val))
        exit
      }

      v_clean = trim(strip_comment(val))

      if (v_clean == "") {
        in_list = 1
        next
      } else if (v_clean == "null" || v_clean == "~") {
        exit
      } else {
        item = clean_item(v_clean)
        if (length(item) > 0) print item
        exit
      }
    }
  ' "$_ypdm_f"
}

# Add a new repository entry under 'repos:' in the main workspace configuration (rnex.yaml).
_yaml_add_repo_unlocked() {
  _name="$1"; _url="$2"; _enabled="${3:-true}"; _readonly="${4:-false}"; _branch="${5:-}"
  if command -v rnex_validate_safe_identifier >/dev/null 2>&1; then
    rnex_validate_safe_identifier "$_name" || { log_err "Invalid repository name '$_name' (path traversal, separators, and leading '-' are disallowed)"; return 1; }
  else
    case "$_name" in
      ''|.|..|*..*|-*|*[!a-zA-Z0-9._-]*)
        log_err "Invalid repository name '$_name' (path traversal, separators, and leading '-' are disallowed)"
        return 1
        ;;
    esac
  fi
  _yaml_validate_scalar "$_url" || { log_err "Unsafe newline in repository URL"; return 1; }
  _yaml_validate_scalar "$_branch" || { log_err "Unsafe newline in repository branch"; return 1; }
  _name_fmt="$(_yaml_format_scalar "$_name")"
  _url_fmt="$(_yaml_format_scalar "$_url")"
  _branch_fmt=""
  [ -n "$_branch" ] && _branch_fmt="$(_yaml_format_scalar "$_branch")"

  _tmp="$(rnex_mktemp_in "$(dirname -- "$WORKSPACE_YAML")" ".rnex_yaml")" || return 1
  if [ ! -s "$WORKSPACE_YAML" ]; then
    {
      printf 'repos:\n  %s:\n    url: %s\n' "$_name_fmt" "$_url_fmt"
      [ "$_enabled" = "false" ] && printf '    enabled: false\n'
      [ "$_readonly" = "true" ] && printf '    readonly: true\n'
      [ -n "$_branch_fmt" ] && printf '    branch: %s\n' "$_branch_fmt"
    } > "$_tmp" && rnex_atomic_write_file "$WORKSPACE_YAML" "$_tmp"
    return $?
  fi

  # shellcheck disable=SC2016
  if LC_ALL=C _YAR_NAME="$_name_fmt" _YAR_URL="$_url_fmt" _YAR_EN="$_enabled" _YAR_RO="$_readonly" _YAR_BR="$_branch_fmt" \
    awk "${_RNEX_YAML_AWK_LEX}"'
    BEGIN {
      name = ENVIRON["_YAR_NAME"]
      url = ENVIRON["_YAR_URL"]
      en = ENVIRON["_YAR_EN"]
      ro = ENVIRON["_YAR_RO"]
      br = ENVIRON["_YAR_BR"]
      added = 0
    }
    function print_entry() {
      printf "  %s:\n    url: %s\n", name, url
      if (en == "false") printf "    enabled: false\n"
      if (ro == "true") printf "    readonly: true\n"
      if (br != "") printf "    branch: %s\n", br
    }
    !added {
      cl = strip_comment($0)
      if (cl != "" && substr(cl, 1, 1) !~ /[ \t]/) {
        cp = find_colon(cl)
        if (cp > 0 && unquote_val(substr(cl, 1, cp - 1)) == "repos") {
          pv = tolower(trim(substr(cl, cp + 1)))
          if (pv == "" || pv == "{}" || pv == "[]" || pv == "null" || pv == "~") {
            print "repos:"
            print_entry()
            added = 1
            next
          }
        }
      }
    }
    { print }
    END {
      if (!added) {
        printf "\nrepos:\n"
        print_entry()
      }
    }
  ' "$WORKSPACE_YAML" > "$_tmp"; then
    rnex_atomic_write_file "$WORKSPACE_YAML" "$_tmp"
    return $?
  fi
  rm -f "$_tmp"
  return 1
}

yaml_add_repo() {
  _yaml_with_lock "$WORKSPACE_YAML" _yaml_add_repo_unlocked "$@"
}

_yaml_remove_repo_from_file() {
  _yaml_section_remove "$1" "repos" "$2"
}

# Remove a repository entry from both rnex.yaml and .local.rnex.yaml.
yaml_remove_repo() {
  _name="$1"
  _yaml_with_lock "$WORKSPACE_YAML" _yaml_remove_repo_from_file "$WORKSPACE_YAML" "$_name" || return 1
  _yaml_with_lock "$WORKSPACE_LOCAL_YAML" _yaml_remove_repo_from_file "$WORKSPACE_LOCAL_YAML" "$_name"
}

_yaml_set_in_file() {
  _yaml_section_set "$1" "repos" "$2" "$3" "$4"
}

# Set a field value for a repo in team config (rnex.yaml).
yaml_set() {
  _yaml_set_in_file "$WORKSPACE_YAML" "$1" "$2" "$3"
}

_yaml_set_local_locked() {
  _ensure_local_yaml_file_unlocked "repos" || return 1
  _yaml_section_set_unlocked "$WORKSPACE_LOCAL_YAML" "repos" "$1" "$2" "$3"
}

# Set a field value for a repo in local machine config (.local.rnex.yaml).
yaml_set_local() {
  _yaml_with_lock "$WORKSPACE_LOCAL_YAML" _yaml_set_local_locked "$1" "$2" "$3"
}

# ---- Top-Level Key Setters -------------------------------------------------

# Set or insert a top-level scalar property in a specific YAML file atomically.
# Updates ONLY the first matching column-0 key in-place; if absent, inserts it
# after any YAML document start marker ('---') and leading header comments.
# Avoids rewriting the file when bytes are unchanged.
#
# @param $1 file   Target YAML file path.
# @param $2 key    Top-level property key name (alphanumeric, '_', '.', '-').
# @param $3 value  Single-line scalar value string.
# @returns 0 on success; 1 if file missing/unwritable or arguments invalid.
# @sideEffects Atomically updates target YAML file in-dir while preserving permissions.
_yaml_set_top_level_in_file_unlocked() {
  _file="$1"; _key="$2"; _val="$3"
  [ -f "$_file" ] && [ -w "$_file" ] || return 1

  # Reject unsafe key names (regex/awk metacharacters) or multi-line values
  case "$_key" in
    ""|*[!a-zA-Z0-9_.-]*) return 1 ;;
  esac
  case "$_val" in
    *"
"*) return 1 ;;
  esac

  _tmp="$(rnex_mktemp_in "$(dirname -- "$_file")" ".rnex_yaml")" || return 1
  _yst_ok=0
  if awk -v pat="^${_key}[ \t]*:" 'BEGIN { f = 0 } $0 ~ pat { f = 1; exit } END { exit !f }' "$_file" 2>/dev/null; then
    if _YST_VAL="$_val" awk -v key="$_key" '
      BEGIN { val = ENVIRON["_YST_VAL"]; updated = 0 }
      !updated && $0 ~ ("^" key "[ \t]*:") {
        print key ": " val
        updated = 1
        next
      }
      { print }
    ' "$_file" > "$_tmp"; then
      _yst_ok=1
    fi
  else
    if _YST_VAL="$_val" awk -v key="$_key" '
      BEGIN { val = ENVIRON["_YST_VAL"]; inserted = 0 }
      !inserted && $0 !~ /^[ \t]*(#.*)?$/ && $0 !~ /^---([ \t]*#.*)?$/ {
        print key ": " val
        print ""
        inserted = 1
      }
      { print }
      END {
        if (!inserted) {
          print key ": " val
        }
      }
    ' "$_file" > "$_tmp"; then
      _yst_ok=1
    fi
  fi

  if [ "$_yst_ok" -eq 1 ]; then
    if ! cmp -s "$_file" "$_tmp"; then
      rnex_atomic_write_file "$_file" "$_tmp"
      return $?
    else
      rm -f "$_tmp"
    fi
    return 0
  fi

  rm -f "$_tmp"
  return 1
}

_yaml_set_top_level_in_file() {
  _yaml_with_lock "$1" _yaml_set_top_level_in_file_unlocked "$@"
}

# Set or insert a top-level scalar property in team workspace config (rnex.yaml).
# @param $1 key    Top-level scalar key name.
# @param $2 value  Single-line scalar value string.
# @returns 0 on success; non-zero on failure.
yaml_set_top_level() {
  _yaml_resolve_files
  _yaml_set_top_level_in_file "${WORKSPACE_YAML:-$_wy}" "$1" "$2"
}

# ==============================================================================
# Generic Nested YAML Path Query & Pure POSIX YAML-to-JSON Serializer
# Architectural Layer: Configuration Contract & Serialization Module
# Pattern: Pure Query Facade + AST Pretty-Printer (POSIX /bin/sh + POSIX awk)
# Responsibility:
#   Provide plugin-agnostic lexical helpers, nested key/path extraction, and
#   pure POSIX YAML-to-JSON serialization consumed by lib/sdk.sh and plugins.
# ==============================================================================

# Shared nested key query/extraction engine for rnex_yaml_has_nested_key ("has")
# and rnex_yaml_extract_nested_block ("extract"). Matches direct children of
# top-level <parent_key> (block or inline `{...}` form) while ignoring grandchildren.
# @param $1 mode ("has"|"extract"), $2 file, $3 parent_key, $4 child_key
# @returns 0 if declared; 1 otherwise.
# @pure
_rnex_yaml_nested() {
  [ $# -ge 4 ] && [ -f "$2" ] && [ -n "$3" ] && [ -n "$4" ] || return 1
  # shellcheck disable=SC2016
  LC_ALL=C _RYN_MODE="$1" _RYN_PARENT="$3" _RYN_CHILD="$4" \
    awk "${_RNEX_YAML_AWK_LEX}"'
    function scan_inline_parent(s,    len, i, c, sq, dq, d, st, seg, cp, rk, rv) {
      s = trim(s); len = length(s)
      if (len < 2 || substr(s, 1, 1) != "{" || substr(s, len, 1) != "}") return 0
      s = substr(s, 2, len - 2); len = length(s)
      sq = 0; dq = 0; d = 0; st = 1
      for (i = 1; i <= len + 1; i++) {
        c = (i <= len) ? substr(s, i, 1) : ","
        if (i <= len) {
          if (sq) { if (c == "\047") { if (substr(s, i + 1, 1) == "\047") i++; else sq = 0 } continue }
          if (dq) { if (c == "\\") i++; else if (c == "\"") dq = 0; continue }
          if (c == "\047") { sq = 1; continue }
          if (c == "\"") { dq = 1; continue }
          if (c == "{" || c == "[") { d++; continue }
          if (c == "}" || c == "]") { d--; continue }
        }
        if (c == "," && d == 0) {
          seg = trim(substr(s, st, i - st)); st = i + 1
          cp = find_colon(seg)
          if (cp > 0 && unquote_val(substr(seg, 1, cp - 1)) == CHILD) {
            rv = trim(substr(seg, cp + 1))
            if (MODE == "extract" && rv != "") print rv
            return 1
          }
        }
      }
      return 0
    }
    BEGIN {
      MODE = ENVIRON["_RYN_MODE"]; PARENT = ENVIRON["_RYN_PARENT"]; CHILD = ENVIRON["_RYN_CHILD"]
      found = 0; in_p = 0; child_col = -1; in_c = 0; c_ind = -1; c_inline = 0
    }
    {
      cl = strip_comment($0)
      if (cl == "") next
      match(cl, /^[ \t]*/); ind = RLENGTH; ws = substr(cl, 1, ind); tr = substr(cl, ind + 1)
      if (tr == "") next

      if (in_c) {
        if (ind == 0 && (tr == "---" || tr == "...")) exit 0
        if (ws ~ /\t/ || ind > c_ind || (!c_inline && ind == c_ind && is_seq_line(tr))) {
          print cl; next
        }
        exit 0
      }

      if (ind == 0 && (tr == "---" || tr == "...")) { in_p = 0; next }

      if (in_p) {
        if (ind == 0) {
          in_p = 0
        } else {
          if (child_col == -1) child_col = ind
          if (ind == child_col) {
            cp = find_colon(tr)
            if (cp > 0 && unquote_val(substr(tr, 1, cp - 1)) == CHILD) {
              found = 1
              if (MODE == "has") exit 0
              in_c = 1; c_ind = ind
              cv = trim(substr(tr, cp + 1))
              if (cv != "") { c_inline = 1; print cv } else c_inline = 0
            }
          }
          next
        }
      }

      if (ind == 0) {
        cp = find_colon(tr)
        if (cp > 0 && unquote_val(substr(tr, 1, cp - 1)) == PARENT) {
          pv = trim(substr(tr, cp + 1))
          if (pv == "") { in_p = 1; child_col = -1 }
          else if (substr(pv, 1, 1) == "{" && scan_inline_parent(pv)) { found = 1; exit 0 }
        }
      }
    }
    END { exit (found ? 0 : 1) }
  ' "$2"
}

# Check whether <child_key> is explicitly declared under top-level <parent_key>.
# @param $1 file, $2 parent_key, $3 child_key
# @returns 0 if declared (including `{}`), 1 if absent or file missing.
# @pure
rnex_yaml_has_nested_key() {
  _rnex_yaml_nested "has" "${1:-}" "${2:-}" "${3:-}"
}

# Extract raw indented YAML subtree (or inline value) under <parent_key>.<child_key>.
# @param $1 file, $2 parent_key, $3 child_key
# @returns Extracted YAML lines on stdout (exit 0), or exit 1 if absent.
# @pure
rnex_yaml_extract_nested_block() {
  _rnex_yaml_nested "extract" "${1:-}" "${2:-}" "${3:-}"
}

# ==============================================================================
# Multi-Level YAML Path Query Engine (Arbitrary Nesting Depth)
# Architectural Layer: Configuration Parser Layer (Plugin-Agnostic Contract)
# Responsibility:
#   Query key presence ("has"), extract raw YAML subtrees ("extract"), and
#   validate mapping containers ("is_map") or scalar values across N-level YAML
#   paths (e.g., plugins.<plugin>.<section>.<subsection>...) in pure POSIX awk.
# ==============================================================================

# Internal engine for rnex_yaml_has_path, rnex_yaml_extract_path_block,
# rnex_yaml_is_path_mapping, and rnex_yaml_is_path_sequence. Supports block
# mappings/sequences and inline `{...}`/`[...]` flow structures at any depth
# without cross-branch or grandchild key shadowing.
# @param $1 mode ("has"|"extract"|"is_map"|"is_seq")
# @param $2 file_path
# @param $3... Path segments <key1> [<key2> ...]
# @returns 0 if matched (and valid for mode); 1 if absent; 2 if type mismatch ("is_map"|"is_seq").
# @pure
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
    if [ "$_ryp_cnt" -eq 1 ]; then
      _ryp_joined="$_ryp_seg"
    else
      _ryp_joined="${_ryp_joined}${_ryp_sep}${_ryp_seg}"
    fi
  done

  # shellcheck disable=SC2016
  LC_ALL=C _RYP_MODE="$_ryp_mode" _RYP_PATH="$_ryp_joined" \
    awk "${_RNEX_YAML_AWK_LEX}"'
    function scan_inline_path(s, idx,    len, i, c, sq, dq, d, st, seg, cp, rv) {
      s = trim(s); len = length(s)
      if (len < 2 || substr(s, 1, 1) != "{" || substr(s, len, 1) != "}") return 0
      s = substr(s, 2, len - 2); len = length(s)
      sq = 0; dq = 0; d = 0; st = 1
      for (i = 1; i <= len + 1; i++) {
        c = (i <= len) ? substr(s, i, 1) : ","
        if (i <= len) {
          if (sq) { if (c == "\047") { if (substr(s, i + 1, 1) == "\047") i++; else sq = 0 } continue }
          if (dq) { if (c == "\\") i++; else if (c == "\"") dq = 0; continue }
          if (c == "\047") { sq = 1; continue }
          if (c == "\"") { dq = 1; continue }
          if (c == "{" || c == "[") { d++; continue }
          if (c == "}" || c == "]") { d--; continue }
        }
        if (c == "," && d == 0) {
          seg = trim(substr(s, st, i - st)); st = i + 1
          if (seg == "") continue
          cp = find_colon(seg)
          if (cp > 0 && unquote_val(substr(seg, 1, cp - 1)) == P[idx]) {
            rv = trim(substr(seg, cp + 1))
            if (idx == DEPTH) {
              found = 1
              if (MODE == "has") exit 0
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
      }
      return 0
    }

    BEGIN {
      MODE = ENVIRON["_RYP_MODE"]
      DEPTH = split(ENVIRON["_RYP_PATH"], P, "\034")
      found = 0; bad_type = 0; cur_d = 0; in_ext = 0; ext_ind = -1
    }
    {
      cl = strip_comment($0)
      if (cl == "") next
      match(cl, /^[ \t]*/); ind = RLENGTH; ws = substr(cl, 1, ind); tr = substr(cl, ind + 1)
      if (tr == "") next

      if (in_ext) {
        if (ind == 0 && (tr == "---" || tr == "...")) exit 0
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

      while (cur_d >= 1 && ind <= match_ind[cur_d]) {
        cur_d--
      }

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
      if (substr(val, 1, 1) == "{") {
        scan_inline_path(val, cur_d + 2)
      }
    }
    END {
      if (bad_type) exit 2
      exit (found ? 0 : 1)
    }
  ' "$_ryp_file"
}

# Check whether an arbitrary N-level key path is explicitly declared in a YAML file.
# @param $1 file_path
# @param $2... Path segments <key1> [<key2> ...]
# @returns 0 if declared, 1 if absent or file missing.
# @pure
rnex_yaml_has_path() {
  _rnex_yaml_path_query "has" "$@"
}

# Extract raw YAML subtree (or inline expression) at an N-level key path.
# @param $1 file_path
# @param $2... Path segments <key1> [<key2> ...]
# @returns Extracted YAML lines on stdout (exit 0), or exit 1 if absent.
# @pure
rnex_yaml_extract_path_block() {
  _rnex_yaml_path_query "extract" "$@"
}

# Verify that an N-level key path (if declared) resolves to a YAML mapping (or empty block).
# @param $1 file_path
# @param $2... Path segments <key1> [<key2> ...]
# @returns 0 if mapping/empty; 1 if absent; 2 if non-mapping (scalar or sequence).
# @pure
rnex_yaml_is_path_mapping() {
  _rnex_yaml_path_query "is_map" "$@"
}

# Verify that an N-level key path (if declared) resolves to a YAML sequence (or empty block).
# @param $1 file_path
# @param $2... Path segments <key1> [<key2> ...]
# @returns 0 if sequence/empty; 1 if absent; 2 if non-sequence (scalar, mapping, or tab-indented).
# @pure
rnex_yaml_is_path_sequence() {
  _rnex_yaml_path_query "is_seq" "$@"
}

# Extract and unquote a single-line scalar value at an N-level key path.
# Distinguishes absent keys (exit 1) from explicitly empty scalars `""` (exit 0)
# and malformed/non-scalar values such as maps, arrays, or unclosed quotes (exit 2).
# @param $1 file_path
# @param $2... Path segments <key1> [<key2> ...]
# @returns Unquoted scalar string on stdout (exit 0); exit 1 if absent; exit 2 if non-scalar.
# @pure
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

# Pure POSIX awk YAML-to-JSON AST serializer backing rnex_yaml_block_to_json.
# Supports nested block mappings, block/indentless/compact sequences, inline
# flow `{}`/`[]`/`{...}`/`[...]`, typed scalars, and strict RFC 8259 escaping.
# shellcheck disable=SC2016
_RNEX_YAML_AWK_TO_JSON='
function fail(ln, msg) { ERR = 1; EMSG = sprintf("YAML error (line %d): %s", ln, msg); exit 1 }
function mk_node(t, v,    id) {
  id = ++NC; NT[id] = t; NV[id] = v; ML[id] = 0; SL[id] = 0
  if (t == "scalar") { NRV[id] = LAST_RAW; NST[id] = LAST_SCALAR_KIND }
  return id
}
function map_put(mid, k, rk, cid,    n) {
  if ((mid SUBSEP k) in MKI) { MC[mid, MKI[mid, k]] = cid; return }
  n = ++ML[mid]; MK[mid, n] = k; MRK[mid, n] = rk; MC[mid, n] = cid; MKI[mid, k] = n; MRKI[mid, rk] = n
}
function seq_push(sid, cid) { SC[sid, ++SL[sid]] = cid }
function j_esc(c) { return (c in ESC) ? ESC[c] : c }
function j_plain(s,    i, n, o) { n = length(s); o = ""; for (i = 1; i <= n; i++) o = o j_esc(substr(s, i, 1)); return DQ o DQ }

function hex4_to_int(h,    i, d, v) {
  v = 0
  for (i = 1; i <= 4; i++) {
    d = index("0123456789abcdef", tolower(substr(h, i, 1))) - 1
    if (d < 0) return -1
    v = v * 16 + d
  }
  return v
}

function j_dquote(raw, ln,    n, inn, m, i, c, e, h, hv, o, ro) {
  n = length(raw)
  if (n < 2 || substr(raw, 1, 1) != DQ || substr(raw, n, 1) != DQ) fail(ln, "unterminated double-quoted string")
  inn = substr(raw, 2, n - 2); m = length(inn); o = ""; ro = ""
  for (i = 1; i <= m; i++) {
    c = substr(inn, i, 1)
    if (c == BS) {
      if (i == m) fail(ln, "unterminated escape")
      i++; e = substr(inn, i, 1)
      if (e == DQ) { o = o BS DQ; ro = ro DQ }
      else if (e == BS) { o = o BS BS; ro = ro BS }
      else if (e == "/") { o = o "/"; ro = ro "/" }
      else if (e == "b") { o = o BS "b"; ro = ro sprintf("%c", 8) }
      else if (e == "f") { o = o BS "f"; ro = ro sprintf("%c", 12) }
      else if (e == "n") { o = o BS "n"; ro = ro "\n" }
      else if (e == "r") { o = o BS "r"; ro = ro "\r" }
      else if (e == "t") { o = o BS "t"; ro = ro "\t" }
      else if (e == "0") {
        if (OUT_MODE == "seq_records") fail(ln, "NUL byte not allowed")
        o = o "\\u0000"
      }
      else if (e == " ") { o = o " "; ro = ro " " }
      else if (e == "u") {
        h = substr(inn, i + 1, 4)
        if (length(h) != 4 || h !~ /^[0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f]$/) fail(ln, "invalid \\uXXXX escape")
        o = o "\\u" h
        hv = hex4_to_int(h)
        if (hv == 0) {
          if (OUT_MODE == "seq_records") fail(ln, "NUL byte not allowed")
        } else if (hv < 128) {
          ro = ro sprintf("%c", hv)
        } else if (hv < 2048) {
          ro = ro sprintf("%c%c", 192 + int(hv / 64), 128 + (hv % 64))
        } else if (hv < 55296 || hv > 57343) {
          ro = ro sprintf("%c%c%c", 224 + int(hv / 4096), 128 + (int(hv / 64) % 64), 128 + (hv % 64))
        } else {
          ro = ro "\\u" h
        }
        i += 4
      } else fail(ln, "unsupported escape " BS e)
    } else if (c == DQ) fail(ln, "unexpected quote in double-quoted string")
    else { o = o j_esc(c); ro = ro c }
  }
  LAST_RAW = ro
  return DQ o DQ
}

function j_squote(raw, ln,    n, inn, m, i, c, o, ro) {
  n = length(raw)
  if (n < 2 || substr(raw, 1, 1) != SQ || substr(raw, n, 1) != SQ) fail(ln, "unterminated single-quoted string")
  inn = substr(raw, 2, n - 2); m = length(inn); o = ""; ro = ""
  for (i = 1; i <= m; i++) {
    c = substr(inn, i, 1)
    if (c == SQ) {
      if (i < m && substr(inn, i + 1, 1) == SQ) { i++; o = o SQ; ro = ro SQ }
      else fail(ln, "unexpected quote in single-quoted string")
    } else { o = o j_esc(c); ro = ro c }
  }
  LAST_RAW = ro
  return DQ o DQ
}

function parse_key(raw, ln,    k, fc) {
  k = trim(raw); if (k == "") fail(ln, "empty key")
  fc = substr(k, 1, 1)
  if (fc == DQ) return j_dquote(k, ln)
  if (fc == SQ) return j_squote(k, ln)
  if (k == "<<" || fc == "&" || fc == "*" || fc == "!" || fc == "{" || fc == "[" || fc == "}" || fc == "]") {
    fail(ln, "unsupported YAML key: " k)
  }
  LAST_RAW = k
  return j_plain(k)
}

function parse_scalar(raw, ln,    v, fc) {
  v = trim(raw); fc = substr(v, 1, 1)
  if (fc == DQ) { LAST_SCALAR_KIND = "str"; return j_dquote(v, ln) }
  if (fc == SQ) { LAST_SCALAR_KIND = "str"; return j_squote(v, ln) }
  if (fc == "&" || fc == "*" || fc == "!") fail(ln, "unsupported YAML anchor/alias/tag: " v)
  if (v ~ /^[|>]([-+0-9]*)?([ \t].*)?$/) fail(ln, "unsupported multiline block scalar: " v)
  if (fc == "}" || fc == "]") fail(ln, "unexpected closing delimiter: " fc)
  if (v == "true" || v == "True" || v == "TRUE") { LAST_SCALAR_KIND = "bool"; LAST_RAW = "true"; return "true" }
  if (v == "false" || v == "False" || v == "FALSE") { LAST_SCALAR_KIND = "bool"; LAST_RAW = "false"; return "false" }
  if (v == "null" || v == "Null" || v == "NULL" || v == "~") { LAST_SCALAR_KIND = "null"; LAST_RAW = ""; return "null" }
  if (v ~ /^-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?$/) { LAST_SCALAR_KIND = "num"; LAST_RAW = v; return v }
  if (find_colon(v) != 0) fail(ln, "invalid nested colon or unclosed quote: " v)
  LAST_SCALAR_KIND = "str"; LAST_RAW = v
  return j_plain(v)
}

function split_flow(inn, out_arr, ln,    n, i, c, sq, dq, d, st, cnt, exp_stk) {
  n = length(inn); sq = 0; dq = 0; d = 0; st = 1; cnt = 0
  for (i = 1; i <= n; i++) {
    c = substr(inn, i, 1)
    if (sq) { if (c == SQ) { if (substr(inn, i + 1, 1) == SQ) i++; else sq = 0 } continue }
    if (dq) { if (c == BS) i++; else if (c == DQ) dq = 0; continue }
    if (c == SQ) sq = 1
    else if (c == DQ) dq = 1
    else if (c == "{") exp_stk[++d] = "}"
    else if (c == "[") exp_stk[++d] = "]"
    else if (c == "}" || c == "]") {
      if (d <= 0 || exp_stk[d] != c) fail(ln, "mismatched brackets/braces in flow collection")
      d--
    } else if (c == "," && d == 0) {
      out_arr[++cnt] = substr(inn, st, i - st); st = i + 1
    }
  }
  if (sq || dq || d != 0) fail(ln, "unclosed quote or flow collection")
  out_arr[++cnt] = substr(inn, st, n - st + 1)
  return cnt
}

function parse_flow(expr, ln,    n, i, c, sq, dq, d, fc, inn, id, cnt, seg, cp, rk, rkr, rv, estk, items) {
  expr = trim(expr); n = length(expr); fc = substr(expr, 1, 1)
  sq = 0; dq = 0; d = 0
  for (i = 1; i <= n; i++) {
    c = substr(expr, i, 1)
    if (sq) { if (c == SQ) { if (substr(expr, i + 1, 1) == SQ) i++; else sq = 0 } continue }
    if (dq) { if (c == BS) i++; else if (c == DQ) dq = 0; continue }
    if (c == SQ) sq = 1
    else if (c == DQ) dq = 1
    else if (c == "{") estk[++d] = "}"
    else if (c == "[") estk[++d] = "]"
    else if (c == "}" || c == "]") {
      if (d <= 0 || estk[d] != c) fail(ln, "mismatched brackets/braces")
      d--; if (d == 0 && i < n) fail(ln, "unexpected trailing content after flow collection")
    }
  }
  if (sq || dq || d != 0) fail(ln, "unclosed flow collection or quote")

  inn = trim(substr(expr, 2, n - 2))
  if (fc == "[") {
    id = mk_node("seq", "")
    if (inn == "") return id
    cnt = split_flow(inn, items, ln)
    for (i = 1; i <= cnt; i++) {
      seg = trim(items[i])
      if (seg == "") { if (i == cnt && cnt > 1) continue; fail(ln, "empty array element") }
      c = substr(seg, 1, 1)
      seq_push(id, (c == "{" || c == "[") ? parse_flow(seg, ln) : mk_node("scalar", parse_scalar(seg, ln)))
    }
    return id
  }
  id = mk_node("map", "")
  if (inn == "") return id
  cnt = split_flow(inn, items, ln)
  for (i = 1; i <= cnt; i++) {
    seg = trim(items[i])
    if (seg == "") { if (i == cnt && cnt > 1) continue; fail(ln, "empty map entry") }
    cp = find_colon(seg); if (cp <= 0) fail(ln, "expected key: value in flow map")
    rk = parse_key(substr(seg, 1, cp - 1), ln); rkr = LAST_RAW; rv = trim(substr(seg, cp + 1))
    if (rv == "") { LAST_RAW = ""; LAST_SCALAR_KIND = "null"; map_put(id, rk, rkr, mk_node("scalar", "null")) }
    else {
      c = substr(rv, 1, 1)
      map_put(id, rk, rkr, (c == "{" || c == "[") ? parse_flow(rv, ln) : mk_node("scalar", parse_scalar(rv, ln)))
    }
  }
  return id
}

function push_stk(nid, col, pcol, indless) {
  SP++; SN[SP] = nid; SI[SP] = col; SPI[SP] = pcol; SIL[SP] = indless
}

function add_map_entry(mid, mcol, entry, ln,    cp, kj, kr, rv, fc, pid) {
  cp = find_colon(entry)
  if (cp < 0) fail(ln, "unterminated quote in mapping")
  if (cp == 0) fail(ln, "expected key: value mapping")
  kj = parse_key(substr(entry, 1, cp - 1), ln)
  kr = LAST_RAW
  rv = trim(substr(entry, cp + 1))
  if (rv == "") { pid = mk_node("pending", ""); map_put(mid, kj, kr, pid); push_stk(pid, -1, mcol, 0); return }
  fc = substr(rv, 1, 1)
  if (fc == "{" || fc == "[") map_put(mid, kj, kr, parse_flow(rv, ln))
  else map_put(mid, kj, kr, mk_node("scalar", parse_scalar(rv, ln)))
}

function check_rec_val(val) {
  if (index(val, "\n") > 0 || index(val, "\r") > 0 || index(val, "\037") > 0) {
    print "YAML error: control character not allowed in sequence record"
    exit 1
  }
}

function render(id, depth,    t, n, i, pad, cpad, o) {
  t = NT[id]
  if (t == "scalar") return NV[id]
  if (t == "pending") return "null"
  pad = ""; for (i = 1; i <= depth; i++) pad = pad "  "
  cpad = pad "  "
  if (t == "map") {
    n = ML[id]; if (n == 0) return "{}"
    o = "{\n"
    for (i = 1; i <= n; i++) o = o cpad MK[id, i] ": " render(MC[id, i], depth + 1) (i < n ? "," : "") "\n"
    return o pad "}"
  }
  n = SL[id]; if (n == 0) return "[]"
  o = "[\n"
  for (i = 1; i <= n; i++) o = o cpad render(SC[id, i], depth + 1) (i < n ? "," : "") "\n"
  return o pad "]"
}

BEGIN {
  SQ = "\047"; DQ = "\""; BS = "\\"
  for (_i = 1; _i <= 31; _i++) {
    _c = sprintf("%c", _i)
    if (_i == 8) ESC[_c] = BS "b"
    else if (_i == 9) ESC[_c] = BS "t"
    else if (_i == 10) ESC[_c] = BS "n"
    else if (_i == 12) ESC[_c] = BS "f"
    else if (_i == 13) ESC[_c] = BS "r"
    else ESC[_c] = sprintf("\\u%04x", _i)
  }
  ESC[DQ] = BS DQ; ESC[BS] = BS BS
  OUT_MODE = ENVIRON["_RNEX_YAML_OUT_MODE"]
  LAST_RAW = ""; LAST_SCALAR_KIND = ""
  ERR = 0; NC = 0; ROOT = 0; LOCKED = 0; SP = 0
}

{
  cl = strip_comment($0); if (cl == "") next
  match(cl, /^[ \t]*/); ind = RLENGTH; ws = substr(cl, 1, ind); tr = substr(cl, ind + 1)
  if (tr == "") next
  if (ws ~ /\t/) fail(NR, "tab characters are not allowed in indentation")
  if (LOCKED) fail(NR, "unexpected content after flow root")

  if (SP == 0) {
    fc = substr(tr, 1, 1)
    if (fc == "{" || fc == "[") { ROOT = parse_flow(tr, NR); LOCKED = 1; next }
    if (is_seq_line(tr)) { ROOT = mk_node("seq", ""); push_stk(ROOT, ind, -1, 0) }
    else if (find_colon(tr) > 0) { ROOT = mk_node("map", ""); push_stk(ROOT, ind, -1, 0) }
    else fail(NR, "expected YAML mapping, sequence, or flow object")
  }

  # Resolve pending container from prior bare `key:` or `-`
  while (SP >= 1 && NT[SN[SP]] == "pending") {
    pn = SN[SP]; pi = SPI[SP]
    if (ind > pi) { NT[pn] = is_seq_line(tr) ? "seq" : "map"; SI[SP] = ind; break }
    if (ind == pi && is_seq_line(tr) && SP > 1 && NT[SN[SP - 1]] == "map") {
      NT[pn] = "seq"; SI[SP] = ind; SIL[SP] = 1; break
    }
    NT[pn] = "scalar"; NV[pn] = "null"; NRV[pn] = ""; NST[pn] = "null"; SP--
  }

  # Unwind indentation stack on de-indent
  while (SP > 1) {
    if (ind < SI[SP] || (ind == SI[SP] && SIL[SP] == 1 && !is_seq_line(tr))) SP--
    else break
  }

  if (ind != SI[SP]) fail(NR, sprintf("inconsistent indentation (got %d, expected %d)", ind, SI[SP]))
  cid = SN[SP]

  if (NT[cid] == "map") {
    if (is_seq_line(tr)) fail(NR, "unexpected sequence item inside mapping")
    add_map_entry(cid, ind, tr, NR); next
  }

  if (!is_seq_line(tr)) fail(NR, "expected sequence item (-)")
  rest = substr(tr, 2); match(rest, /^[ \t]*/); dws = RLENGTH; item = substr(rest, dws + 1)
  if (item == "") { pn = mk_node("pending", ""); seq_push(cid, pn); push_stk(pn, -1, ind, 0); next }
  fc = substr(item, 1, 1)
  if (fc == "{" || fc == "[") { seq_push(cid, parse_flow(item, NR)); next }
  icp = find_colon(item)
  if (icp < 0) fail(NR, "unterminated quote in sequence item")
  if (icp > 0) {
    if (substr(rest, 1, dws) ~ /\t/) fail(NR, "tab characters are not allowed after -")
    im = mk_node("map", ""); seq_push(cid, im)
    push_stk(im, ind + 1 + dws, ind, 0); add_map_entry(im, ind + 1 + dws, item, NR); next
  }
  seq_push(cid, mk_node("scalar", parse_scalar(item, NR)))
}

END {
  if (ERR) { print EMSG; exit 1 }
  if (OUT_MODE == "seq_records") {
    if (ROOT == 0) exit 0
    if (NT[ROOT] != "seq") { print "YAML error: expected sequence"; exit 1 }
    nf = split(ENVIRON["_RNEX_YAML_REC_FIELDS"], RF, "\034")
    for (i = 1; i <= SL[ROOT]; i++) {
      cid = SC[ROOT, i]; ct = NT[cid]
      if (ct == "pending" || (ct == "scalar" && NST[cid] == "null")) {
        print "YAML error: null or empty sequence item"; exit 1
      }
      if (ct == "scalar") {
        check_rec_val(NRV[cid])
        printf "S\037%s\n", NRV[cid]
      } else if (ct == "map") {
        rec = "M"
        for (j = 1; j <= nf; j++) {
          fk = RF[j]
          if ((cid SUBSEP fk) in MRKI) {
            vid = MC[cid, MRKI[cid, fk]]
            if (NT[vid] == "pending" || (NT[vid] == "scalar" && NST[vid] == "null")) {
              rec = rec "\0370\037"
            } else if (NT[vid] == "scalar") {
              check_rec_val(NRV[vid])
              rec = rec "\0371\037" NRV[vid]
            } else {
              printf "YAML error: expected scalar value for field \047%s\047\n", fk
              exit 1
            }
          } else {
            rec = rec "\0370\037"
          }
        }
        printf "%s\n", rec
      } else {
        print "YAML error: unexpected nested sequence item"; exit 1
      }
    }
    exit 0
  }
  if (ROOT == 0) { print "{}"; exit 0 }
  print render(ROOT, 0)
}
'

# ------------------------------------------------------------------------------
# Serialize a YAML block from stdin into 2-space-indented strict RFC 8259 JSON.
# @param stdin - Extracted YAML block.
# @returns Formatted JSON on stdout (exit 0), or error on stderr (exit 1).
# @pure
# ------------------------------------------------------------------------------
rnex_yaml_block_to_json() {
  (
    set +e
    _out="$(LC_ALL=C awk "${_RNEX_YAML_AWK_LEX}${_RNEX_YAML_AWK_TO_JSON}")"
    _rc=$?
    if [ "$_rc" -ne 0 ]; then
      printf '%s[✗]%s %s\n' "${_R:-}" "${_NC:-}" "${_out:-Invalid YAML block}" >&2
      exit 1
    fi
    printf '%s\n' "$_out"
  )
}

# ------------------------------------------------------------------------------
# Parse a YAML sequence block from stdin into \037-delimited scalar/map records.
# Each sequence element emits one line:
#   - Scalar element:  S\037<raw_value>
#   - Mapping element: M\037<has_f1>\037<val_f1>[\037<has_f2>\037<val_f2>...]
# Empty sequence (`[]` or empty block) emits nothing and exits 0.
# @param $@ - One or more mapping field names to project for mapping items.
# @param stdin - Extracted YAML sequence block.
# @returns Record lines on stdout (exit 0), or error on stderr (exit 1).
# @pure
# ------------------------------------------------------------------------------
rnex_yaml_seq_block_to_records() {
  (
    set +e
    _rysr_sep="$(printf '\034')"
    _rysr_fields=""
    _rysr_cnt=0
    for _rysr_f in "$@"; do
      [ -n "$_rysr_f" ] || continue
      _rysr_cnt=$((_rysr_cnt + 1))
      if [ "$_rysr_cnt" -eq 1 ]; then
        _rysr_fields="$_rysr_f"
      else
        _rysr_fields="${_rysr_fields}${_rysr_sep}${_rysr_f}"
      fi
    done
    _out="$(LC_ALL=C _RNEX_YAML_OUT_MODE="seq_records" _RNEX_YAML_REC_FIELDS="$_rysr_fields" \
      awk "${_RNEX_YAML_AWK_LEX}${_RNEX_YAML_AWK_TO_JSON}")"
    _rc=$?
    if [ "$_rc" -ne 0 ]; then
      printf '%s[✗]%s %s\n' "${_R:-}" "${_NC:-}" "${_out:-Invalid YAML sequence block}" >&2
      exit 1
    fi
    [ -n "$_out" ] && printf '%s\n' "$_out"
    exit 0
  )
}
