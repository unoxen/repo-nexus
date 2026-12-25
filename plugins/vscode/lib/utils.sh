#!/bin/sh
# shellcheck shell=sh
# ==============================================================================
# plugins/vscode/lib/utils.sh — Pure dependency-free POSIX utilities
# ==============================================================================

if [ "${RNEX_VSCODE_UTILS_SH_SOURCED:-0}" = "1" ]; then
  # shellcheck disable=SC2317
  return 0 2>/dev/null || exit 0
fi
RNEX_VSCODE_UTILS_SH_SOURCED=1

VSCODE_UTIL_WORKSPACE_EXT=".code-workspace"

# Escape a string for RFC 8259 JSON string literals (delegates to SDK when loaded).
vscode_json_escape() {
  [ $# -ge 1 ] && [ -n "$1" ] || return 0
  if command -v rnex_sdk_escape_json_string >/dev/null 2>&1; then
    rnex_sdk_escape_json_string "$1"
    return $?
  fi
  case "$1" in
    *[!ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._:/@+-]*) ;;
    *) printf '%s' "$1"; return 0 ;;
  esac
  # shellcheck disable=SC2016
  LC_ALL=C _VJE_RAW="$1" awk '
    BEGIN {
      dq = "\""; bs = "\\"
      for (i = 1; i <= 31; i++) {
        ch = sprintf("%c", i)
        if (i == 8)       esc[ch] = bs "b"
        else if (i == 9)  esc[ch] = bs "t"
        else if (i == 10) esc[ch] = bs "n"
        else if (i == 12) esc[ch] = bs "f"
        else if (i == 13) esc[ch] = bs "r"
        else              esc[ch] = sprintf("\\u%04x", i)
      }
      esc[dq] = bs dq; esc[bs] = bs bs
      raw = ENVIRON["_VJE_RAW"]; out = ""
      for (i = 1; i <= length(raw); i++) { c = substr(raw, i, 1); out = out ((c in esc) ? esc[c] : c) }
      printf "%s", out
    }
  ' </dev/null
}

# Validate candidate workspace name against ASCII allowlist (no traversal or separators).
vscode_validate_workspace_name() {
  [ $# -ge 1 ] && [ -n "$1" ] || return 1
  case "$1" in
    [!ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789]*) return 1 ;;
    *[!ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._-]*) return 1 ;;
    *..*|*.) return 1 ;;
  esac
  return 0
}

# Normalize workspace base name or filename to `<name>.code-workspace`.
vscode_normalize_workspace_filename() {
  [ $# -ge 1 ] || return 1
  vscode_validate_workspace_name "$1" || return 1
  case "$1" in
    *"$VSCODE_UTIL_WORKSPACE_EXT")
      _vnwf_stem="${1%"$VSCODE_UTIL_WORKSPACE_EXT"}"
      vscode_validate_workspace_name "$_vnwf_stem" || return 1
      printf '%s' "$1"
      ;;
    *) printf '%s%s' "$1" "$VSCODE_UTIL_WORKSPACE_EXT" ;;
  esac
}

# Strictly parse boolean scalar (`true`/`false`, case-insensitive; fails fast otherwise).
vscode_parse_bool() {
  [ $# -ge 1 ] && [ -n "$1" ] || return 1
  case "$1" in
    [Tt][Rr][Uu][Ee])     printf 'true';  return 0 ;;
    [Ff][Aa][Ll][Ss][Ee]) printf 'false'; return 0 ;;
    *) return 1 ;;
  esac
}
