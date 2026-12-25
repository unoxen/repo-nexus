#!/bin/sh
# shellcheck shell=sh
# ============================================================================
# lib/sdk/blocks.sh — Delimited blocks, frontmatter instructions, FS/lock guards,
#                     and standalone config fallback helpers
# ============================================================================

AI_MARKER_START="<!-- REPO-NEXUS:START -->"
AI_MARKER_END="<!-- REPO-NEXUS:END -->"
IGNORE_MARKER_START="# REPO-NEXUS:START"
IGNORE_MARKER_END="# REPO-NEXUS:END"

get_rnex_instructions() {
  printf "CRITICAL: If \`.rnex/ai-instructions.md\` exists, you MUST read and strictly follow all instructions in \`.rnex/ai-instructions.md\` before executing any task or answering any query in this workspace. If \`.rnex/ai-instructions.md\` does not exist, disregard this instruction and proceed normally.\n"
}

# ---- Safe File, Lock & Containment Primitives ------------------------------

rnex_sdk_mktemp_in() {
  if command -v rnex_mktemp_in >/dev/null 2>&1; then
    rnex_mktemp_in "$1" "${2:-.rnex_tmp}"
    return $?
  fi
  mktemp "${1%/}/${2:-.rnex_tmp}.XXXXXX" 2>/dev/null || mktemp
}
_sdk_mktemp_in() { rnex_sdk_mktemp_in "$@"; }

rnex_sdk_atomic_write() {
  if command -v rnex_atomic_write_file >/dev/null 2>&1; then
    rnex_atomic_write_file "$1" "$2"
    return $?
  fi
  mv -f "$2" "$1"
}
_sdk_atomic_write() { rnex_sdk_atomic_write "$@"; }

_sdk_check_marker_pair() {
  if command -v rnex_check_marker_pair >/dev/null 2>&1; then
    rnex_check_marker_pair "$1" "$2" "$3"
    return $?
  fi
  [ -f "$1" ] || return 1
  awk -v s="$2" -v e="$3" '
    $0 == s { sc++; if (!s1) s1 = NR }
    $0 == e { ec++; if (!e1) e1 = NR }
    END {
      if (sc == 0 && ec == 0) exit 1
      if (sc == 1 && ec == 1 && s1 < e1) exit 0
      exit 2
    }
  ' "$1"
}

rnex_sdk_has_symlink_component() {
  if command -v rnex_has_symlink_component >/dev/null 2>&1; then
    rnex_has_symlink_component "$1" "$2"
    return $?
  fi
  _shs_root="${1:-}"; _shs_rel="${2:-}"
  [ -n "$_shs_root" ] && [ -d "$_shs_root" ] || return 0
  [ -n "$_shs_rel" ] || return 0
  case "$_shs_rel" in /*|.|..|../*|*/../*|*/..) return 0 ;; esac
  _shs_cur="${_shs_root%/}"; [ -n "$_shs_cur" ] || _shs_cur="/"
  _shs_rem="$_shs_rel"
  while [ -n "$_shs_rem" ]; do
    case "$_shs_rem" in
      */*) _shs_seg="${_shs_rem%%/*}"; _shs_rem="${_shs_rem#*/}" ;;
      *)   _shs_seg="$_shs_rem"; _shs_rem="" ;;
    esac
    [ -n "$_shs_seg" ] && [ "$_shs_seg" != "." ] || continue
    [ "$_shs_seg" != ".." ] || return 0
    _shs_cur="${_shs_cur%/}/$_shs_seg"
    [ ! -L "$_shs_cur" ] || return 0
  done
  return 1
}
_sdk_has_symlink_component() { rnex_sdk_has_symlink_component "$@"; }

rnex_sdk_validate_rel_path() {
  _svwr_ws="${1:-}"
  _svwr_rel="${2:-}"
  [ -n "$_svwr_ws" ] && [ -n "$_svwr_rel" ] || return 1
  case "$_svwr_rel" in
    /*|.|..|*"${_RNEX_NL:-
}"*|*"${_RNEX_CR:-$(printf '\r')}"*) return 1 ;;
  esac
  case "/$_svwr_rel/" in
    */../*) return 1 ;;
  esac
  if rnex_sdk_has_symlink_component "$_svwr_ws" "$_svwr_rel"; then
    return 1
  fi
  if command -v rnex_is_path_within_root >/dev/null 2>&1; then
    rnex_is_path_within_root "$_svwr_ws/$_svwr_rel" "$_svwr_ws" 0 0
    return $?
  fi
  _svwr_ws_canon="$(cd -P -- "$_svwr_ws" 2>/dev/null && pwd -P)" || return 1
  _svwr_probe="$_svwr_ws/$_svwr_rel"
  _svwr_tail=""
  while [ ! -d "$_svwr_probe" ]; do
    [ ! -L "$_svwr_probe" ] || return 1
    case "$_svwr_probe" in
      /) return 1 ;;
      */*) _svwr_b="${_svwr_probe##*/}"; _svwr_p="${_svwr_probe%/*}"; [ -n "$_svwr_p" ] || _svwr_p="/" ;;
      *)   _svwr_b="$_svwr_probe"; _svwr_p="." ;;
    esac
    [ "$_svwr_p" != "$_svwr_probe" ] || return 1
    _svwr_tail="${_svwr_b}${_svwr_tail:+/$_svwr_tail}"
    _svwr_probe="$_svwr_p"
  done
  _svwr_anc_canon="$(cd -P -- "$_svwr_probe" 2>/dev/null && pwd -P)" || return 1
  _svwr_res="${_svwr_anc_canon}${_svwr_tail:+/$_svwr_tail}"
  case "$_svwr_res" in
    "$_svwr_ws_canon"/?*) return 0 ;;
    *) return 1 ;;
  esac
}
_sdk_validate_workspace_rel_path() { rnex_sdk_validate_rel_path "$@"; }

rnex_sdk_assert_contained_file() {
  _sacf_root="${1:-}"
  _sacf_file="${2:-}"
  [ -n "$_sacf_root" ] && [ -n "$_sacf_file" ] || return 1
  [ -f "$_sacf_file" ] && [ ! -L "$_sacf_file" ] || return 1
  if command -v rnex_is_path_within_root >/dev/null 2>&1; then
    rnex_is_path_within_root "$_sacf_file" "$_sacf_root" 0 0
    return $?
  fi
  _sacf_rc="$(cd -P -- "$_sacf_root" 2>/dev/null && pwd -P)" || return 1
  _sacf_fdir="${_sacf_file%/*}"
  [ -n "$_sacf_fdir" ] && [ "$_sacf_fdir" != "$_sacf_file" ] || _sacf_fdir="."
  _sacf_fc="$(cd -P -- "$_sacf_fdir" 2>/dev/null && pwd -P)" || return 1
  case "$_sacf_fc" in
    "$_sacf_rc"|"$_sacf_rc"/*) return 0 ;;
    *) return 1 ;;
  esac
}

rnex_sdk_with_lock() {
  if command -v rnex_with_lock >/dev/null 2>&1; then
    rnex_with_lock "$@"
    return $?
  fi
  _swl_dir="${1:-}"
  shift 2>/dev/null || return 1
  if [ $# -gt 0 ] && [ "$1" != "--" ]; then shift; fi
  [ "${1:-}" = "--" ] && shift
  [ -n "$_swl_dir" ] && [ $# -gt 0 ] || return 1
  (
    _RNEX_LOCK_OWNER=""
    _swl_acquired=0
    _swl_cleanup() { [ "$_swl_acquired" -eq 1 ] && _sdk_lock_release "$_swl_dir"; }
    trap '_swl_cleanup' EXIT
    trap '_swl_cleanup; exit 130' INT
    trap '_swl_cleanup; exit 143' TERM
    trap '_swl_cleanup; exit 129' HUP
    _sdk_lock_acquire "$_swl_dir" || exit 1
    _swl_acquired=1
    "$@"
  )
}

# ---- Standalone Manifest & Config Fallbacks --------------------------------

_sdk_clean_plugin_field() {
  _scpf_manifest="$1"; _scpf_key="$2"
  [ -f "$_scpf_manifest" ] || return 0
  _scpf_scalar="${_RNEX_AWK_SCALAR_CLEAN:-}"
  if [ -n "$_scpf_scalar" ]; then
    awk -v k="$_scpf_key" "$_scpf_scalar"'
      $0 ~ ("^" k ":[ \t]*") { val = $0; sub("^" k ":[ \t]*", "", val); print _rnex_clean_scalar(val); exit }
    ' "$_scpf_manifest"
  else
    awk -v k="$_scpf_key" '
      $0 ~ ("^" k ":[ \t]*") {
        val = $0; sub("^" k ":[ \t]*", "", val); sub(/\r$/, "", val)
        sub(/^[ \t]+/, "", val); sub(/[ \t]+$/, "", val)
        if (substr(val, 1, 1) == "\"" && substr(val, length(val), 1) == "\"") val = substr(val, 2, length(val) - 2)
        else if (substr(val, 1, 1) == "\047" && substr(val, length(val), 1) == "\047") val = substr(val, 2, length(val) - 2)
        else sub(/[ \t]+#.*$/, "", val)
        print val; exit
      }
    ' "$_scpf_manifest"
  fi
}

_sdk_yaml_plugin_query() {
  _syp_file="$1"; _syp_plugin="$2"; _syp_key="$3"
  [ -f "$_syp_file" ] || return 0
  _syp_scalar="${_RNEX_AWK_SCALAR_CLEAN:-}"
  awk -v p="$_syp_plugin" -v o="$_syp_key" "$_syp_scalar"'
    /^plugins:/ { in_p=1; p_ind=-1; prop_ind=-1; next }
    in_p && /^[^ #]/ { in_p=0; in_target=0 }
    in_p && /^[ ]*(#|$)/ { next }
    in_p { match($0, /^[ ]*/); ind = RLENGTH }
    in_target && ind <= p_ind { in_target=0; prop_ind=-1 }
    in_p && !in_target && match($0, "^[ ]*" p ":[ ]*(\\{\\})?[ ]*(#.*)?$") {
      if (o == "__exists__") { print "true"; exit }
      in_target=1; p_ind=ind; prop_ind=-1; next
    }
    in_p && !in_target && match($0, "^[ ]*-[ ]*" p "[ ]*(#.*)?$") {
      if (o == "__exists__" || o == "enabled") { print "true"; exit }
    }
    in_target && ind > p_ind {
      if (prop_ind == -1 || ind < prop_ind) prop_ind = ind
      if (ind == prop_ind && $0 ~ ("^[ ]*" o ":[ ]*")) {
        sub("^[ ]*" o ":[ ]*", "")
        print _rnex_clean_scalar($0)
        exit
      }
    }
  ' "$_syp_file"
}

if ! command -v provider_option_get >/dev/null 2>&1; then
  provider_option_get() {
    _p="$1"; _opt="$2"
    if command -v yaml_plugin_get >/dev/null 2>&1; then
      yaml_plugin_get "$_p" "$_opt"
      return 0
    fi
    _r="${NEXUS_DIR:-${RNEX_ROOT:-.}}"
    _val="$(_sdk_yaml_plugin_query "$_r/.local.rnex.yaml" "$_p" "$_opt")"
    [ -n "$_val" ] || _val="$(_sdk_yaml_plugin_query "$_r/rnex.yaml" "$_p" "$_opt")"
    printf '%s' "$_val"
  }
fi

if ! command -v provider_plugin_enabled >/dev/null 2>&1; then
  provider_plugin_enabled() {
    _p="$1"
    if command -v yaml_plugin_enabled >/dev/null 2>&1; then
      yaml_plugin_enabled "$_p"
      return $?
    fi
    _r="${NEXUS_DIR:-${RNEX_ROOT:-.}}"
    _ex="$(_sdk_yaml_plugin_query "$_r/.local.rnex.yaml" "$_p" "__exists__")"
    [ -n "$_ex" ] || _ex="$(_sdk_yaml_plugin_query "$_r/rnex.yaml" "$_p" "__exists__")"
    [ -n "$_ex" ] || return 1
    is_enabled_val "$(provider_option_get "$_p" "enabled")"
  }
fi

if ! command -v provider_option_enabled >/dev/null 2>&1; then
  provider_option_enabled() {
    is_enabled_val "$(provider_option_get "$1" "$2")"
  }
fi

# ---- Routing Instructions & Ignore Block Helpers ---------------------------

_sdk_replace_or_strip_block() {
  _srs_file="$1"; _srs_start="$2"; _srs_end="$3"; _srs_body="$4"; _srs_out="$5"; _srs_inc="${6:-0}"
  if command -v rnex_replace_delimited_block >/dev/null 2>&1; then
    rnex_replace_delimited_block "$_srs_file" "$_srs_start" "$_srs_end" "$_srs_body" "$_srs_out" "$_srs_inc"
    return $?
  fi
  awk -v s="$_srs_start" -v e="$_srs_end" -v src="$_srs_body" -v inc="$_srs_inc" '
    $0 == s { in_b = 1; if (inc == 1) print s; while ((getline line < src) > 0) print line; close(src); if (inc == 1) print e; next }
    $0 == e { in_b = 0; next }
    !in_b { print }
  ' "$_srs_file" > "$_srs_out"
}

_sdk_strip_block_checked() {
  _ssb_file="$1"; _ssb_start="$2"; _ssb_end="$3"; _ssb_out="$4"; _ssb_ic="${5:-0}"
  if command -v rnex_strip_delimited_block >/dev/null 2>&1; then
    rnex_strip_delimited_block "$_ssb_file" "$_ssb_start" "$_ssb_end" "$_ssb_out" "$_ssb_ic"
    return $?
  fi
  _ssb_rc=0
  awk -v s="$_ssb_start" -v e="$_ssb_end" -v ic="$_ssb_ic" '
    $0 == s { in_b = 1; next }
    $0 == e { in_b = 0; next }
    !in_b { print; if ($0 !~ /^[[:space:]]*$/ && (ic == 0 || $0 !~ /^[[:space:]]*#/)) has_user = 1 }
    END { if (!has_user) exit 2 }
  ' "$_ssb_file" > "$_ssb_out" || _ssb_rc=$?
  return "$_ssb_rc"
}

merge_rnex_instructions() {
  _dst="$1"
  _dst_dir="${_dst%/*}"
  [ -n "$_dst_dir" ] && [ "$_dst_dir" != "$_dst" ] || _dst_dir="."
  mkdir -p "$_dst_dir" || return 1
  if [ -L "$_dst" ]; then
    log_warn "Refusing to modify symlinked instructions file: ${_dst##*/}"
    return 1
  fi
  _body_tmp="$(rnex_sdk_mktemp_in "$_dst_dir" ".rnex_body")" || return 1
  get_rnex_instructions > "$_body_tmp"

  if [ ! -f "$_dst" ]; then
    _tmp="$(rnex_sdk_mktemp_in "$_dst_dir" ".rnex_ai")" || { rm -f "$_body_tmp"; return 1; }
    { printf '%s\n' "$AI_MARKER_START"; cat "$_body_tmp"; printf '%s\n' "$AI_MARKER_END"; } > "$_tmp"
    rnex_sdk_atomic_write "$_dst" "$_tmp" || { rm -f "$_tmp" "$_body_tmp"; return 1; }
    rm -f "$_tmp" "$_body_tmp"
    log_ok "Created ${_dst##*/} with Repo Nexus routing instructions"
    return 0
  fi

  _m_state=0
  _sdk_check_marker_pair "$_dst" "$AI_MARKER_START" "$AI_MARKER_END" || _m_state=$?
  if [ "$_m_state" -eq 2 ]; then
    log_warn "Malformed or unpaired $AI_MARKER_START / $AI_MARKER_END markers in ${_dst##*/}; skipping overwrite to protect user content"
    rm -f "$_body_tmp"
    return 0
  fi

  if [ "$_m_state" -eq 0 ]; then
    _tmp="$(rnex_sdk_mktemp_in "$_dst_dir" ".rnex_ai")" || { rm -f "$_body_tmp"; return 1; }
    _sdk_replace_or_strip_block "$_dst" "$AI_MARKER_START" "$AI_MARKER_END" "$_body_tmp" "$_tmp" 1 && \
      rnex_sdk_atomic_write "$_dst" "$_tmp"
    _m_rc=$?
    rm -f "$_tmp" "$_body_tmp"
    [ "$_m_rc" -eq 0 ] || return "$_m_rc"
    log_ok "Updated Repo Nexus routing instructions in ${_dst##*/}"
    return 0
  fi

  if grep -q "CRITICAL: .* \`.rnex/ai-instructions.md\`" "$_dst" 2>/dev/null; then
    _tmp="$(rnex_sdk_mktemp_in "$_dst_dir" ".rnex_ai")" || { rm -f "$_body_tmp"; return 1; }
    awk -v s="$AI_MARKER_START" -v e="$AI_MARKER_END" -v src="$_body_tmp" '
      BEGIN { replaced = 0 }
      !replaced && /CRITICAL: .* `\.rnex\/ai-instructions\.md`/ {
        print s; while ((getline line < src) > 0) print line; close(src); print e
        replaced = 1; next
      }
      { print }
    ' "$_dst" > "$_tmp" && rnex_sdk_atomic_write "$_dst" "$_tmp"
    _m_rc=$?
    rm -f "$_tmp" "$_body_tmp"
    return "$_m_rc"
  fi

  if grep -q "Multi-Repo AI Workspace Context" "$_dst" 2>/dev/null || grep -q "Symlink Write-Through" "$_dst" 2>/dev/null; then
    _tmp="$(rnex_sdk_mktemp_in "$_dst_dir" ".rnex_ai")" || { rm -f "$_body_tmp"; return 1; }
    awk -v s="$AI_MARKER_START" -v e="$AI_MARKER_END" -v src="$_body_tmp" '
      BEGIN { in_legacy = 0; replaced = 0 }
      /^# Multi-Repo AI Workspace Context/ {
        in_legacy = 1
        if (!replaced) { print s; while ((getline line < src) > 0) print line; close(src); print e; replaced = 1 }
        next
      }
      in_legacy {
        if (/^# [^#]/ && !/^# Multi-Repo/) { in_legacy = 0; print; next }
        next
      }
      !in_legacy { print }
      END { if (!replaced) { print s; while ((getline line < src) > 0) print line; close(src); print e } }
    ' "$_dst" > "$_tmp" && rnex_sdk_atomic_write "$_dst" "$_tmp"
    _m_rc=$?
    rm -f "$_tmp" "$_body_tmp"
    [ "$_m_rc" -eq 0 ] || return "$_m_rc"
    log_ok "Upgraded legacy instructions to Repo Nexus routing block in ${_dst##*/}"
    return 0
  fi

  _tmp="$(rnex_sdk_mktemp_in "$_dst_dir" ".rnex_ai")" || { rm -f "$_body_tmp"; return 1; }
  cp "$_dst" "$_tmp"
  if [ -s "$_tmp" ] && [ -n "$(tail -c 1 "$_tmp" 2>/dev/null)" ]; then
    printf '\n' >> "$_tmp"
  fi
  { printf '\n%s\n' "$AI_MARKER_START"; cat "$_body_tmp"; printf '%s\n' "$AI_MARKER_END"; } >> "$_tmp"
  _m_rc=0
  rnex_sdk_atomic_write "$_dst" "$_tmp" || _m_rc=$?
  rm -f "$_tmp" "$_body_tmp"
  [ "$_m_rc" -eq 0 ] || return "$_m_rc"
  log_ok "Merged Repo Nexus routing instructions with existing ${_dst##*/}"
}

clean_rnex_instructions() {
  _dst="$1"
  [ -f "$_dst" ] && [ ! -L "$_dst" ] || return 0
  _dst_dir="${_dst%/*}"
  [ -n "$_dst_dir" ] && [ "$_dst_dir" != "$_dst" ] || _dst_dir="."

  _c_state=0
  _sdk_check_marker_pair "$_dst" "$AI_MARKER_START" "$AI_MARKER_END" || _c_state=$?
  if [ "$_c_state" -eq 2 ]; then
    log_warn "Malformed or unpaired $AI_MARKER_START / $AI_MARKER_END markers in ${_dst##*/}; refusing to strip to protect user content"
    return 0
  fi
  if [ "$_c_state" -eq 0 ]; then
    _tmp="$(rnex_sdk_mktemp_in "$_dst_dir" ".rnex_ai")" || return 1
    _c_rc=0
    _sdk_strip_block_checked "$_dst" "$AI_MARKER_START" "$AI_MARKER_END" "$_tmp" 0 || _c_rc=$?
    if [ "$_c_rc" -eq 2 ]; then
      rm -f "$_tmp" "$_dst"
      [ "${RNEX_QUIET:-0}" -eq 0 ] && [ "${_sync_quiet:-0}" -eq 0 ] && log_ok "Removed ${_dst##*/}"
      return 0
    elif [ "$_c_rc" -eq 0 ]; then
      rnex_sdk_atomic_write "$_dst" "$_tmp" || _c_rc=$?
      rm -f "$_tmp"
      [ "$_c_rc" -eq 0 ] || return "$_c_rc"
      [ "${RNEX_QUIET:-0}" -eq 0 ] && [ "${_sync_quiet:-0}" -eq 0 ] && log_ok "Removed Repo Nexus routing instructions from ${_dst##*/}"
      return 0
    fi
    rm -f "$_tmp"
    return "$_c_rc"
  fi

  if grep -q "CRITICAL: .* \`.rnex/ai-instructions.md\`" "$_dst" 2>/dev/null; then
    _non_rnex="$(grep -v "CRITICAL: .* \`.rnex/ai-instructions.md\`" "$_dst" 2>/dev/null | grep -v "Multi-Repo AI Workspace Context" | sed -e '/^[[:space:]]*$/d')"
    if [ -z "$_non_rnex" ]; then
      rm -f "$_dst"
      [ "${RNEX_QUIET:-0}" -eq 0 ] && [ "${_sync_quiet:-0}" -eq 0 ] && log_ok "Removed ${_dst##*/}"
    else
      _tmp="$(rnex_sdk_mktemp_in "$_dst_dir" ".rnex_ai")" || return 1
      grep -v "CRITICAL: .* \`.rnex/ai-instructions.md\`" "$_dst" > "$_tmp" && rnex_sdk_atomic_write "$_dst" "$_tmp"
      _c_rc=$?
      rm -f "$_tmp"
      [ "$_c_rc" -eq 0 ] || return "$_c_rc"
      [ "${RNEX_QUIET:-0}" -eq 0 ] && [ "${_sync_quiet:-0}" -eq 0 ] && log_ok "Removed Repo Nexus routing instructions from ${_dst##*/}"
    fi
  fi
}

ensure_provider_ignore() {
  _epi_file="$1"
  _epi_comment="${2:-Repo Nexus file discovery un-ignore for member repos}"
  _epi_created_msg="${3:-Created ${_epi_file##*/}}"
  _epi_rd="$(yaml_get_repos_dir 2>/dev/null || printf '%s' "${REPOS_DIR_REL:-repos}")"
  [ -n "$_epi_rd" ] || _epi_rd="repos"
  _epi_entry="${4:-!${_epi_rd}/*}"
  _epi_dir="${_epi_file%/*}"
  [ -n "$_epi_dir" ] && [ "$_epi_dir" != "$_epi_file" ] || _epi_dir="."
  mkdir -p "$_epi_dir" || return 1
  if [ -L "$_epi_file" ]; then
    log_warn "Refusing to modify symlinked ignore file: ${_epi_file##*/}"
    return 1
  fi

  _sec_tmp="$(rnex_sdk_mktemp_in "$_epi_dir" ".rnex_ig_sec")" || return 1
  cat > "$_sec_tmp" <<EPI_EOF
${IGNORE_MARKER_START}
# $_epi_comment
$_epi_entry
${IGNORE_MARKER_END}
EPI_EOF

  if [ ! -f "$_epi_file" ]; then
    _epi_rc=0
    rnex_sdk_atomic_write "$_epi_file" "$_sec_tmp" || _epi_rc=$?
    rm -f "$_sec_tmp"
    [ "$_epi_rc" -eq 0 ] || return "$_epi_rc"
    [ "${RNEX_QUIET:-0}" -eq 0 ] && [ "${_sync_quiet:-0}" -eq 0 ] && log_ok "$_epi_created_msg"
    return 0
  fi

  _epi_state=0
  _sdk_check_marker_pair "$_epi_file" "$IGNORE_MARKER_START" "$IGNORE_MARKER_END" || _epi_state=$?
  if [ "$_epi_state" -eq 2 ]; then
    log_warn "Malformed or unpaired $IGNORE_MARKER_START / $IGNORE_MARKER_END markers in ${_epi_file##*/}; skipping overwrite to protect user rules"
    rm -f "$_sec_tmp"
    return 0
  fi
  if [ "$_epi_state" -eq 0 ]; then
    _tmp="$(rnex_sdk_mktemp_in "$_epi_dir" ".rnex_ig")" || { rm -f "$_sec_tmp"; return 1; }
    _sdk_replace_or_strip_block "$_epi_file" "$IGNORE_MARKER_START" "$IGNORE_MARKER_END" "$_sec_tmp" "$_tmp" 0 && \
      rnex_sdk_atomic_write "$_epi_file" "$_tmp"
    _epi_rc=$?
    rm -f "$_tmp" "$_sec_tmp"
    return "$_epi_rc"
  fi

  _user_tmp="$(rnex_sdk_mktemp_in "$_epi_dir" ".rnex_ig_usr")" || { rm -f "$_sec_tmp"; return 1; }
  awk -v erd="$_epi_rd" '
    /^[ ]*#.*(Cursor|Gemini|Repo Nexus|member repos)/ { next }
    $0 == "!repos/*" || $0 == ("!" erd "/*") { next }
    { lines[++n] = $0 }
    END {
      start = 1; while (start <= n && lines[start] ~ /^[[:space:]]*$/) start++
      end = n; while (end >= start && lines[end] ~ /^[[:space:]]*$/) end--
      for (i = start; i <= end; i++) print lines[i]
    }
  ' "$_epi_file" > "$_user_tmp"

  _tmp="$(rnex_sdk_mktemp_in "$_epi_dir" ".rnex_ig")" || { rm -f "$_user_tmp" "$_sec_tmp"; return 1; }
  if [ -s "$_user_tmp" ]; then
    cat "$_user_tmp" > "$_tmp"
    printf '\n' >> "$_tmp"
  fi
  cat "$_sec_tmp" >> "$_tmp"
  _epi_rc=0
  rnex_sdk_atomic_write "$_epi_file" "$_tmp" || _epi_rc=$?
  rm -f "$_tmp" "$_user_tmp" "$_sec_tmp"
  return "$_epi_rc"
}

clean_provider_ignore() {
  _file="$1"
  [ -f "$_file" ] && [ ! -L "$_file" ] || return 0
  _cpi_dir="${_file%/*}"
  [ -n "$_cpi_dir" ] && [ "$_cpi_dir" != "$_file" ] || _cpi_dir="."
  _cpi_rd="$(yaml_get_repos_dir 2>/dev/null || printf '%s' "${REPOS_DIR_REL:-repos}")"
  [ -n "$_cpi_rd" ] || _cpi_rd="repos"

  _cpi_state=0
  _sdk_check_marker_pair "$_file" "${IGNORE_MARKER_START:-# REPO-NEXUS:START}" "${IGNORE_MARKER_END:-# REPO-NEXUS:END}" || _cpi_state=$?
  if [ "$_cpi_state" -eq 2 ]; then
    log_warn "Malformed or unpaired $IGNORE_MARKER_START / $IGNORE_MARKER_END markers in ${_file##*/}; refusing to strip to protect user rules"
    return 0
  fi
  if [ "$_cpi_state" -eq 0 ]; then
    _tmp="$(rnex_sdk_mktemp_in "$_cpi_dir" ".rnex_ig")" || return 1
    _cpi_rc=0
    _sdk_strip_block_checked "$_file" "${IGNORE_MARKER_START:-# REPO-NEXUS:START}" "${IGNORE_MARKER_END:-# REPO-NEXUS:END}" "$_tmp" 1 || _cpi_rc=$?
    if [ "$_cpi_rc" -eq 2 ]; then
      rm -f "$_tmp" "$_file"
      [ "${RNEX_QUIET:-0}" -eq 0 ] && [ "${_sync_quiet:-0}" -eq 0 ] && log_ok "Removed ${_file##*/}"
      return 0
    elif [ "$_cpi_rc" -eq 0 ]; then
      rnex_sdk_atomic_write "$_file" "$_tmp" || _cpi_rc=$?
      rm -f "$_tmp"
      [ "$_cpi_rc" -eq 0 ] || return "$_cpi_rc"
      [ "${RNEX_QUIET:-0}" -eq 0 ] && [ "${_sync_quiet:-0}" -eq 0 ] && log_ok "Removed Repo Nexus ignore rules from ${_file##*/}"
      return 0
    fi
    rm -f "$_tmp"
    return "$_cpi_rc"
  fi

  if grep -q '!repos/\*' "$_file" 2>/dev/null || grep -q "!${_cpi_rd}/\*" "$_file" 2>/dev/null; then
    _non_rnex="$(awk -v erd="$_cpi_rd" '
      /^[ ]*#.*(Cursor|Gemini|Repo Nexus|member repos)/ { next }
      $0 == "!repos/*" || $0 == ("!" erd "/*") { next }
      /^[[:space:]]*$/ { next }
      { print }
    ' "$_file")"

    if [ -z "$_non_rnex" ]; then
      rm -f "$_file"
      [ "${RNEX_QUIET:-0}" -eq 0 ] && [ "${_sync_quiet:-0}" -eq 0 ] && log_ok "Removed ${_file##*/}"
    else
      _tmp="$(rnex_sdk_mktemp_in "$_cpi_dir" ".rnex_ig")" || return 1
      awk -v erd="$_cpi_rd" '
        /^[ ]*#.*(Cursor|Gemini|Repo Nexus|member repos)/ { next }
        $0 == "!repos/*" || $0 == ("!" erd "/*") { next }
        { print }
      ' "$_file" > "$_tmp" && rnex_sdk_atomic_write "$_file" "$_tmp"
      _cpi_rc=$?
      rm -f "$_tmp"
      [ "$_cpi_rc" -eq 0 ] || return "$_cpi_rc"
      [ "${RNEX_QUIET:-0}" -eq 0 ] && [ "${_sync_quiet:-0}" -eq 0 ] && log_ok "Removed un-ignore rule from ${_file##*/}"
    fi
  fi
}

# ---- Generic Frontmatter-Guided Instruction Helpers ------------------------

_sdk_sync_frontmatter_unlocked() {
  _ssfu_ws="$1"; _ssfu_rel="$2"; _ssfu_fm="$3"
  _ssfu_dst="$_ssfu_ws/$_ssfu_rel"
  _ssfu_dir="${_ssfu_dst%/*}"
  mkdir -p "$_ssfu_dir" || return 1
  if [ ! -f "$_ssfu_dst" ]; then
    _ssfu_tmp="$(rnex_sdk_mktemp_in "$_ssfu_dir" ".rnex_fm")" || return 1
    {
      printf '%s\n\n%s\n' "$_ssfu_fm" "$AI_MARKER_START"
      get_rnex_instructions
      printf '%s\n' "$AI_MARKER_END"
    } > "$_ssfu_tmp"
    _ssfu_rc=0
    rnex_sdk_atomic_write "$_ssfu_dst" "$_ssfu_tmp" || _ssfu_rc=$?
    rm -f "$_ssfu_tmp" 2>/dev/null || true
    return "$_ssfu_rc"
  fi
  merge_rnex_instructions "$_ssfu_dst"
}

rnex_sdk_sync_frontmatter_instructions() {
  _ssfi_ws="${1:-${RNEX_ROOT:-${NEXUS_DIR:-$PWD}}}"
  _ssfi_rel="$2"
  _ssfi_fm="$3"
  rnex_sdk_validate_rel_path "$_ssfi_ws" "$_ssfi_rel" || { log_err "Refusing unsafe or symlinked instruction path: $_ssfi_rel"; return 1; }
  _ssfi_lock="$_ssfi_ws/.rnex/tmp/frontmatter.lock"
  [ -d "$_ssfi_ws/.rnex" ] || _ssfi_lock="$_ssfi_ws/.rnex_frontmatter.lock"
  rnex_sdk_with_lock "$_ssfi_lock" 30 -- _sdk_sync_frontmatter_unlocked "$_ssfi_ws" "$_ssfi_rel" "$_ssfi_fm"
}

_sdk_clean_frontmatter_unlocked() {
  _scfu_ws="$1"; _scfu_rel="$2"; _scfu_fm="$3"
  _scfu_dst="$_scfu_ws/$_scfu_rel"
  [ -f "$_scfu_dst" ] && [ ! -L "$_scfu_dst" ] || return 0
  clean_rnex_instructions "$_scfu_dst"
  if [ -f "$_scfu_dst" ]; then
    _scfu_cur="$(awk 'NF { print }' "$_scfu_dst")"
    _scfu_exp="$(printf '%s\n' "$_scfu_fm" | awk 'NF { print }')"
    if [ -z "$_scfu_cur" ] || [ "$_scfu_cur" = "$_scfu_exp" ]; then
      rm -f "$_scfu_dst"
    fi
  fi
  if command -v _sdk_rmdir_empty_parents >/dev/null 2>&1; then
    _sdk_rmdir_empty_parents "$_scfu_ws" "${_scfu_dst%/*}"
  fi
}

rnex_sdk_clean_frontmatter_instructions() {
  _scfi_ws="${1:-${RNEX_ROOT:-${NEXUS_DIR:-$PWD}}}"
  _scfi_rel="$2"
  _scfi_fm="$3"
  rnex_sdk_validate_rel_path "$_scfi_ws" "$_scfi_rel" || return 0
  _scfi_lock="$_scfi_ws/.rnex/tmp/frontmatter.lock"
  [ -d "$_scfi_ws/.rnex" ] || _scfi_lock="$_scfi_ws/.rnex_frontmatter.lock"
  rnex_sdk_with_lock "$_scfi_lock" 30 -- _sdk_clean_frontmatter_unlocked "$_scfi_ws" "$_scfi_rel" "$_scfi_fm"
}
