#!/bin/sh
# shellcheck shell=sh
# ============================================================================
# lib/core.sh — Terminal colors, logging, path, lock, block, and version utilities
# ============================================================================

[ "${_RNEX_CORE_LOADED:-0}" -eq 1 ] && return 0
_RNEX_CORE_LOADED=1

_RNEX_NL="$(printf '\nx')"
_RNEX_NL="${_RNEX_NL%x}"
_RNEX_CR="$(printf '\r')"

# ---- Terminal Colours (auto-detected) -------------------------------------
# ANSI color codes enabled only when stdout is an interactive terminal (TTY).
# Stored as real ESC bytes so log_* can safely format user messages with %s
# without interpreting backslash escapes (\n, \t, \0) in untrusted text.
if [ -t 1 ]; then
  _ESC="$(printf '\033')"
  _R="${_ESC}[0;31m" _G="${_ESC}[0;32m" _Y="${_ESC}[1;33m" _B="${_ESC}[0;34m" _C="${_ESC}[0;36m"
  _BOLD="${_ESC}[1m" _DIM="${_ESC}[2m" _NC="${_ESC}[0m"
else
  _R='' _G='' _Y='' _B='' _C='' _BOLD='' _DIM='' _NC=''
fi

# ---- Logging Utilities ----------------------------------------------------
# Standardized CLI messages with symbol prefixes, respecting quiet flags.

# Print green success checkmark [✓]
log_ok()   { [ "${RNEX_QUIET:-0}" -eq 1 ] || [ "${_sync_quiet:-0}" -eq 1 ] && return 0; printf '%s[✓]%s %s\n' "$_G" "$_NC" "$1"; }

# Print yellow warning indicator [!]
log_warn() { [ "${RNEX_QUIET:-0}" -eq 1 ] || [ "${_sync_quiet:-0}" -eq 1 ] && return 0; printf '%s[!]%s %s\n' "$_Y" "$_NC" "$1"; }

# Print red failure cross [✗] to stderr
log_err()  { printf '%s[✗]%s %s\n' "$_R" "$_NC" "$1" >&2; }

# Print cyan information notice [i]
log_info() { [ "${RNEX_QUIET:-0}" -eq 1 ] || [ "${_sync_quiet:-0}" -eq 1 ] && return 0; printf '%s[i]%s %s\n' "$_C" "$_NC" "$1"; }

# Print dimmed indented detail text
log_dim()  { [ "${RNEX_QUIET:-0}" -eq 1 ] || [ "${_sync_quiet:-0}" -eq 1 ] && return 0; printf '%s    %s%s\n' "$_DIM" "$1" "$_NC"; }

# Log fatal error message to stderr and terminate with non-zero exit code
die()      { log_err "$1"; exit 1; }

# Redact embedded userinfo credentials (user:pass@ or token@) from URI-style URLs
# (e.g., https://user:secret@github.com/org/repo.git -> https://***@github.com/org/repo.git).
# Preserves SCP-style SSH URLs (git@github.com:org/repo.git) and local paths unchanged.
sanitize_url_credentials() {
  printf '%s' "${1:-}" | sed 's#\([a-zA-Z][a-zA-Z0-9+.-]*://\)[^/]*@#\1***@#g'
}

# ---- Path Utilities --------------------------------------------------------

# Zero-fork pure POSIX path helpers (dirname/basename equivalents)
_rnex_dirname() {
  _rd_p="${1:-.}"
  while [ "$_rd_p" != "${_rd_p%/}" ] && [ -n "${_rd_p%/}" ]; do
    _rd_p="${_rd_p%/}"
  done
  case "$_rd_p" in
    */*)
      _rd_p="${_rd_p%/*}"
      printf '%s' "${_rd_p:-/}"
      ;;
    *) printf '.' ;;
  esac
}

_rnex_basename() {
  _rb_p="${1:-}"
  while [ "$_rb_p" != "${_rb_p%/}" ] && [ -n "${_rb_p%/}" ]; do
    _rb_p="${_rb_p%/}"
  done
  case "$_rb_p" in
    /) printf '/' ;;
    *) printf '%s' "${_rb_p##*/}" ;;
  esac
}

# Canonicalize any relative, absolute, or tilde-prefixed path into an absolute physical path.
# Preserves non-existent destination targets while resolving parent directories.
# @param $1 Raw path string.
# @returns Canonical absolute path on stdout.
# @pure
resolve_path() {
  _input="$1"
  # Expand tilde (~ or ~/path) to user HOME directory
  case "$_input" in
    \~/*) _input="$HOME/${_input#\~/}" ;;
    \~)   _input="$HOME" ;;
  esac

  if [ -d "$_input" ]; then
    (cd -- "$_input" 2>/dev/null && pwd -P)
    return $?
  fi

  _rp_clean="$_input"
  while [ "$_rp_clean" != "${_rp_clean%/}" ] && [ -n "${_rp_clean%/}" ]; do
    _rp_clean="${_rp_clean%/}"
  done
  case "$_rp_clean" in
    /) _rp_dir="/"; _rp_base="/" ;;
    */*)
      _rp_base="${_rp_clean##*/}"
      _rp_dir="${_rp_clean%/*}"
      [ -n "$_rp_dir" ] || _rp_dir="/"
      ;;
    *) _rp_base="$_rp_clean"; _rp_dir="." ;;
  esac

  if [ -d "$_rp_dir" ]; then
    _rp_dir="$(cd -- "$_rp_dir" 2>/dev/null && pwd -P)"
    if [ "$_rp_dir" = "/" ]; then
      printf '/%s' "$_rp_base"
    else
      printf '%s/%s' "$_rp_dir" "$_rp_base"
    fi
  else
    case "$_input" in
      /*) printf '%s' "$_input" ;;
      *)  printf '%s/%s' "$PWD" "$_input" ;;
    esac
  fi
}

# Strip trailing slashes from a path while preserving root '/'.
# @param $1 Path string.
# @returns Path without trailing slashes on stdout.
# @pure
strip_trailing_slashes() {
  _sts="$1"
  while [ "$_sts" != "${_sts%/}" ] && [ -n "${_sts%/}" ]; do
    _sts="${_sts%/}"
  done
  printf '%s' "$_sts"
}

# Strip leading './' prefixes and trailing slashes from a relative subpath.
# @param $1 Relative path string.
# @returns Cleaned relative path on stdout.
# @pure
clean_rel_subpath() {
  _crs="$1"
  while [ "${_crs#./}" != "$_crs" ]; do
    _crs="${_crs#./}"
  done
  strip_trailing_slashes "$_crs"
}

# Determine if a configuration value is enabled (0-fork POSIX glob).
# Returns 0 (true) by default unless explicitly set to a falsy value (false, no, 0, disabled, off, none).
is_enabled_val() {
  case "${1:-}" in
    [Ff][Aa][Ll][Ss][Ee]|[Nn][Oo]|0|[Dd][Ii][Ss][Aa][Bb][Ll][Ee][Dd]|[Oo][Ff][Ff]|[Nn][Oo][Nn][Ee]) return 1 ;;
    *) return 0 ;;
  esac
}

# Strict check for truthy values (0-fork POSIX glob).
# Returns 0 (true) only if explicitly true, yes, 1, on, or enabled; otherwise returns 1.
is_truthy() {
  case "${1:-}" in
    [Tt][Rr][Uu][Ee]|[Yy][Ee][Ss]|1|[Oo][Nn]|[Ee][Nn][Aa][Bb][Ll][Ee][Dd]) return 0 ;;
    *) return 1 ;;
  esac
}

# Normalize a relative path string by stripping surrounding whitespace, quotes,
# leading ./ or /, and trailing slashes (0-fork pure POSIX).
normalize_rel_path() {
  _nrp="${1:-}"
  while :; do
    case "$_nrp" in
      [[:space:]]*) _nrp="${_nrp#[[:space:]]}" ;;
      *[[:space:]]) _nrp="${_nrp%[[:space:]]}" ;;
      \"*)          _nrp="${_nrp#\"}" ;;
      *\")          _nrp="${_nrp%\"}" ;;
      \'*)          _nrp="${_nrp#\'}" ;;
      *\')          _nrp="${_nrp%\'}" ;;
      ./*)          _nrp="${_nrp#./}" ;;
      /*)           _nrp="${_nrp#/}" ;;
      */)           _nrp="${_nrp%/}" ;;
      *)            break ;;
    esac
  done
  printf '%s' "$_nrp"
}

# Pure POSIX check whether a directory contains zero entries (including dotfiles).
rnex_dir_is_empty() {
  _rdie_dir="${1:-}"
  [ -d "$_rdie_dir" ] || return 1
  for _rdie_entry in "$_rdie_dir"/* "$_rdie_dir"/.[!.]* "$_rdie_dir"/..?*; do
    if [ -e "$_rdie_entry" ] || [ -L "$_rdie_entry" ]; then
      return 1
    fi
  done
  return 0
}

# Walk every path segment of a relative path under <root> and return 0 if ANY
# existing segment (intermediate dir or leaf) is a symlink, or if the path is
# empty/absolute/contains '..'. Returns 1 when the path is clean.
rnex_has_symlink_component() {
  _rhsc_root="${1:-}"
  _rhsc_rel="${2:-}"
  [ -n "$_rhsc_root" ] && [ -d "$_rhsc_root" ] || return 0
  [ -n "$_rhsc_rel" ] || return 0
  case "$_rhsc_rel" in
    /*) return 0 ;;
  esac
  case "/$_rhsc_rel/" in
    */../*) return 0 ;;
  esac

  _rhsc_clean="$(clean_rel_subpath "$_rhsc_rel")"
  [ -n "$_rhsc_clean" ] || return 0

  _rhsc_cur="$(strip_trailing_slashes "$_rhsc_root")"
  _rhsc_rem="$_rhsc_clean"
  while [ -n "$_rhsc_rem" ]; do
    case "$_rhsc_rem" in
      */*)
        _rhsc_seg="${_rhsc_rem%%/*}"
        _rhsc_rem="${_rhsc_rem#*/}"
        ;;
      *)
        _rhsc_seg="$_rhsc_rem"
        _rhsc_rem=""
        ;;
    esac
    [ -n "$_rhsc_seg" ] && [ "$_rhsc_seg" != "." ] || continue
    [ "$_rhsc_seg" != ".." ] || return 0
    if [ "$_rhsc_cur" = "/" ]; then
      _rhsc_cur="/$_rhsc_seg"
    else
      _rhsc_cur="$_rhsc_cur/$_rhsc_seg"
    fi
    if [ -L "$_rhsc_cur" ]; then
      return 0
    fi
  done
  return 1
}

# Verify that <candidate> resolves canonically within <root>, rejecting '..' segments
# and symlinks that escape <root>.
# Optional $3: allow_equal ("1" permits candidate == root, default 0).
# Optional $4: allow_leaf_symlink ("1" permits leaf symlink whose parent is inside root, default 0).
rnex_is_path_within_root() {
  _riw_cand="${1:-}"
  _riw_root="${2:-}"
  _riw_allow_eq="${3:-0}"
  _riw_allow_leaf_sym="${4:-0}"
  [ -n "$_riw_cand" ] && [ -n "$_riw_root" ] || return 1

  case "/$_riw_cand/" in
    */../*) return 1 ;;
  esac

  _riw_root_canon="$(cd -P -- "$_riw_root" 2>/dev/null && pwd -P)" || return 1
  case "$_riw_cand" in
    /*) _riw_abs="$_riw_cand" ;;
    *)
      if [ "$_riw_root_canon" = "/" ]; then
        _riw_abs="/$_riw_cand"
      else
        _riw_abs="$_riw_root_canon/$_riw_cand"
      fi
      ;;
  esac
  _riw_abs="$(strip_trailing_slashes "$_riw_abs")"
  [ -n "$_riw_abs" ] || return 1

  if [ -L "$_riw_abs" ]; then
    [ "$_riw_allow_leaf_sym" -eq 1 ] || return 1
    _riw_b="${_riw_abs##*/}"
    _riw_p="${_riw_abs%/*}"
    [ -n "$_riw_p" ] || _riw_p="/"
    _riw_anc_canon="$(cd -P -- "$_riw_p" 2>/dev/null && pwd -P)" || return 1
    if [ "$_riw_anc_canon" = "/" ]; then
      _riw_resolved="/$_riw_b"
    else
      _riw_resolved="$_riw_anc_canon/$_riw_b"
    fi
  else
    _riw_probe="$_riw_abs"
    _riw_tail=""
    while [ ! -d "$_riw_probe" ]; do
      [ ! -L "$_riw_probe" ] || return 1
      case "$_riw_probe" in
        /) return 1 ;;
        */*)
          _riw_b="${_riw_probe##*/}"
          _riw_p="${_riw_probe%/*}"
          [ -n "$_riw_p" ] || _riw_p="/"
          ;;
        *)
          _riw_b="$_riw_probe"
          _riw_p="."
          ;;
      esac
      [ "$_riw_p" != "$_riw_probe" ] || return 1
      if [ "$_riw_b" != "." ]; then
        _riw_tail="${_riw_b}${_riw_tail:+/$_riw_tail}"
      fi
      _riw_probe="$_riw_p"
    done
    _riw_anc_canon="$(cd -P -- "$_riw_probe" 2>/dev/null && pwd -P)" || return 1
    if [ "$_riw_anc_canon" = "/" ]; then
      _riw_resolved="/${_riw_tail}"
    else
      _riw_resolved="${_riw_anc_canon}${_riw_tail:+/$_riw_tail}"
    fi
  fi
  _riw_resolved="$(strip_trailing_slashes "$_riw_resolved")"

  if [ "$_riw_allow_eq" -eq 1 ] && [ "$_riw_resolved" = "$_riw_root_canon" ]; then
    return 0
  fi
  if [ "$_riw_root_canon" = "/" ]; then
    case "$_riw_resolved" in
      /?*) return 0 ;;
      *)   return 1 ;;
    esac
  fi
  case "$_riw_resolved" in
    "$_riw_root_canon"/?*) return 0 ;;
    *) return 1 ;;
  esac
}

# Validate a safe identifier (repo name, plugin name, command name, hook name).
# Rejects empty values, '.', '..', '..' substrings, path separators, leading '-',
# whitespace/newlines, and any character outside [a-zA-Z0-9._-].
rnex_validate_safe_identifier() {
  _rvsi_val="${1:-}"
  case "$_rvsi_val" in
    ''|.|..|*..*|-*|*[!a-zA-Z0-9._-]*)
      return 1
      ;;
  esac
  return 0
}

# Create a unique temporary file inside a specific directory (same-filesystem staging)
# with owner-only 0600 permissions. Falls back to pure POSIX noclobber if mktemp is absent.
rnex_mktemp_in() {
  _rmki_dir="$1"
  _rmki_prefix="${2:-.rnex_tmp}"
  mkdir -p "$_rmki_dir" || return 1
  if command -v mktemp >/dev/null 2>&1; then
    (umask 077 && mktemp "$_rmki_dir/${_rmki_prefix}.XXXXXX")
    return $?
  fi
  _rmki_i=0
  _rmki_ts="$(_rnex_now_epoch)"
  while [ "$_rmki_i" -lt 1000 ]; do
    _rmki_i=$((_rmki_i + 1))
    _rmki_cand="$_rmki_dir/${_rmki_prefix}.$$.${_rmki_ts}.${_rmki_i}"
    if (umask 077; set -C; : > "$_rmki_cand") 2>/dev/null; then
      printf '%s\n' "$_rmki_cand"
      return 0
    fi
  done
  return 1
}

# Extract exact 4-digit octal permission mode of an existing regular file using pure POSIX ls + awk.
_rnex_file_mode_octal() {
  _rfmo_path="$1"
  [ -f "$_rfmo_path" ] && [ ! -L "$_rfmo_path" ] || return 1
  # POSIX find lacks -printf; only field $1 (symbolic mode bits) is parsed, never the filename.
  # shellcheck disable=SC2012
  LC_ALL=C ls -ld -- "$_rfmo_path" 2>/dev/null | awk '
    NR == 1 && substr($1, 1, 1) == "-" {
      m = substr($1, 2, 9)
      sp = 0; u = 0; g = 0; o = 0
      if (substr(m, 1, 1) == "r") u += 4
      if (substr(m, 2, 1) == "w") u += 2
      c = substr(m, 3, 1); if (c == "x") u += 1; else if (c == "s") { u += 1; sp += 4 } else if (c == "S") sp += 4
      if (substr(m, 4, 1) == "r") g += 4
      if (substr(m, 5, 1) == "w") g += 2
      c = substr(m, 6, 1); if (c == "x") g += 1; else if (c == "s") { g += 1; sp += 2 } else if (c == "S") sp += 2
      if (substr(m, 7, 1) == "r") o += 4
      if (substr(m, 8, 1) == "w") o += 2
      c = substr(m, 9, 1); if (c == "x") o += 1; else if (c == "t") { o += 1; sp += 1 } else if (c == "T") sp += 1
      printf "%d%d%d%d\n", sp, u, g, o
    }
  '
}

# Compute default creation mode (0666 & ~umask) in pure POSIX awk.
_rnex_default_file_mode() {
  _rdfm_um="$(umask 2>/dev/null || printf '0022')"
  printf '%s\n' "$_rdfm_um" | awk '
    {
      s = $1
      gsub(/[^0-7]/, "", s)
      while (length(s) < 3) s = "0" s
      s = substr(s, length(s) - 2, 3)
      out = "0"
      for (i = 1; i <= 3; i++) {
        d = substr(s, i, 1) + 0
        b = 6
        if (d >= 4) { b -= 4; d -= 4 }
        if (d >= 2) { b -= 2 }
        out = out b
      }
      print out
    }
  '
}

# Atomically move a staged temporary file into place, preserving existing regular-file
# permission bits (never silently widening 0600 -> 0644 or degrading 0644 -> 0600),
# or applying an explicit chmod mode / umask-respecting default for new files.
# Removes the temp file on failure.
rnex_atomic_write_file() {
  _rawf_target="$1"
  _rawf_tmp="$2"
  _rawf_mode="${3:-}"
  [ -n "$_rawf_target" ] && [ -n "$_rawf_tmp" ] && [ -f "$_rawf_tmp" ] || return 1

  if [ -n "$_rawf_mode" ]; then
    chmod "$_rawf_mode" "$_rawf_tmp" 2>/dev/null || true
  elif [ -f "$_rawf_target" ] && [ ! -L "$_rawf_target" ]; then
    _rawf_existing_mode="$(_rnex_file_mode_octal "$_rawf_target" 2>/dev/null || true)"
    if [ -n "$_rawf_existing_mode" ]; then
      chmod "$_rawf_existing_mode" "$_rawf_tmp" 2>/dev/null || true
    else
      _rawf_def_mode="$(_rnex_default_file_mode 2>/dev/null || printf '0644')"
      chmod "$_rawf_def_mode" "$_rawf_tmp" 2>/dev/null || true
    fi
  else
    _rawf_def_mode="$(_rnex_default_file_mode 2>/dev/null || printf '0644')"
    chmod "$_rawf_def_mode" "$_rawf_tmp" 2>/dev/null || true
  fi

  if ! mv -f "$_rawf_tmp" "$_rawf_target"; then
    rm -f "$_rawf_tmp"
    return 1
  fi
  return 0
}

# Return current UNIX epoch seconds in pure POSIX shell (date +%s with awk srand fallback).
_rnex_now_epoch() {
  _rne_val="$(date +%s 2>/dev/null || true)"
  case "$_rne_val" in
    ''|*[!0-9]*)
      _rne_val="$(awk 'BEGIN { srand(); print srand() }' 2>/dev/null || true)"
      case "$_rne_val" in
        ''|*[!0-9]*) printf '0' ;;
        *) printf '%s' "$_rne_val" ;;
      esac
      ;;
    *)
      printf '%s' "$_rne_val"
      ;;
  esac
}

# Resolve current process PID accurately even inside subshells (POSIX $PPID of child sh).
_rnex_current_pid() {
  _rcp_pid="$(sh -c 'printf "%s\n" "$PPID"' 2>/dev/null || true)"
  case "$_rcp_pid" in
    ''|*[!0-9]*) printf '%s' "$$" ;;
    *) printf '%s' "$_rcp_pid" ;;
  esac
}

# Test whether a numeric PID is alive (returns 0 if alive or EPERM; 1 if confirmed dead).
_rnex_pid_is_alive() {
  _rpia_pid="${1:-}"
  case "$_rpia_pid" in
    ''|*[!0-9]*) return 1 ;;
  esac
  _rpia_err=""
  if _rpia_err="$(LC_ALL=C kill -0 "$_rpia_pid" 2>&1)"; then
    return 0
  fi
  case "$_rpia_err" in
    *[Pp]erm*|*EPERM*) return 0 ;;
  esac
  return 1
}

# Portable short sleep for lock backoff (caches whether fractional sleep is supported).
_rnex_sleep_short() {
  if [ -z "${_RNEX_SHORT_SLEEP_OK:-}" ]; then
    if sleep 0.05 2>/dev/null; then
      _RNEX_SHORT_SLEEP_OK=1
      return 0
    fi
    _RNEX_SHORT_SLEEP_OK=0
    sleep 1
    return 0
  fi
  if [ "$_RNEX_SHORT_SLEEP_OK" -eq 1 ]; then
    sleep 0.05 2>/dev/null || sleep 1
  else
    sleep 1
  fi
}

# Recover a stale .reclaim coordinator directory left behind if a previous reclaimer crashed.
_rnex_maybe_recover_reclaim() {
  _rmrr_reclaim="$1"
  [ -d "$_rmrr_reclaim" ] || return 0
  _rmrr_rpid="$(cat "$_rmrr_reclaim/pid" 2>/dev/null || true)"
  case "$_rmrr_rpid" in
    ''|*[!0-9]*)
      _rla_rec_empty_hits=$((_rla_rec_empty_hits + 1))
      _rla_rec_dead_pid=""
      _rla_rec_dead_hits=0
      # Reclaim directory without a pid file for >=2s (or 20 polls) indicates crashed reclaimer
      if [ "$_rla_rec_empty_hits" -ge 20 ] || \
         { [ "$_rla_rec_first_empty" -gt 0 ] && [ "$(_rnex_now_epoch)" -ge $((_rla_rec_first_empty + 2)) ]; }; then
        rm -rf "${_rmrr_reclaim:?}" 2>/dev/null || true
        _rla_rec_empty_hits=0
        _rla_rec_first_empty=0
      elif [ "$_rla_rec_first_empty" -eq 0 ]; then
        _rla_rec_first_empty="$(_rnex_now_epoch)"
      fi
      ;;
    *)
      _rla_rec_empty_hits=0
      _rla_rec_first_empty=0
      if ! _rnex_pid_is_alive "$_rmrr_rpid"; then
        if [ "$_rmrr_rpid" = "$_rla_rec_dead_pid" ]; then
          _rla_rec_dead_hits=$((_rla_rec_dead_hits + 1))
        else
          _rla_rec_dead_pid="$_rmrr_rpid"
          _rla_rec_dead_hits=1
        fi
        if [ "$_rla_rec_dead_hits" -ge 2 ]; then
          rm -rf "${_rmrr_reclaim:?}" 2>/dev/null || true
          _rla_rec_dead_pid=""
          _rla_rec_dead_hits=0
        fi
      else
        _rla_rec_dead_pid=""
        _rla_rec_dead_hits=0
      fi
      ;;
  esac
}

# Pure POSIX directory-based mutex with atomic stale-lock reclamation (eliminates
# two-waiter lock-stealing TOCTOU races), stale .reclaim deadlock recovery,
# owner-nonce verification, and wall-clock timeout cap.
rnex_lock_acquire() {
  _rla_dir="$1"
  _rla_timeout="${2:-30}"
  mkdir -p "$(dirname -- "$_rla_dir")" || return 1
  _rla_reclaim="${_rla_dir}.reclaim"
  _rla_start="$(_rnex_now_epoch)"
  _rla_my_pid="$(_rnex_current_pid)"
  _rla_attempts=0
  _rla_empty_hits=0
  _rla_empty_since=0
  _rla_dead_pid=""
  _rla_dead_hits=0
  _rla_rec_empty_hits=0
  _rla_rec_first_empty=0
  _rla_rec_dead_pid=""
  _rla_rec_dead_hits=0
  while ! mkdir "$_rla_dir" 2>/dev/null; do
    _rla_attempts=$((_rla_attempts + 1))
    if [ -f "$_rla_dir/pid" ]; then
      _rla_empty_hits=0
      _rla_empty_since=0
      _rla_holder="$(cat "$_rla_dir/pid" 2>/dev/null || true)"
      case "$_rla_holder" in
        *[!0-9]*|'') ;;
        *)
          if ! _rnex_pid_is_alive "$_rla_holder"; then
            if [ "$_rla_holder" = "$_rla_dead_pid" ]; then
              _rla_dead_hits=$((_rla_dead_hits + 1))
            else
              _rla_dead_pid="$_rla_holder"
              _rla_dead_hits=1
            fi
            if [ "$_rla_dead_hits" -ge 2 ]; then
              if mkdir "$_rla_reclaim" 2>/dev/null; then
                printf '%s\n' "$_rla_my_pid" > "$_rla_reclaim/pid" 2>/dev/null || true
                _rla_c_pid="$(cat "$_rla_dir/pid" 2>/dev/null || true)"
                if [ -n "$_rla_c_pid" ] && [ "$_rla_c_pid" = "$_rla_dead_pid" ] && ! _rnex_pid_is_alive "$_rla_c_pid"; then
                  rm -rf "${_rla_dir:?}" 2>/dev/null || true
                fi
                rm -f "$_rla_reclaim/pid" 2>/dev/null || true
                rmdir "$_rla_reclaim" 2>/dev/null || true
              else
                _rnex_maybe_recover_reclaim "$_rla_reclaim"
              fi
              _rla_dead_pid=""
              _rla_dead_hits=0
              continue
            fi
          fi
          ;;
      esac
    else
      _rla_dead_pid=""
      _rla_dead_hits=0
      _rla_empty_hits=$((_rla_empty_hits + 1))
      _rla_now_e="$(_rnex_now_epoch)"
      [ "$_rla_empty_since" -gt 0 ] || _rla_empty_since="$_rla_now_e"
      if [ "$_rla_empty_hits" -ge 40 ] || \
         { [ "$_rla_empty_since" -gt 0 ] && [ "$_rla_now_e" -ge $((_rla_empty_since + 2)) ]; }; then
        if mkdir "$_rla_reclaim" 2>/dev/null; then
          printf '%s\n' "$_rla_my_pid" > "$_rla_reclaim/pid" 2>/dev/null || true
          if [ -d "$_rla_dir" ] && [ ! -f "$_rla_dir/pid" ]; then
            rm -rf "${_rla_dir:?}" 2>/dev/null || true
          fi
          rm -f "$_rla_reclaim/pid" 2>/dev/null || true
          rmdir "$_rla_reclaim" 2>/dev/null || true
        else
          _rnex_maybe_recover_reclaim "$_rla_reclaim"
        fi
        _rla_empty_hits=0
        _rla_empty_since=0
        continue
      fi
    fi
    _rla_now="$(_rnex_now_epoch)"
    if [ "$_rla_start" -gt 0 ]; then
      if [ "$_rla_now" -ge $((_rla_start + _rla_timeout)) ]; then
        return 1
      fi
    elif [ "$_rla_attempts" -ge $((_rla_timeout * 20)) ]; then
      return 1
    fi
    _rnex_sleep_short
  done

  _RNEX_LOCK_SEQ=$((${_RNEX_LOCK_SEQ:-0} + 1))
  _rla_owner_token="${_rla_my_pid}:$(_rnex_now_epoch):${_RNEX_LOCK_SEQ}"
  _rla_pid_tmp="$_rla_dir/.pid.tmp.$$"
  _rla_own_tmp="$_rla_dir/.owner.tmp.$$"
  if ! printf '%s\n' "$_rla_my_pid" > "$_rla_pid_tmp" 2>/dev/null || \
     ! printf '%s\n' "$_rla_owner_token" > "$_rla_own_tmp" 2>/dev/null || \
     ! mv "$_rla_own_tmp" "$_rla_dir/owner" 2>/dev/null || \
     ! mv "$_rla_pid_tmp" "$_rla_dir/pid" 2>/dev/null; then
    rm -f "$_rla_pid_tmp" "$_rla_own_tmp" "$_rla_dir/pid" "$_rla_dir/owner" 2>/dev/null || true
    rmdir "$_rla_dir" 2>/dev/null || true
    return 1
  fi
  _RNEX_LOCK_OWNER="$_rla_owner_token"
  return 0
}

rnex_lock_release() {
  _rlr_dir="$1"
  [ -d "$_rlr_dir" ] || return 0
  if [ -n "${_RNEX_LOCK_OWNER:-}" ]; then
    _rlr_owner="$(cat "$_rlr_dir/owner" 2>/dev/null || true)"
    _rlr_holder="$(cat "$_rlr_dir/pid" 2>/dev/null || true)"
    if [ "$_rlr_owner" = "$_RNEX_LOCK_OWNER" ] || \
       { [ -z "$_rlr_owner" ] && [ "$_rlr_holder" = "$_RNEX_LOCK_OWNER" ]; }; then
      rm -f "$_rlr_dir/pid" "$_rlr_dir/owner" 2>/dev/null || true
      rmdir "$_rlr_dir" 2>/dev/null || true
    fi
  fi
  _RNEX_LOCK_OWNER=""
  return 0
}

# Execute a command inside a subshell protected by a directory-based mutex lock,
# guaranteeing cleanup on EXIT, INT, TERM, and HUP.
# Usage: rnex_with_lock <lock_dir> [timeout_secs] -- <cmd> [args...]
rnex_with_lock() {
  _rwl_dir="${1:-}"
  shift 2>/dev/null || return 1
  _rwl_timeout=30
  if [ $# -gt 0 ] && [ "$1" != "--" ]; then
    _rwl_timeout="$1"
    shift
  fi
  [ "${1:-}" = "--" ] && shift
  [ -n "$_rwl_dir" ] && [ $# -gt 0 ] || return 1

  (
    _RNEX_LOCK_OWNER=""
    _rwl_acquired=0
    _rwl_cleanup() {
      if [ "$_rwl_acquired" -eq 1 ]; then
        rnex_lock_release "$_rwl_dir"
        _rwl_acquired=0
      fi
    }
    trap '_rwl_cleanup' EXIT
    trap '_rwl_cleanup; exit 130' INT
    trap '_rwl_cleanup; exit 143' TERM
    trap '_rwl_cleanup; exit 129' HUP

    rnex_lock_acquire "$_rwl_dir" "$_rwl_timeout" || exit 1
    _rwl_acquired=1
    "$@"
  )
}

# Resolve the canonical path to Repo Nexus's lib/ directory.
rnex_resolve_lib_dir() {
  if [ -n "${RNEX_LIB_DIR:-}" ] && [ -d "$RNEX_LIB_DIR" ] && [ -f "$RNEX_LIB_DIR/core.sh" ]; then
    (cd -P -- "$RNEX_LIB_DIR" 2>/dev/null && pwd -P) || printf '%s' "$RNEX_LIB_DIR"
    return 0
  fi
  _rrl_hint="${1:-}"
  _rrl_hint_dir=""
  if [ -n "$_rrl_hint" ]; then
    if [ -d "$_rrl_hint" ]; then
      _rrl_hint_dir="$_rrl_hint"
    elif [ -f "$_rrl_hint" ]; then
      _rrl_hint_dir="$(_rnex_dirname "$_rrl_hint")"
    fi
  fi
  _rrl_sdir=""
  [ -n "${SCRIPT_LOCATION:-}" ] && _rrl_sdir="$(_rnex_dirname "$SCRIPT_LOCATION")"
  _rrl_self_dir=""
  case "$0" in
    -*) ;;
    *)  _rrl_self_dir="$(_rnex_dirname "$0")" ;;
  esac
  _rrl_bin_dir=""
  if command -v rnex >/dev/null 2>&1; then
    _rrl_bin_dir="$(_rnex_dirname "$(command -v rnex)")"
  fi
  for _rrl_cand in \
    "${_rrl_hint_dir}" \
    "${_rrl_hint_dir:+$_rrl_hint_dir/lib}" \
    "${SCRIPT_LOCATION:+$SCRIPT_LOCATION/lib}" \
    "${_rrl_sdir:+$_rrl_sdir/lib}" \
    "${_rrl_sdir:+$_rrl_sdir/../lib}" \
    "${RNEX_INSTALL_DIR:+$RNEX_INSTALL_DIR/lib}" \
    "${_rrl_bin_dir:+$_rrl_bin_dir/lib}" \
    "${_rrl_bin_dir:+$_rrl_bin_dir/../lib}" \
    "${_rrl_bin_dir:+$_rrl_bin_dir/../share/repo-nexus/lib}" \
    "$HOME/.local/share/repo-nexus/lib" \
    "${_rrl_self_dir:+$_rrl_self_dir/../lib}" \
    "${_rrl_self_dir:+$_rrl_self_dir/../../lib}" \
    "${_rrl_self_dir:+$_rrl_self_dir/../../../lib}" \
    "${_rrl_self_dir:+$_rrl_self_dir/../../../../lib}" \
    "${RNEX_ROOT:+$RNEX_ROOT/lib}" \
    "${NEXUS_DIR:+$NEXUS_DIR/lib}" \
    "$PWD/lib"; do
    if [ -n "$_rrl_cand" ] && [ -d "$_rrl_cand" ] && [ -f "$_rrl_cand/core.sh" ]; then
      (cd -P -- "$_rrl_cand" 2>/dev/null && pwd -P) || printf '%s' "$_rrl_cand"
      return 0
    fi
  done
  return 1
}

# Shared POSIX AWK scalar cleaner: strips unquoted trailing # comments and unquotes outer
# '...' or "..." without corrupting # inside quotes or apostrophes inside double quotes.
_RNEX_AWK_SCALAR_CLEAN='
function _rnex_clean_scalar(s,   i, ch, q, out, n, body, j, c2, res) {
  sub(/^[ \t]+/, "", s)
  sub(/\r$/, "", s)
  q = ""; out = ""; n = length(s)
  for (i = 1; i <= n; i++) {
    ch = substr(s, i, 1)
    if (q != "") {
      if (ch == "\\" && q == "\"" && i < n) {
        out = out substr(s, i, 2); i++; continue
      }
      if (ch == q) {
        if (q == "\047" && substr(s, i + 1, 1) == "\047") {
          out = out "\047\047"; i++; continue
        }
        q = ""
      }
      out = out ch
    } else {
      if (ch == "\"" || ch == "\047") {
        q = ch; out = out ch
      } else if (ch == "#") {
        if (i == 1 || substr(s, i - 1, 1) ~ /[ \t]/) break
        out = out ch
      } else {
        out = out ch
      }
    }
  }
  sub(/[ \t]+$/, "", out)
  if (length(out) >= 2) {
    if (substr(out, 1, 1) == "\"" && substr(out, length(out), 1) == "\"") {
      body = substr(out, 2, length(out) - 2); res = ""
      for (j = 1; j <= length(body); j++) {
        c2 = substr(body, j, 1)
        if (c2 == "\\" && j < length(body)) {
          res = res substr(body, j + 1, 1); j++
        } else {
          res = res c2
        }
      }
      return res
    }
    if (substr(out, 1, 1) == "\047" && substr(out, length(out), 1) == "\047") {
      body = substr(out, 2, length(out) - 2); res = ""
      for (j = 1; j <= length(body); j++) {
        c2 = substr(body, j, 1)
        if (c2 == "\047" && substr(body, j + 1, 1) == "\047") {
          res = res "\047"; j++
        } else {
          res = res c2
        }
      }
      return res
    }
  }
  return out
}
'


# ---- Version Resolution (package.json is single source of truth) ----------

# Dynamically locate the nearest package.json and extract its top-level semver "version" field.
# Anchored to semver digits so script keys (e.g. "version": "./scripts/...") are never matched.
# Falls back to 0.10.4 if package.json cannot be read.
resolve_version() {
  _sdir="${SCRIPT_LOCATION%/*}"
  [ -n "$_sdir" ] || _sdir="/"
  _sdir_parent="${_sdir%/*}"
  [ -n "$_sdir_parent" ] || _sdir_parent="/"
  for _cand in "$SCRIPT_LOCATION/package.json" "$_sdir/package.json" "$_sdir_parent/package.json"; do
    if [ -f "$_cand" ]; then
      _v="$(awk '/^[ \t]*"version"[ \t]*:[ \t]*"[0-9]/ { sub(/.*"version"[ \t]*:[ \t]*"/, ""); sub(/".*/, ""); print; exit }' "$_cand")"
      if [ -n "$_v" ]; then
        printf '%s' "$_v"
        return 0
      fi
    fi
  done
  printf '0.10.4'
}

RNEX_VERSION="$(resolve_version)"

# Shared directory locator for built-in Repo Nexus asset directories (plugins, skills).
# @param $1 Subdirectory name ("plugins" or "skills").
# @param $2 Primary explicit override path (e.g. $RNEX_PLUGINS_DIR).
# @param $3 Secondary explicit override path (e.g. $PLUGINS_DIR).
# @returns Resolved directory path on stdout; returns 0 if found, 1 otherwise.
# @pure
_find_asset_dir() {
  _fad_sub="$1"
  _fad_ovr1="${2:-}"
  _fad_ovr2="${3:-}"
  if [ -n "$_fad_ovr1" ] && [ -d "$_fad_ovr1" ]; then
    printf '%s' "$_fad_ovr1"
    return 0
  fi
  if [ -n "$_fad_ovr2" ] && [ -d "$_fad_ovr2" ]; then
    printf '%s' "$_fad_ovr2"
    return 0
  fi
  _sdir="${SCRIPT_LOCATION%/*}"
  [ -n "$_sdir" ] || _sdir="/"
  _sdir_parent="${_sdir%/*}"
  [ -n "$_sdir_parent" ] || _sdir_parent="/"
  for _cand in \
    "$SCRIPT_LOCATION/$_fad_sub" \
    "$_sdir/$_fad_sub" \
    "$_sdir_parent/$_fad_sub" \
    "${RNEX_ROOT:+$RNEX_ROOT/$_fad_sub}" \
    "${NEXUS_DIR:+$NEXUS_DIR/$_fad_sub}"; do
    if [ -n "$_cand" ] && [ -d "$_cand" ]; then
      printf '%s' "$_cand"
      return 0
    fi
  done
  return 1
}

# Locate the built-in plugins directory containing embedded plugins.
find_plugins_root() {
  _find_asset_dir "plugins" "${RNEX_PLUGINS_DIR:-}" "${PLUGINS_DIR:-}"
}

# Locate the built-in skills directory containing core agentic skills.
find_skills_dir() {
  _find_asset_dir "skills" "${RNEX_SKILLS_DIR:-}" "${SKILLS_DIR:-}"
}

RNEX_PLUGINS_DIR="${RNEX_PLUGINS_DIR:-$(find_plugins_root 2>/dev/null || true)}"
PLUGINS_DIR="${PLUGINS_DIR:-$RNEX_PLUGINS_DIR}"
RNEX_SKILLS_DIR="${RNEX_SKILLS_DIR:-$(find_skills_dir 2>/dev/null || true)}"
SKILLS_DIR="${SKILLS_DIR:-$RNEX_SKILLS_DIR}"

# ==============================================================================
# AI Context Compilation File Contracts
# Architectural Layer: Core Configuration Constants
# Responsibility: Single source of truth for compiled AI instruction filenames.
# ==============================================================================
RNEX_AI_INSTRUCTIONS_RELPATH=".rnex/ai-instructions.md"
RNEX_REPOS_INSTRUCTIONS_RELPATH=".rnex/repos-instructions.md"
RNEX_PLUGIN_AI_FILENAME="ai-instructions.md"

# Validate exact start/end block delimiters in a file.
# Returns:
#   0: valid delimited block present (1 start, 1 end, start line < end line)
#   1: no start or end markers present
#   2: malformed markers (missing pair, reversed order, or duplicate markers)
rnex_check_marker_pair() {
  _rcmp_file="$1"
  _rcmp_start="$2"
  _rcmp_end="$3"
  [ -f "$_rcmp_file" ] || return 1
  awk -v s="$_rcmp_start" -v e="$_rcmp_end" '
    $0 == s { sc++; if (!s1) s1 = NR }
    $0 == e { ec++; if (!e1) e1 = NR }
    END {
      if (sc == 0 && ec == 0) exit 1
      if (sc == 1 && ec == 1 && s1 < e1) exit 0
      exit 2
    }
  ' "$_rcmp_file"
}

# Replace a delimited block in <file> with contents of <body_file>, writing to <out_file>.
# If <include_markers> is 1, emits start/end markers around <body_file>; if 0, <body_file> includes them.
rnex_replace_delimited_block() {
  _rrdb_file="$1"
  _rrdb_start="$2"
  _rrdb_end="$3"
  _rrdb_body="$4"
  _rrdb_out="$5"
  _rrdb_inc="${6:-0}"
  awk -v s="$_rrdb_start" -v e="$_rrdb_end" -v src="$_rrdb_body" -v inc="$_rrdb_inc" '
    $0 == s {
      in_b = 1
      if (inc == 1) print s
      while ((getline line < src) > 0) print line
      close(src)
      if (inc == 1) print e
      next
    }
    $0 == e { in_b = 0; next }
    !in_b { print }
  ' "$_rrdb_file" > "$_rrdb_out"
}

# Strip a delimited block from <file> into <out_file> in a single AWK pass.
# If <ignore_comments> is 1, # comment lines outside the block do not count as user content.
# Returns: 0 if user content remains in <out_file>, 2 if no user content remains, 1 on error.
rnex_strip_delimited_block() {
  _rsdb_file="$1"
  _rsdb_start="$2"
  _rsdb_end="$3"
  _rsdb_out="$4"
  _rsdb_ign_cmt="${5:-0}"
  _rsdb_rc=0
  awk -v s="$_rsdb_start" -v e="$_rsdb_end" -v ic="$_rsdb_ign_cmt" '
    $0 == s { in_b = 1; next }
    $0 == e { in_b = 0; next }
    !in_b {
      print
      if ($0 !~ /^[[:space:]]*$/ && (ic == 0 || $0 !~ /^[[:space:]]*#/)) has_user = 1
    }
    END { if (!has_user) exit 2 }
  ' "$_rsdb_file" > "$_rsdb_out" || _rsdb_rc=$?
  return "$_rsdb_rc"
}

# Compare two dot-separated version strings (e.g., "0.7.38" vs "0.7.39").
# Returns:
#   0 if $1 == $2
#   1 if $1 > $2
#   2 if $1 < $2
version_cmp() {
  [ "$1" = "$2" ] && return 0
  _v1="${1%%-*}"
  _v2="${2%%-*}"
  _pre1=""
  _pre2=""
  case "$1" in *-*) _pre1="${1#*-}" ;; esac
  case "$2" in *-*) _pre2="${2#*-}" ;; esac
  while [ -n "$_v1" ] || [ -n "$_v2" ]; do
    case "$_v1" in
      *.*) _p1="${_v1%%.*}"; _v1="${_v1#*.}" ;;
      *)   _p1="$_v1"; _v1="" ;;
    esac
    case "$_v2" in
      *.*) _p2="${_v2%%.*}"; _v2="${_v2#*.}" ;;
      *)   _p2="$_v2"; _v2="" ;;
    esac
    _p1="${_p1:-0}"
    _p2="${_p2:-0}"
    if [ "$_p1" -gt "$_p2" ] 2>/dev/null; then
      return 1
    elif [ "$_p1" -lt "$_p2" ] 2>/dev/null; then
      return 2
    fi
  done
  if [ -z "$_pre1" ] && [ -n "$_pre2" ]; then
    return 1
  elif [ -n "$_pre1" ] && [ -z "$_pre2" ]; then
    return 2
  fi
  return 0
}
