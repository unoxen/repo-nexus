#!/bin/sh
# shellcheck shell=sh
# ============================================================================
# lib/sdk.sh — Repo Nexus Plugin & Skill SDK (Single Source of Truth)
# ============================================================================
# Provides reusable helpers for plugin hooks and core synchronization:
#   - Delimited instruction block merge & cleanup
#   - Ignore-file (!repos/*) provisioning & cleanup
#   - User skill & agent registration and cleanup
#   - JSON lifecycle hook (Claude settings.json / Agents hooks.json) management
#   - Standalone fallback configuration readers when invoked outside rnex CLI
# ============================================================================

# ---- Standalone Bootstrap (when invoked via env -i outside rnex CLI) -------

if [ -n "${NEXUS_DIR:-}" ]; then
  export RNEX_ROOT="${RNEX_ROOT:-$NEXUS_DIR}"
fi

if ! command -v log_ok >/dev/null 2>&1 || ! command -v rnex_lock_acquire >/dev/null 2>&1 || ! command -v rnex_has_symlink_component >/dev/null 2>&1; then
  if [ -z "${RNEX_ROOT:-}" ]; then
    if [ -n "${NEXUS_DIR:-}" ]; then
      RNEX_ROOT="$NEXUS_DIR"
    else
      _sdk_curr="$(pwd -P 2>/dev/null || pwd)"
      while [ -n "$_sdk_curr" ] && [ "$_sdk_curr" != "/" ]; do
        if [ -f "$_sdk_curr/rnex.yaml" ] || [ -f "$_sdk_curr/.rnex.yaml" ]; then
          RNEX_ROOT="$_sdk_curr"
          break
        fi
        _sdk_curr="$(dirname -- "$_sdk_curr")"
      done
      if [ -z "${RNEX_ROOT:-}" ]; then
        case "$0" in
          -*) RNEX_ROOT="$(pwd -P 2>/dev/null || pwd)" ;;
          *)  RNEX_ROOT="$(if cd -- "$(dirname -- "$0")/../.." 2>/dev/null; then pwd -P; else pwd; fi)" ;;
        esac
      fi
    fi
  fi
  export RNEX_ROOT
  if [ -z "${RNEX_LIB_DIR:-}" ] || [ ! -d "${RNEX_LIB_DIR:-}" ]; then
    _sdk_self_dir=""
    case "$0" in
      -*) ;;
      *) _sdk_self_dir="$(dirname -- "$0")" ;;
    esac
    _sdk_bin_dir=""
    if command -v rnex >/dev/null 2>&1; then
      _sdk_bin_dir="$(dirname -- "$(command -v rnex)")"
    fi
    for _sdk_cand in \
      "${RNEX_INSTALL_DIR:+$RNEX_INSTALL_DIR/lib}" \
      "${_sdk_bin_dir:+$_sdk_bin_dir/lib}" \
      "${_sdk_bin_dir:+$_sdk_bin_dir/../lib}" \
      "${_sdk_bin_dir:+$_sdk_bin_dir/../share/repo-nexus/lib}" \
      "$HOME/.local/share/repo-nexus/lib" \
      "${_sdk_self_dir:+$_sdk_self_dir/../lib}" \
      "${_sdk_self_dir:+$_sdk_self_dir/../../lib}" \
      "${_sdk_self_dir:+$_sdk_self_dir/../../../lib}" \
      "${_sdk_self_dir:+$_sdk_self_dir/../../../../lib}" \
      "$RNEX_ROOT/lib"; do
      if [ -n "$_sdk_cand" ] && [ -d "$_sdk_cand" ] && [ -f "$_sdk_cand/core.sh" ]; then
        RNEX_LIB_DIR="$(cd -- "$_sdk_cand" 2>/dev/null && pwd -P)"
        export RNEX_LIB_DIR
        break
      fi
    done
  fi
  if [ -n "${RNEX_LIB_DIR:-}" ] && [ -f "$RNEX_LIB_DIR/core.sh" ]; then
    if ! command -v rnex_lock_acquire >/dev/null 2>&1; then
      # shellcheck source=/dev/null
      . "$RNEX_LIB_DIR/core.sh" 2>/dev/null || true
    fi
    if ! command -v rnex_yaml_has_path >/dev/null 2>&1 && [ -f "$RNEX_LIB_DIR/yaml.sh" ]; then
      # shellcheck source=/dev/null
      . "$RNEX_LIB_DIR/yaml.sh" 2>/dev/null || true
    fi
    if ! command -v rnex_has_symlink_component >/dev/null 2>&1 && [ -f "$RNEX_LIB_DIR/workspace.sh" ]; then
      # shellcheck source=/dev/null
      . "$RNEX_LIB_DIR/workspace.sh" 2>/dev/null || true
    fi
    if ! command -v repo_is_readonly >/dev/null 2>&1 && [ -f "$RNEX_LIB_DIR/repos.sh" ]; then
      # shellcheck source=/dev/null
      . "$RNEX_LIB_DIR/repos.sh" 2>/dev/null || true
    fi
  fi
fi

if [ -n "${RNEX_LIB_DIR:-}" ]; then
  if ! command -v rnex_yaml_has_path >/dev/null 2>&1 && [ -f "$RNEX_LIB_DIR/yaml.sh" ]; then
    # shellcheck source=/dev/null
    . "$RNEX_LIB_DIR/yaml.sh" 2>/dev/null || true
  fi
  if ! command -v repo_is_readonly >/dev/null 2>&1 && [ -f "$RNEX_LIB_DIR/repos.sh" ]; then
    # shellcheck source=/dev/null
    . "$RNEX_LIB_DIR/repos.sh" 2>/dev/null || true
  fi
fi

# Export workspace repos directory variables for subshells, plugins, and hooks
if command -v yaml_get_repos_dir >/dev/null 2>&1; then
  RNEX_REPOS_DIR="$(yaml_get_repos_dir 2>/dev/null || printf 'repos')"
else
  RNEX_REPOS_DIR="${REPOS_DIR_REL:-repos}"
fi
[ -n "$RNEX_REPOS_DIR" ] || RNEX_REPOS_DIR="repos"
export RNEX_REPOS_DIR
REPOS_DIR="${REPOS_DIR:-${RNEX_ROOT:-.}/$RNEX_REPOS_DIR}"
export REPOS_DIR

# Minimal logging & boolean fallbacks if lib/core.sh is not present on disk
if ! command -v log_ok >/dev/null 2>&1; then
  log_ok()   { [ "${RNEX_QUIET:-0}" -eq 1 ] || [ "${_sync_quiet:-0}" -eq 1 ] && return 0; printf '[✓] %s\n' "$1"; }
  log_warn() { [ "${RNEX_QUIET:-0}" -eq 1 ] || [ "${_sync_quiet:-0}" -eq 1 ] && return 0; printf '[!] %s\n' "$1"; }
  log_err()  { printf '[✗] %s\n' "$1" >&2; }
  log_info() { [ "${RNEX_QUIET:-0}" -eq 1 ] || [ "${_sync_quiet:-0}" -eq 1 ] && return 0; printf '[i] %s\n' "$1"; }
  log_dim()  { [ "${RNEX_QUIET:-0}" -eq 1 ] || [ "${_sync_quiet:-0}" -eq 1 ] && return 0; printf '    %s\n' "$1"; }
fi

if ! command -v is_enabled_val >/dev/null 2>&1; then
  is_enabled_val() {
    _iev="$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')"
    case "$_iev" in
      false|no|0|disabled|off|none) return 1 ;;
      *) return 0 ;;
    esac
  }
fi

# Shared quote-aware POSIX awk scalar helper for standalone manifest/config queries.
_SDK_AWK_SCALAR_FN='
function _sdk_clean_scalar(s,   i, ch, q, out, n, body, j, c2, res) {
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

_sdk_clean_plugin_field() {
  _scpf_manifest="$1"
  _scpf_key="$2"
  [ -f "$_scpf_manifest" ] || return 0
  awk -v k="$_scpf_key" "$_SDK_AWK_SCALAR_FN"'
    $0 ~ ("^" k ":[ \t]*") {
      val = $0
      sub("^" k ":[ \t]*", "", val)
      print _sdk_clean_scalar(val)
      exit
    }
  ' "$_scpf_manifest"
}

if [ -z "${RNEX_PROVIDER_SKILL_DIRS:-}" ] && [ -n "${RNEX_ROOT:-}" ] && [ -d "${RNEX_ROOT:-}" ]; then
  _sdk_dirs=""
  if command -v get_active_provider_skill_dirs >/dev/null 2>&1; then
    _sdk_dirs="$(get_active_provider_skill_dirs 2>/dev/null || true)"
  fi
  if [ -z "$_sdk_dirs" ]; then
    for _sdk_proot in \
      "${RNEX_PLUGINS_DIR:-}" \
      "${SCRIPT_LOCATION:+$SCRIPT_LOCATION/plugins}" \
      "$RNEX_ROOT/plugins" \
      "$RNEX_ROOT/.rnex/plugins"; do
      [ -n "$_sdk_proot" ] && [ -d "$_sdk_proot" ] || continue
      for _sdk_pdir in "$_sdk_proot"/*; do
        [ -d "$_sdk_pdir" ] && [ -f "$_sdk_pdir/plugin.yaml" ] || continue
        _sdk_sdir="$(_sdk_clean_plugin_field "$_sdk_pdir/plugin.yaml" "skill_dir" 2>/dev/null || true)"
        [ -n "$_sdk_sdir" ] || continue
        case "$_sdk_sdir" in
          /*|.|..|../*|*/../*|*/..) continue ;;
        esac
        case " $_sdk_dirs " in
          *" $_sdk_sdir "*) continue ;;
        esac
        _sdk_parent="${_sdk_sdir%/*}"
        if [ -d "$RNEX_ROOT/$_sdk_sdir" ] || { [ "$_sdk_parent" != "$_sdk_sdir" ] && [ "$_sdk_parent" != ".github" ] && [ -d "$RNEX_ROOT/$_sdk_parent" ]; }; then
          _sdk_dirs="${_sdk_dirs:+$_sdk_dirs }$_sdk_sdir"
        fi
      done
    done
  fi
  export RNEX_PROVIDER_SKILL_DIRS="$_sdk_dirs"
fi

# ---- Standalone Config Fallback Readers (when lib/yaml.sh is not loaded) ---

_sdk_yaml_plugin_query() {
  _syp_file="$1"; _syp_plugin="$2"; _syp_key="$3"
  [ -f "$_syp_file" ] || return 0
  awk -v p="$_syp_plugin" -v o="$_syp_key" "$_SDK_AWK_SCALAR_FN"'
    /^plugins:/ { in_p=1; p_ind=-1; prop_ind=-1; next }
    in_p && /^[^ #]/ { in_p=0; in_target=0 }
    in_p && /^[ ]*(#|$)/ { next }
    in_p {
      match($0, /^[ ]*/)
      ind = RLENGTH
    }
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
        print _sdk_clean_scalar($0)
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
    _p="$1"; _opt="$2"
    is_enabled_val "$(provider_option_get "$_p" "$_opt")"
  }
fi

if ! command -v provider_hooks_list >/dev/null 2>&1; then
  provider_hooks_list() {
    _p="$1"
    if command -v yaml_list_plugin_hooks >/dev/null 2>&1; then
      yaml_list_plugin_hooks "$_p"
    fi
  }
fi

if ! command -v provider_hook_commands >/dev/null 2>&1; then
  provider_hook_commands() {
    _p="$1"; _ev="$2"
    if command -v yaml_get_plugin_hook_commands >/dev/null 2>&1; then
      yaml_get_plugin_hook_commands "$_p" "$_ev"
    fi
  }
fi

# ---- Routing Instructions Block Management ---------------------------------

AI_MARKER_START="<!-- REPO-NEXUS:START -->"
AI_MARKER_END="<!-- REPO-NEXUS:END -->"

# Emit the single critical routing directive for initial provider instruction files.
# All detailed execution rules, constraints, and workspace context reside in .rnex/ai-instructions.md.
get_rnex_instructions() {
  printf "CRITICAL: If \`.rnex/ai-instructions.md\` exists, you MUST read and strictly follow all instructions in \`.rnex/ai-instructions.md\` before executing any task or answering any query in this workspace. If \`.rnex/ai-instructions.md\` does not exist, disregard this instruction and proceed normally.\n"
}

# Safely merge delimited Repo Nexus routing instructions (<!-- REPO-NEXUS:START -->)
# into an AI context file (e.g. AGENTS.md, CLAUDE.md), preserving any existing user content.
_sdk_mktemp_in() {
  if command -v rnex_mktemp_in >/dev/null 2>&1; then
    rnex_mktemp_in "$1" "${2:-.rnex_tmp}"
    return $?
  fi
  mktemp "${1%/}/${2:-.rnex_tmp}.XXXXXX" 2>/dev/null || mktemp
}

_sdk_atomic_write() {
  if command -v rnex_atomic_write_file >/dev/null 2>&1; then
    rnex_atomic_write_file "$1" "$2"
    return $?
  fi
  mv -f "$2" "$1"
}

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

_sdk_has_symlink_component() {
  if command -v rnex_has_symlink_component >/dev/null 2>&1; then
    rnex_has_symlink_component "$1" "$2"
    return $?
  fi
  _shs_root="${1:-}"
  _shs_rel="${2:-}"
  [ -n "$_shs_root" ] && [ -d "$_shs_root" ] || return 0
  [ -n "$_shs_rel" ] || return 0
  case "$_shs_rel" in
    /*|.|..|../*|*/../*|*/..) return 0 ;;
  esac
  _shs_cur="${_shs_root%/}"
  [ -n "$_shs_cur" ] || _shs_cur="/"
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

merge_rnex_instructions() {
  _dst="$1"
  _dst_dir="$(dirname -- "$_dst")"
  mkdir -p "$_dst_dir" || return 1
  if [ -L "$_dst" ]; then
    log_warn "Refusing to modify symlinked instructions file: $(basename -- "$_dst")"
    return 1
  fi
  _body_tmp="$(_sdk_mktemp_in "$_dst_dir" ".rnex_body")" || return 1
  get_rnex_instructions > "$_body_tmp"

  if [ ! -f "$_dst" ]; then
    _tmp="$(_sdk_mktemp_in "$_dst_dir" ".rnex_ai")" || { rm -f "$_body_tmp"; return 1; }
    {
      printf '%s\n' "$AI_MARKER_START"
      cat "$_body_tmp"
      printf '%s\n' "$AI_MARKER_END"
    } > "$_tmp"
    _sdk_atomic_write "$_dst" "$_tmp" || { rm -f "$_tmp" "$_body_tmp"; return 1; }
    rm -f "$_tmp" "$_body_tmp"
    log_ok "Created $(basename "$_dst") with Repo Nexus routing instructions"
    return 0
  fi

  _m_state=0
  _sdk_check_marker_pair "$_dst" "$AI_MARKER_START" "$AI_MARKER_END" || _m_state=$?
  if [ "$_m_state" -eq 2 ]; then
    log_warn "Malformed or unpaired $AI_MARKER_START / $AI_MARKER_END markers in $(basename "$_dst"); skipping overwrite to protect user content"
    rm -f "$_body_tmp"
    return 0
  fi

  # Case 1: Valid START and END delimiters exist -> update the block in-place
  if [ "$_m_state" -eq 0 ]; then
    _tmp="$(_sdk_mktemp_in "$_dst_dir" ".rnex_ai")" || { rm -f "$_body_tmp"; return 1; }
    awk -v s="$AI_MARKER_START" -v e="$AI_MARKER_END" -v src="$_body_tmp" '
      $0 == s {
        in_b = 1
        print s
        while ((getline line < src) > 0) print line
        close(src)
        next
      }
      $0 == e {
        in_b = 0
        print e
        next
      }
      !in_b { print }
    ' "$_dst" > "$_tmp" && _sdk_atomic_write "$_dst" "$_tmp"
    _m_rc=$?
    rm -f "$_tmp" "$_body_tmp"
    [ "$_m_rc" -eq 0 ] || return "$_m_rc"
    log_ok "Updated Repo Nexus routing instructions in $(basename "$_dst")"
    return 0
  fi

  if grep -q "CRITICAL: .* \`.rnex/ai-instructions.md\`" "$_dst" 2>/dev/null; then
    _tmp="$(_sdk_mktemp_in "$_dst_dir" ".rnex_ai")" || { rm -f "$_body_tmp"; return 1; }
    awk -v s="$AI_MARKER_START" -v e="$AI_MARKER_END" -v src="$_body_tmp" '
      BEGIN { replaced = 0 }
      !replaced && /CRITICAL: .* `\.rnex\/ai-instructions\.md`/ {
        print s
        while ((getline line < src) > 0) print line
        close(src)
        print e
        replaced = 1
        next
      }
      { print }
    ' "$_dst" > "$_tmp" && _sdk_atomic_write "$_dst" "$_tmp"
    _m_rc=$?
    rm -f "$_tmp" "$_body_tmp"
    return "$_m_rc"
  fi

  # Case 2: If no delimiters, check for legacy un-delimited Repo Nexus block
  if grep -q "Multi-Repo AI Workspace Context" "$_dst" 2>/dev/null || grep -q "Symlink Write-Through" "$_dst" 2>/dev/null; then
    _tmp="$(_sdk_mktemp_in "$_dst_dir" ".rnex_ai")" || { rm -f "$_body_tmp"; return 1; }
    awk -v s="$AI_MARKER_START" -v e="$AI_MARKER_END" -v src="$_body_tmp" '
      BEGIN { in_legacy = 0; replaced = 0 }
      /^# Multi-Repo AI Workspace Context/ {
        in_legacy = 1
        if (!replaced) {
          print s
          while ((getline line < src) > 0) print line
          close(src)
          print e
          replaced = 1
        }
        next
      }
      in_legacy {
        if (/^# [^#]/ && !/^# Multi-Repo/) {
          in_legacy = 0
          print
          next
        }
        next
      }
      !in_legacy { print }
      END {
        if (!replaced) {
          print s
          while ((getline line < src) > 0) print line
          close(src)
          print e
        }
      }
    ' "$_dst" > "$_tmp" && _sdk_atomic_write "$_dst" "$_tmp"
    _m_rc=$?
    rm -f "$_tmp" "$_body_tmp"
    [ "$_m_rc" -eq 0 ] || return "$_m_rc"
    log_ok "Upgraded legacy instructions to Repo Nexus routing block in $(basename "$_dst")"
    return 0
  fi

  # Case 3: Completely custom instructions file without rnex context — append delimited block
  _tmp="$(_sdk_mktemp_in "$_dst_dir" ".rnex_ai")" || { rm -f "$_body_tmp"; return 1; }
  cp "$_dst" "$_tmp"
  if [ -s "$_tmp" ] && [ -n "$(tail -c 1 "$_tmp" 2>/dev/null)" ]; then
    printf '\n' >> "$_tmp"
  fi
  {
    printf '\n%s\n' "$AI_MARKER_START"
    cat "$_body_tmp"
    printf '%s\n' "$AI_MARKER_END"
  } >> "$_tmp"
  _m_rc=0
  _sdk_atomic_write "$_dst" "$_tmp" || _m_rc=$?
  rm -f "$_tmp" "$_body_tmp"
  [ "$_m_rc" -eq 0 ] || return "$_m_rc"
  log_ok "Merged Repo Nexus routing instructions with existing $(basename "$_dst")"
}

# Strip delimited Repo Nexus routing instructions block from an AI context file,
# removing the file entirely if it was solely created by Repo Nexus (empty outside the block).
clean_rnex_instructions() {
  _dst="$1"
  [ -f "$_dst" ] && [ ! -L "$_dst" ] || return 0
  _dst_dir="$(dirname -- "$_dst")"

  _c_state=0
  _sdk_check_marker_pair "$_dst" "$AI_MARKER_START" "$AI_MARKER_END" || _c_state=$?
  if [ "$_c_state" -eq 2 ]; then
    log_warn "Malformed or unpaired $AI_MARKER_START / $AI_MARKER_END markers in $(basename "$_dst"); refusing to strip to protect user content"
    return 0
  fi
  if [ "$_c_state" -eq 0 ]; then
    _non_rnex="$(awk -v s="$AI_MARKER_START" -v e="$AI_MARKER_END" '
      $0 == s { skip=1; next }
      $0 == e { skip=0; next }
      !skip { print }
    ' "$_dst" | sed -e '/^[[:space:]]*$/d')"
    if [ -z "$_non_rnex" ]; then
      rm -f "$_dst"
      [ "${RNEX_QUIET:-0}" -eq 0 ] && [ "${_sync_quiet:-0}" -eq 0 ] && log_ok "Removed $(basename "$_dst")"
    else
      _tmp="$(_sdk_mktemp_in "$_dst_dir" ".rnex_ai")" || return 1
      awk -v s="$AI_MARKER_START" -v e="$AI_MARKER_END" '
        $0 == s { skip=1; next }
        $0 == e { skip=0; next }
        !skip { print }
      ' "$_dst" > "$_tmp" && _sdk_atomic_write "$_dst" "$_tmp"
      _c_rc=$?
      rm -f "$_tmp"
      [ "$_c_rc" -eq 0 ] || return "$_c_rc"
      [ "${RNEX_QUIET:-0}" -eq 0 ] && [ "${_sync_quiet:-0}" -eq 0 ] && log_ok "Removed Repo Nexus routing instructions from $(basename "$_dst")"
    fi
    return 0
  fi

  if grep -q "CRITICAL: .* \`.rnex/ai-instructions.md\`" "$_dst" 2>/dev/null; then
    _non_rnex="$(grep -v "CRITICAL: .* \`.rnex/ai-instructions.md\`" "$_dst" 2>/dev/null | grep -v "Multi-Repo AI Workspace Context" | sed -e '/^[[:space:]]*$/d')"
    if [ -z "$_non_rnex" ]; then
      rm -f "$_dst"
      [ "${RNEX_QUIET:-0}" -eq 0 ] && [ "${_sync_quiet:-0}" -eq 0 ] && log_ok "Removed $(basename "$_dst")"
    else
      _tmp="$(_sdk_mktemp_in "$_dst_dir" ".rnex_ai")" || return 1
      grep -v "CRITICAL: .* \`.rnex/ai-instructions.md\`" "$_dst" > "$_tmp" && _sdk_atomic_write "$_dst" "$_tmp"
      _c_rc=$?
      rm -f "$_tmp"
      [ "$_c_rc" -eq 0 ] || return "$_c_rc"
      [ "${RNEX_QUIET:-0}" -eq 0 ] && [ "${_sync_quiet:-0}" -eq 0 ] && log_ok "Removed Repo Nexus routing instructions from $(basename "$_dst")"
    fi
  fi
}

# ---- Ignore File Helpers (!repos/*) ----------------------------------------

IGNORE_MARKER_START="# REPO-NEXUS:START"
IGNORE_MARKER_END="# REPO-NEXUS:END"

# Reconcile scoped ignore rules inside # REPO-NEXUS:START ... # REPO-NEXUS:END markers
ensure_provider_ignore() {
  _epi_file="$1"
  _epi_comment="${2:-Repo Nexus file discovery un-ignore for member repos}"
  _epi_created_msg="${3:-Created $(basename "$_epi_file")}"
  _epi_rd="$(yaml_get_repos_dir 2>/dev/null || printf '%s' "${REPOS_DIR_REL:-repos}")"
  [ -n "$_epi_rd" ] || _epi_rd="repos"
  _epi_entry="${4:-!${_epi_rd}/*}"
  _epi_dir="$(dirname -- "$_epi_file")"
  mkdir -p "$_epi_dir" || return 1
  if [ -L "$_epi_file" ]; then
    log_warn "Refusing to modify symlinked ignore file: $(basename -- "$_epi_file")"
    return 1
  fi

  _sec_tmp="$(_sdk_mktemp_in "$_epi_dir" ".rnex_ig_sec")" || return 1
  cat > "$_sec_tmp" <<EPI_EOF
${IGNORE_MARKER_START}
# $_epi_comment
$_epi_entry
${IGNORE_MARKER_END}
EPI_EOF

  if [ ! -f "$_epi_file" ]; then
    _epi_rc=0
    _sdk_atomic_write "$_epi_file" "$_sec_tmp" || _epi_rc=$?
    rm -f "$_sec_tmp"
    [ "$_epi_rc" -eq 0 ] || return "$_epi_rc"
    [ "${RNEX_QUIET:-0}" -eq 0 ] && [ "${_sync_quiet:-0}" -eq 0 ] && log_ok "$_epi_created_msg"
    return 0
  fi

  # 1. Validate delimited section before mutating existing ignore file
  _epi_state=0
  _sdk_check_marker_pair "$_epi_file" "$IGNORE_MARKER_START" "$IGNORE_MARKER_END" || _epi_state=$?
  if [ "$_epi_state" -eq 2 ]; then
    log_warn "Malformed or unpaired $IGNORE_MARKER_START / $IGNORE_MARKER_END markers in $(basename "$_epi_file"); skipping overwrite to protect user rules"
    rm -f "$_sec_tmp"
    return 0
  fi
  if [ "$_epi_state" -eq 0 ]; then
    _tmp="$(_sdk_mktemp_in "$_epi_dir" ".rnex_ig")" || { rm -f "$_sec_tmp"; return 1; }
    awk -v s="$IGNORE_MARKER_START" -v e="$IGNORE_MARKER_END" -v src="$_sec_tmp" '
      $0 == s {
        in_b = 1
        while ((getline line < src) > 0) print line
        close(src)
        next
      }
      $0 == e {
        in_b = 0
        next
      }
      !in_b { print }
    ' "$_epi_file" > "$_tmp" && _sdk_atomic_write "$_epi_file" "$_tmp"
    _epi_rc=$?
    rm -f "$_tmp" "$_sec_tmp"
    return "$_epi_rc"
  fi

  # 2. Upgrade legacy un-delimited ignore file while preserving custom user rules
  _user_tmp="$(_sdk_mktemp_in "$_epi_dir" ".rnex_ig_usr")" || { rm -f "$_sec_tmp"; return 1; }
  awk -v erd="$_epi_rd" '
    /^[ ]*#.*(Cursor|Gemini|Repo Nexus|member repos)/ { next }
    $0 == "!repos/*" || $0 == ("!" erd "/*") { next }
    { lines[++n] = $0 }
    END {
      start = 1
      while (start <= n && lines[start] ~ /^[[:space:]]*$/) start++
      end = n
      while (end >= start && lines[end] ~ /^[[:space:]]*$/) end--
      for (i = start; i <= end; i++) print lines[i]
    }
  ' "$_epi_file" > "$_user_tmp"

  _tmp="$(_sdk_mktemp_in "$_epi_dir" ".rnex_ig")" || { rm -f "$_user_tmp" "$_sec_tmp"; return 1; }
  if [ -s "$_user_tmp" ]; then
    cat "$_user_tmp" > "$_tmp"
    printf '\n' >> "$_tmp"
  fi
  cat "$_sec_tmp" >> "$_tmp"
  _epi_rc=0
  _sdk_atomic_write "$_epi_file" "$_tmp" || _epi_rc=$?
  rm -f "$_tmp" "$_user_tmp" "$_sec_tmp"
  return "$_epi_rc"
}

# Clean scoped ignore rules, removing the file entirely if it contains no other instructions
clean_provider_ignore() {
  _file="$1"
  [ -f "$_file" ] && [ ! -L "$_file" ] || return 0
  _cpi_dir="$(dirname -- "$_file")"
  _cpi_rd="$(yaml_get_repos_dir 2>/dev/null || printf '%s' "${REPOS_DIR_REL:-repos}")"
  [ -n "$_cpi_rd" ] || _cpi_rd="repos"

  _cpi_state=0
  _sdk_check_marker_pair "$_file" "${IGNORE_MARKER_START:-# REPO-NEXUS:START}" "${IGNORE_MARKER_END:-# REPO-NEXUS:END}" || _cpi_state=$?
  if [ "$_cpi_state" -eq 2 ]; then
    log_warn "Malformed or unpaired $IGNORE_MARKER_START / $IGNORE_MARKER_END markers in $(basename "$_file"); refusing to strip to protect user rules"
    return 0
  fi
  if [ "$_cpi_state" -eq 0 ]; then
    _non_rnex="$(awk -v s="${IGNORE_MARKER_START:-# REPO-NEXUS:START}" -v e="${IGNORE_MARKER_END:-# REPO-NEXUS:END}" '
      $0 == s { in_b = 1; next }
      $0 == e { in_b = 0; next }
      !in_b { print }
    ' "$_file" | sed -e '/^[[:space:]]*$/d' -e '/^[[:space:]]*#/d')"

    if [ -z "$_non_rnex" ]; then
      rm -f "$_file"
      [ "${RNEX_QUIET:-0}" -eq 0 ] && [ "${_sync_quiet:-0}" -eq 0 ] && log_ok "Removed $(basename "$_file")"
    else
      _tmp="$(_sdk_mktemp_in "$_cpi_dir" ".rnex_ig")" || return 1
      awk -v s="${IGNORE_MARKER_START:-# REPO-NEXUS:START}" -v e="${IGNORE_MARKER_END:-# REPO-NEXUS:END}" '
        $0 == s { in_b = 1; next }
        $0 == e { in_b = 0; next }
        !in_b { print }
      ' "$_file" > "$_tmp" && _sdk_atomic_write "$_file" "$_tmp"
      _cpi_rc=$?
      rm -f "$_tmp"
      [ "$_cpi_rc" -eq 0 ] || return "$_cpi_rc"
      [ "${RNEX_QUIET:-0}" -eq 0 ] && [ "${_sync_quiet:-0}" -eq 0 ] && log_ok "Removed Repo Nexus ignore rules from $(basename "$_file")"
    fi
    return 0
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
      [ "${RNEX_QUIET:-0}" -eq 0 ] && [ "${_sync_quiet:-0}" -eq 0 ] && log_ok "Removed $(basename "$_file")"
    else
      _tmp="$(_sdk_mktemp_in "$_cpi_dir" ".rnex_ig")" || return 1
      awk -v erd="$_cpi_rd" '
        /^[ ]*#.*(Cursor|Gemini|Repo Nexus|member repos)/ { next }
        $0 == "!repos/*" || $0 == ("!" erd "/*") { next }
        { print }
      ' "$_file" > "$_tmp" && _sdk_atomic_write "$_file" "$_tmp"
      _cpi_rc=$?
      rm -f "$_tmp"
      [ "$_cpi_rc" -eq 0 ] || return "$_cpi_rc"
      [ "${RNEX_QUIET:-0}" -eq 0 ] && [ "${_sync_quiet:-0}" -eq 0 ] && log_ok "Removed un-ignore rule from $(basename "$_file")"
    fi
  fi
}

# ---- User Skill & Agent Management -----------------------------------------

# Usage: rnex_generate_user_skill <skill_name> <target_path_in_rnex> [plugin_name]
rnex_generate_user_skill() {
  skill_name="$1"
  target_path="$2"
  plugin_name="${3:-}"
  if command -v rnex_validate_safe_identifier >/dev/null 2>&1; then
    rnex_validate_safe_identifier "$skill_name" || return 1
    [ -z "$plugin_name" ] || rnex_validate_safe_identifier "$plugin_name" || return 1
  fi

  if [ -n "$plugin_name" ]; then
    full_name="rnex-${plugin_name}-${skill_name}"
  else
    full_name="rnex-${skill_name}"
  fi

  _dirs="${RNEX_PROVIDER_SKILL_DIRS:-$(command -v get_active_provider_skill_dirs >/dev/null 2>&1 && get_active_provider_skill_dirs 2>/dev/null || true)}"
  _r="${NEXUS_DIR:-${RNEX_ROOT:-.}}"

  _target_file=""
  if [ -f "$_r/$target_path" ]; then
    _target_file="$_r/$target_path"
  elif [ -f "$target_path" ]; then
    _target_file="$target_path"
  fi

  _skill_desc=""
  if [ -n "$_target_file" ]; then
    _skill_desc="$(awk 'NF && !/^#/ { print; exit }' "$_target_file" 2>/dev/null)"
  fi
  if [ -z "$_skill_desc" ]; then
    _skill_desc="Repo Nexus agentic skill protocol for ${full_name}."
  fi
  _skill_desc="$(printf '%s' "$_skill_desc" | tr '\n\r' '  ' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//;s/"/\\"/g')"

  for provider_dir in $_dirs; do
    if ! _sdk_validate_workspace_rel_path "$_r" "$provider_dir"; then
      log_warn "Refusing unsafe or symlinked provider skill directory: $provider_dir"
      continue
    fi
    case "$provider_dir" in
      *rules*)
        _dst_dir="$_r/$provider_dir"
        _dst_file="$_dst_dir/${full_name}.md"
        mkdir -p "$_dst_dir" || continue
        [ ! -L "$_dst_dir/${full_name}" ] || { log_warn "Refusing symlinked skill path: $provider_dir/${full_name}"; continue; }
        [ ! -L "$_dst_file" ] || { log_warn "Refusing symlinked skill file: $provider_dir/${full_name}.md"; continue; }
        rm -rf "${_dst_dir:?}/${full_name:?}" 2>/dev/null || true
        _sk_tmp="$(_sdk_mktemp_in "$_dst_dir" ".rnex_sk")" || continue
        cat << EOF > "$_sk_tmp"
# User Skill: ${full_name}

CRITICAL: Do not execute inline heuristics. Read and strictly follow the agentic skill protocol at:
\`${target_path}\`
EOF
        _sdk_atomic_write "$_dst_file" "$_sk_tmp" || rm -f "$_sk_tmp"
        rm -f "$_sk_tmp" 2>/dev/null || true
        ;;
      *)
        if ! _sdk_validate_workspace_rel_path "$_r" "$provider_dir/${full_name}"; then
          log_warn "Refusing unsafe or symlinked skill directory: $provider_dir/${full_name}"
          continue
        fi
        _dst_dir="$_r/$provider_dir/${full_name}"
        _dst_file="$_dst_dir/SKILL.md"
        mkdir -p "$_dst_dir" || continue
        [ ! -L "$_r/$provider_dir/${full_name}.md" ] || { log_warn "Refusing symlinked skill file: $provider_dir/${full_name}.md"; continue; }
        [ ! -L "$_dst_file" ] || { log_warn "Refusing symlinked skill file: $provider_dir/${full_name}/SKILL.md"; continue; }
        rm -f "$_r/$provider_dir/${full_name}.md" 2>/dev/null || true
        _sk_tmp="$(_sdk_mktemp_in "$_dst_dir" ".rnex_sk")" || continue
        cat << EOF > "$_sk_tmp"
---
name: ${full_name}
description: "${_skill_desc}"
---

# User Skill: ${full_name}

CRITICAL: Do not execute inline heuristics. Read and strictly follow the agentic skill protocol at:
\`${target_path}\`
EOF
        _sdk_atomic_write "$_dst_file" "$_sk_tmp" || rm -f "$_sk_tmp"
        rm -f "$_sk_tmp" 2>/dev/null || true
        ;;
    esac
  done
}

# Usage: rnex_register_user_skill <skill_name> <target_path_in_rnex> [plugin_name]
rnex_register_user_skill() {
  rnex_generate_user_skill "$@"
}

_sdk_is_safe_rel_dir() {
  case "${1:-}" in
    ''|/*|.|..|../*|*/..|*/../*) return 1 ;;
  esac
  return 0
}

# Usage: rnex_unregister_user_skill <skill_name> [plugin_name]
rnex_unregister_user_skill() {
  skill_name="$1"
  plugin_name="${2:-}"
  if command -v rnex_validate_safe_identifier >/dev/null 2>&1; then
    rnex_validate_safe_identifier "$skill_name" || return 1
    [ -z "$plugin_name" ] || rnex_validate_safe_identifier "$plugin_name" || return 1
  fi
  if [ -n "$plugin_name" ]; then
    full_name="rnex-${plugin_name}-${skill_name}"
  else
    case "$skill_name" in
      rnex-*) full_name="$skill_name" ;;
      *)      full_name="rnex-${skill_name}" ;;
    esac
  fi

  _dirs="${RNEX_PROVIDER_SKILL_DIRS:-$(command -v get_active_provider_skill_dirs >/dev/null 2>&1 && get_active_provider_skill_dirs 2>/dev/null || true)}"
  _r="${NEXUS_DIR:-${RNEX_ROOT:-.}}"
  for provider_dir in $_dirs; do
    _sdk_validate_workspace_rel_path "$_r" "$provider_dir" || continue
    [ ! -L "$_r/$provider_dir/${full_name}.md" ] && rm -f "$_r/$provider_dir/${full_name}.md"
    [ ! -L "$_r/$provider_dir/${full_name}" ] && rm -rf "${_r:?}/${provider_dir:?}/${full_name:?}"
    if [ -n "$plugin_name" ]; then
      [ ! -L "$_r/$provider_dir/rnex-${skill_name}.md" ] && rm -f "$_r/$provider_dir/rnex-${skill_name}.md"
      [ ! -L "$_r/$provider_dir/rnex-${skill_name}" ] && rm -rf "${_r:?}/${provider_dir:?}/rnex-${skill_name:?}"
    fi
  done
}

clean_provider_user_skills() {
  _sk_dir="$1"
  [ -d "$_sk_dir" ] && [ ! -L "$_sk_dir" ] || return 0
  _cp_ws="${NEXUS_DIR:-${RNEX_ROOT:-}}"
  if [ -n "$_cp_ws" ]; then
    _cp_ws_c="$(cd -P -- "$_cp_ws" 2>/dev/null && pwd -P || true)"
    case "$_sk_dir" in
      "$_cp_ws"/?*)
        _cp_rel="${_sk_dir#"$_cp_ws"/}"
        if _sdk_has_symlink_component "$_cp_ws" "$_cp_rel"; then
          log_warn "Refusing to clean symlinked provider skills directory: $_cp_rel"
          return 0
        fi
        ;;
    esac
  fi
  for _f in "$_sk_dir"/rnex-*.md; do
    [ -e "$_f" ] || continue
    [ ! -L "$_f" ] && rm -f "$_f" 2>/dev/null || true
  done
  for _d in "$_sk_dir"/rnex-*; do
    [ -d "$_d" ] && [ ! -L "$_d" ] || continue
    rm -rf "${_d:?}" 2>/dev/null || true
  done
  rmdir "$_sk_dir" 2>/dev/null || true
}

clean_plugin_user_skills() {
  _pdir="$1"
  [ -d "$_pdir" ] || return 0
  _pname="$(basename "$_pdir")"
  if [ -d "$_pdir/skills" ]; then
    for _sk_file in "$_pdir/skills"/*.md; do
      [ -f "$_sk_file" ] || continue
      _sk_name="$(basename "$_sk_file" .md)"
      rnex_unregister_user_skill "$_sk_name" "$_pname"
      rnex_unregister_user_skill "$_sk_name"
    done
  fi
}

# ============================================================================
# AI Provider Lifecycle Hooks SDK (Universal Native Configuration Projection)
# ============================================================================

# ============================================================================
# rnex_sdk_escape_json_string
# ============================================================================
# Safely escapes characters in an arbitrary string for embedding in a JSON
# string literal per RFC 8259 and OWASP Top 10 A03 (Injection Prevention).
# Escapes backslashes (\), double quotes ("), tabs (\t), line breaks (\r, \n),
# form feeds (\f), and backspaces (\b).
#
# @param raw_str (string) - Raw command or configuration string
# @returns (string) - JSON-escaped string without enclosing quotes
# @pure Pure function (zero external state, zero side effects)
# ============================================================================
rnex_sdk_escape_json_string() {
  LC_ALL=C _RNEX_JSON_IN="$1" awk '
    BEGIN {
      for (i = 1; i < 32; i++) {
        ESC[sprintf("%c", i)] = sprintf("\\u%04x", i)
      }
      ESC["\""] = "\\\""
      ESC["\\"] = "\\\\"
      ESC["\b"] = "\\b"
      ESC["\f"] = "\\f"
      ESC["\n"] = "\\n"
      ESC["\r"] = "\\r"
      ESC["\t"] = "\\t"
      s = ENVIRON["_RNEX_JSON_IN"]
      n = length(s)
      out = ""
      for (i = 1; i <= n; i++) {
        c = substr(s, i, 1)
        out = out ((c in ESC) ? ESC[c] : c)
      }
      printf "%s", out
    }
  '
}

# ============================================================================
# rnex_sdk_map_hook_event
# ============================================================================
# Canonical event normalizer (Adapter Strategy) mapping canonical lifecycle
# event names (such as SessionStart) to provider-specific native event keys.
#
# Provider Mappings:
#   - claude, codex, gemini: Canonical PascalCase names (SessionStart, Stop, etc.)
#   - copilot: camelCase event names (sessionStart, userPromptSubmitted, agentStop)
#   - cursor: camelCase event names (sessionStart, beforeSubmitPrompt, stop)
#   - windsurf: snake_case cascade event names (pre_user_prompt, pre_run_command, etc.)
#   - unmapped / provider-specific events: Passed through verbatim to allow extensibility.
#
# @param provider (string) - Target AI provider name (e.g. copilot, cursor, claude)
# @param event_name (string) - Event name configured in rnex.yaml
# @returns (string) - Normalized provider-native event identifier
# @pure Pure function
# ============================================================================
rnex_sdk_map_hook_event() {
  _provider="$1"
  _event="$2"
  _map_ws="${RNEX_ROOT:-${NEXUS_DIR:-$PWD}}"
  _ev_map="$(_sdk_get_provider_manifest_field "$_map_ws" "$_provider" "hooks_events" 2>/dev/null || true)"
  for _pair in $_ev_map; do
    case "$_pair" in
      *:*)
        _src_ev="${_pair%%:*}"
        _dst_ev="${_pair#*:}"
        if [ "$_src_ev" = "$_event" ] && [ -n "$_dst_ev" ]; then
          printf '%s\n' "$_dst_ev"
          return 0
        fi
        ;;
    esac
  done
  printf '%s\n' "$_event"
}

# ============================================================================
# Shared lock delegation (uses rnex_lock_acquire/rnex_lock_release from lib/core.sh)
# ============================================================================
_sdk_lock_acquire() {
  _sla_dir="$1"
  if command -v rnex_lock_acquire >/dev/null 2>&1; then
    rnex_lock_acquire "$_sla_dir" 30
    return $?
  fi
  log_err "rnex_lock_acquire unavailable (lib/core.sh not loaded)"
  return 1
}

_sdk_lock_release() {
  _slr_dir="$1"
  if command -v rnex_lock_release >/dev/null 2>&1; then
    rnex_lock_release "$_slr_dir"
    return $?
  fi
  return 0
}

_sdk_clean_json_hooks_unlocked() {
  _scjh_file="$1"
  _scjh_ws="${2:-${RNEX_ROOT:-${NEXUS_DIR:-}}}"
  [ -f "$_scjh_file" ] || return 0
  _scjh_initial_clean="$(tr -d ' \t\r\n{}' < "$_scjh_file" 2>/dev/null)" || return 1
  if [ -z "$_scjh_initial_clean" ]; then
    rm -f "$_scjh_file" || return 1
    return 0
  fi
  if grep -q '"hooks"' "$_scjh_file" 2>/dev/null; then
    if [ -n "$_scjh_ws" ] && [ -d "$_scjh_ws/.rnex" ]; then
      mkdir -p "$_scjh_ws/.rnex/tmp" || return 1
      _scjh_tmp="$(mktemp "$_scjh_ws/.rnex/tmp/hooks_clean.XXXXXX")" || return 1
    else
      _scjh_tmp="$(mktemp "$(dirname "$_scjh_file")/.rnex_hooks_clean.XXXXXX")" || return 1
    fi
    if ! awk '
      BEGIN {
        in_str = 0; esc = 0; obj_d = 0; arr_d = 0; skip_h = 0; h_state = ""; h_d = 0; skip_c = 0; had_prev_comma = 0; buf = ""
      }
      {
        len = length($0)
        for (i = 1; i <= len; i++) {
          c = substr($0, i, 1)
          if (esc) {
            if (!skip_h) buf = buf c
            esc = 0
            continue
          }
          if (c == "\\") {
            if (!skip_h) buf = buf c
            esc = 1
            continue
          }
          if (c == "\"") {
            if (skip_h && h_state == "init") {
              in_str = 1
              h_state = "str"
              continue
            }
            in_str = !in_str
            if (skip_h && h_state == "str" && !in_str) {
              skip_h = 0
              h_state = ""
              if (!had_prev_comma) skip_c = 1
              had_prev_comma = 0
              continue
            }
            if (!skip_h) buf = buf c
            continue
          }
          if (in_str) {
            if (!skip_h) buf = buf c
            continue
          }

          if (skip_h) {
            if (h_state == "init") {
              if (c == " " || c == "\t" || c == "\n" || c == "\r") continue
              if (c == "{") {
                obj_d++
                h_state = "obj"
                h_d = 1
                continue
              } else if (c == "[") {
                arr_d++
                h_state = "arr"
                h_d = 1
                continue
              } else {
                h_state = "prim"
                continue
              }
            } else if (h_state == "obj") {
              if (c == "{") { obj_d++; h_d++ }
              else if (c == "}") {
                obj_d--
                h_d--
                if (h_d == 0) {
                  skip_h = 0; h_state = ""
                  if (!had_prev_comma) skip_c = 1
                  had_prev_comma = 0
                }
              } else if (c == "[") { arr_d++ }
              else if (c == "]") { arr_d-- }
              continue
            } else if (h_state == "arr") {
              if (c == "[") { arr_d++; h_d++ }
              else if (c == "]") {
                arr_d--
                h_d--
                if (h_d == 0) {
                  skip_h = 0; h_state = ""
                  if (!had_prev_comma) skip_c = 1
                  had_prev_comma = 0
                }
              } else if (c == "{") { obj_d++ }
              else if (c == "}") { obj_d-- }
              continue
            } else if (h_state == "prim") {
              if (c == ",") {
                skip_h = 0; h_state = ""
                if (had_prev_comma) buf = buf c
                had_prev_comma = 0
                continue
              } else if (c == "}") {
                skip_h = 0; h_state = ""
                had_prev_comma = 0
                obj_d--
                buf = buf c
                continue
              } else if (c == " " || c == "\t" || c == "\n" || c == "\r") {
                skip_h = 0; h_state = ""
                if (!had_prev_comma) skip_c = 1
                had_prev_comma = 0
                continue
              }
              continue
            }
          }

          if (c == "{") {
            obj_d++
          } else if (c == "}") {
            obj_d--
          } else if (c == "[") {
            arr_d++
          } else if (c == "]") {
            arr_d--
          }

          if (skip_c) {
            if (c == " " || c == "\t" || c == "\n" || c == "\r") continue
            if (c == ",") {
              skip_c = 0
              continue
            }
            skip_c = 0
          }

          if (obj_d == 1 && c == ":") {
            if (match(buf, /"hooks"[ \t\r\n]*$/)) {
              prefix = substr(buf, 1, RSTART - 1)
              trimmed_p = prefix
              sub(/[ \t\r\n]*$/, "", trimmed_p)
              last_ch = (length(trimmed_p) > 0) ? substr(trimmed_p, length(trimmed_p), 1) : ""
              if (last_ch == "{" || last_ch == ",") {
                if (last_ch == ",") {
                  had_prev_comma = 1
                  buf = substr(trimmed_p, 1, length(trimmed_p) - 1)
                } else {
                  had_prev_comma = 0
                  buf = trimmed_p
                }
                skip_h = 1
                h_state = "init"
                h_d = 0
                continue
              }
            }
          }

          buf = buf c
        }
        buf = buf "\n"
      }
      END {
        printf "%s", buf
      }
    ' "$_scjh_file" > "$_scjh_tmp"; then
      rm -f "$_scjh_tmp"
      return 1
    fi
    _scjh_clean="$(tr -d ' \t\r\n{}' < "$_scjh_tmp")" || { rm -f "$_scjh_tmp"; return 1; }
    if [ -z "$_scjh_clean" ]; then
      if ! rm -f "$_scjh_tmp" "$_scjh_file"; then
        rm -f "$_scjh_tmp"
        return 1
      fi
    else
      if ! mv "$_scjh_tmp" "$_scjh_file"; then
        rm -f "$_scjh_tmp"
        return 1
      fi
    fi
  fi
  return 0
}

_sdk_clean_json_hooks() {
  _scjh_pub_file="$1"
  _scjh_pub_ws="${2:-${RNEX_ROOT:-${NEXUS_DIR:-}}}"
  [ -f "$_scjh_pub_file" ] || return 0
  if [ -n "$_scjh_pub_ws" ] && [ -d "$_scjh_pub_ws/.rnex" ]; then
    _scjh_lock="$_scjh_pub_ws/.rnex/tmp/sdk-settings.lock"
  else
    _scjh_lock="$(dirname -- "$_scjh_pub_file")/.sdk-settings.lock"
  fi
  (
    _SDK_LOCK_OWNER=""
    _RNEX_LOCK_OWNER=""
    _scjh_cleanup() { _sdk_lock_release "$_scjh_lock"; }
    trap '_scjh_cleanup' EXIT
    trap '_scjh_cleanup; exit 130' INT
    trap '_scjh_cleanup; exit 143' TERM
    trap '_scjh_cleanup; exit 129' HUP
    _sdk_lock_acquire "$_scjh_lock" || exit 1
    _sdk_clean_json_hooks_unlocked "$_scjh_pub_file" "$_scjh_pub_ws"
  )
}

# ============================================================================
# _sdk_merge_settings_json
# ============================================================================
# Merges a generated "hooks": { ... } block into an existing settings.json file,
# preserving all non-hook user settings. If the file does not exist, creates
# a new root JSON object.
#
# @param file (string) - Path to target settings.json
# @param block_file (string) - Path to file containing "hooks": { ... } block
# @param ws_root (string) - Workspace root directory
# @sideEffects Creates or modifies settings.json atomically via .rnex/tmp/
# ============================================================================
_sdk_file_cksum() {
  [ -f "$1" ] || return 1
  cksum < "$1" 2>/dev/null | awk '{print $1 ":" $2}'
}

_sdk_json_hooks_fingerprint() {
  _sjhf_file="$1"
  [ -f "$_sjhf_file" ] || return 0
  _sjhf_raw="$(awk '
    BEGIN {
      in_str = 0; esc = 0; obj_d = 0; arr_d = 0; cap_h = 0; h_state = ""; h_d = 0; buf = ""; hbuf = ""
    }
    {
      len = length($0)
      for (i = 1; i <= len; i++) {
        c = substr($0, i, 1)
        if (esc) {
          if (cap_h) hbuf = hbuf c; else buf = buf c
          esc = 0; continue
        }
        if (c == "\\") {
          if (cap_h) hbuf = hbuf c; else buf = buf c
          esc = 1; continue
        }
        if (c == "\"") {
          if (cap_h && h_state == "init") {
            in_str = 1; h_state = "str"; hbuf = hbuf c; continue
          }
          in_str = !in_str
          if (cap_h) {
            hbuf = hbuf c
            if (h_state == "str" && !in_str) { cap_h = 0; h_state = ""; exit 0 }
          } else {
            buf = buf c
          }
          continue
        }
        if (in_str) {
          if (cap_h) hbuf = hbuf c; else buf = buf c
          continue
        }
        if (cap_h) {
          hbuf = hbuf c
          if (h_state == "init") {
            if (c == " " || c == "\t" || c == "\n" || c == "\r") continue
            if (c == "{") { obj_d++; h_state = "obj"; h_d = 1; continue }
            else if (c == "[") { arr_d++; h_state = "arr"; h_d = 1; continue }
            else { h_state = "prim"; continue }
          } else if (h_state == "obj") {
            if (c == "{") { obj_d++; h_d++ }
            else if (c == "}") { obj_d--; h_d--; if (h_d == 0) { exit 0 } }
            else if (c == "[") { arr_d++ }
            else if (c == "]") { arr_d-- }
            continue
          } else if (h_state == "arr") {
            if (c == "[") { arr_d++; h_d++ }
            else if (c == "]") { arr_d--; h_d--; if (h_d == 0) { exit 0 } }
            else if (c == "{") { obj_d++ }
            else if (c == "}") { obj_d-- }
            continue
          } else if (h_state == "prim") {
            if (c == "," || c == "}" || c == " " || c == "\t" || c == "\n" || c == "\r") {
              hbuf = substr(hbuf, 1, length(hbuf) - 1)
              exit 0
            }
            continue
          }
        }
        if (c == "{") obj_d++
        else if (c == "}") obj_d--
        else if (c == "[") arr_d++
        else if (c == "]") arr_d--
        if (obj_d == 1 && c == ":") {
          if (match(buf, /"hooks"[ \t\r\n]*$/)) {
            prefix = substr(buf, 1, RSTART - 1)
            sub(/[ \t\r\n]*$/, "", prefix)
            last_ch = (length(prefix) > 0) ? substr(prefix, length(prefix), 1) : ""
            if (last_ch == "{" || last_ch == ",") {
              cap_h = 1; h_state = "init"; h_d = 0; hbuf = "\"hooks\":"; continue
            }
          }
        }
        buf = buf c
      }
      if (!cap_h) buf = buf "\n"
    }
    END { if (length(hbuf) > 0) printf "%s", hbuf }
  ' "$_sjhf_file" 2>/dev/null || true)"
  [ -n "$_sjhf_raw" ] || return 0
  printf '%s' "$_sjhf_raw" | tr -d ' \t\r\n' | cksum | awk '{print $1 ":" $2}'
}

_sdk_write_managed_hooks_record() {
  _swmhr_file="$1"
  _swmhr_val="$2"
  mkdir -p "$(dirname -- "$_swmhr_file")" || return 1
  _swmhr_tmp="$(_sdk_mktemp_in "$(dirname -- "$_swmhr_file")" ".rnex_mh")" || return 1
  printf '%s\n' "$_swmhr_val" > "$_swmhr_tmp"
  _swmhr_rc=0
  _sdk_atomic_write "$_swmhr_file" "$_swmhr_tmp" || _swmhr_rc=$?
  rm -f "$_swmhr_tmp"
  return "$_swmhr_rc"
}

_sdk_check_managed_json_ownership() {
  _scmjo_file="$1"
  _scmjo_managed="$2"
  [ -f "$_scmjo_file" ] || return 0
  _scmjo_cur="$(_sdk_json_hooks_fingerprint "$_scmjo_file")"
  [ -n "$_scmjo_cur" ] || return 0
  _scmjo_exp=""
  [ -n "$_scmjo_managed" ] && [ -f "$_scmjo_managed" ] && _scmjo_exp="$(cat "$_scmjo_managed" 2>/dev/null || true)"
  [ "$_scmjo_exp" = "hooks_cksum:${_scmjo_cur}" ] && return 0
  return 1
}

_sdk_clean_managed_json_hooks() {
  _scmh_file="$1"
  _scmh_ws="$2"
  _scmh_managed="$3"
  [ -f "$_scmh_file" ] || { [ -n "$_scmh_managed" ] && rm -f "$_scmh_managed" 2>/dev/null || true; return 0; }
  if [ -n "$_scmh_ws" ] && [ -d "$_scmh_ws/.rnex" ]; then
    _scmh_lock="$_scmh_ws/.rnex/tmp/sdk-settings.lock"
  else
    _scmh_lock="$(dirname -- "$_scmh_file")/.sdk-settings.lock"
  fi
  (
    _SDK_LOCK_OWNER=""
    _RNEX_LOCK_OWNER=""
    _scmh_cleanup() { _sdk_lock_release "$_scmh_lock"; }
    trap '_scmh_cleanup' EXIT
    trap '_scmh_cleanup; exit 130' INT
    trap '_scmh_cleanup; exit 143' TERM
    trap '_scmh_cleanup; exit 129' HUP
    _sdk_lock_acquire "$_scmh_lock" || exit 1
    if ! _sdk_check_managed_json_ownership "$_scmh_file" "$_scmh_managed"; then
      log_warn "Preserving user-managed hooks in $_scmh_file"
      exit 0
    fi
    _scmh_rc=0
    _sdk_clean_json_hooks_unlocked "$_scmh_file" "$_scmh_ws" || _scmh_rc=$?
    [ "$_scmh_rc" -eq 0 ] && [ -n "$_scmh_managed" ] && rm -f "$_scmh_managed" 2>/dev/null || true
    exit "$_scmh_rc"
  )
}

_sdk_merge_settings_json() {
  _smj_file="$1"
  _smj_block_file="$2"
  _smj_ws="$3"
  _smj_managed="${4:-}"
  _smj_new_ck="${5:-}"
  mkdir -p "$_smj_ws/.rnex/tmp" || return 1
  _smj_lock="$_smj_ws/.rnex/tmp/sdk-settings.lock"
  (
    _SDK_LOCK_OWNER=""
    _RNEX_LOCK_OWNER=""
    _smj_tmp=""
    _smj_cleanup() {
      [ -n "${_smj_tmp:-}" ] && rm -f "$_smj_tmp" 2>/dev/null || true
      _sdk_lock_release "$_smj_lock"
    }
    trap '_smj_cleanup' EXIT
    trap '_smj_cleanup; exit 130' INT
    trap '_smj_cleanup; exit 143' TERM
    trap '_smj_cleanup; exit 129' HUP
    _sdk_lock_acquire "$_smj_lock" || exit 1
    if [ -n "$_smj_managed" ] && ! _sdk_check_managed_json_ownership "$_smj_file" "$_smj_managed"; then
      log_warn "Preserving user-managed hooks in $_smj_file"
      exit 0
    fi
    _smj_rc=0
    if ! _sdk_clean_json_hooks_unlocked "$_smj_file" "$_smj_ws"; then
      _smj_rc=1
    elif [ -f "$_smj_file" ]; then
      _smj_tmp="$(_sdk_mktemp_in "$_smj_ws/.rnex/tmp" "settings_merge")" || _smj_rc=1
      if [ "$_smj_rc" -eq 0 ]; then
        if ! awk -v hfile="$_smj_block_file" '
          BEGIN {
            inserted = 0
            hooks_text = ""
            while ((getline line < hfile) > 0) {
              hooks_text = hooks_text (hooks_text == "" ? "" : "\n") line
            }
            close(hfile)
          }
          {
            if (!inserted && match($0, /\{/)) {
              before = substr($0, 1, RSTART)
              after = substr($0, RSTART + 1)
              if (after ~ /^[ \t]*$/) {
                printf "%s\n%s,\n", before, hooks_text
              } else {
                printf "%s\n%s,\n%s\n", before, hooks_text, after
              }
              inserted = 1
              next
            }
            print
          }
        ' "$_smj_file" > "$_smj_tmp" || ! _sdk_atomic_write "$_smj_file" "$_smj_tmp"; then
          rm -f "$_smj_tmp"
          _smj_tmp=""
          _smj_rc=1
        else
          rm -f "$_smj_tmp"
          _smj_tmp=""
        fi
      fi
    else
      if ! mkdir -p "$(dirname -- "$_smj_file")"; then
        _smj_rc=1
      else
        _smj_tmp="$(_sdk_mktemp_in "$_smj_ws/.rnex/tmp" "settings_new")" || _smj_rc=1
        if [ "$_smj_rc" -eq 0 ]; then
          if ! {
            printf '{\n'
            cat "$_smj_block_file"
            printf '}\n'
          } > "$_smj_tmp" || ! _sdk_atomic_write "$_smj_file" "$_smj_tmp"; then
            rm -f "$_smj_tmp"
            _smj_tmp=""
            _smj_rc=1
          else
            rm -f "$_smj_tmp"
            _smj_tmp=""
          fi
        fi
      fi
    fi
    if [ "$_smj_rc" -eq 0 ] && [ -n "$_smj_managed" ] && [ -n "$_smj_new_ck" ]; then
      _sdk_write_managed_hooks_record "$_smj_managed" "hooks_cksum:${_smj_new_ck}" || _smj_rc=1
    fi
    exit "$_smj_rc"
  )
}

# ============================================================================
# rnex_sdk_clean_provider_hooks
# ============================================================================
# Removes native hook manifests and hook configuration blocks for a given
# AI provider using plugin.yaml hook declarations and B4 ownership tracking.
#
# @param ws_root (string) - Path to workspace root directory
# @param provider (string) - Provider identifier
# @sideEffects Deletes managed hook files and empty parent directories
# ============================================================================
_sdk_rmdir_empty_parents() {
  _srep_ws="${1%/}"
  _srep_dir="$2"
  while [ -n "$_srep_dir" ] && [ "$_srep_dir" != "$_srep_ws" ] && [ "$_srep_dir" != "/" ] && [ "$_srep_dir" != "." ]; do
    rmdir "$_srep_dir" 2>/dev/null || break
    _srep_dir="$(dirname -- "$_srep_dir")"
  done
}

rnex_sdk_clean_provider_hooks() {
  _scph_ws="${1:-${RNEX_ROOT:-${NEXUS_DIR:-$PWD}}}"
  _scph_provider="$2"
  if command -v rnex_validate_safe_identifier >/dev/null 2>&1; then
    rnex_validate_safe_identifier "$_scph_provider" || return 1
  fi

  _scph_file="$(_sdk_get_provider_manifest_field "$_scph_ws" "$_scph_provider" "hooks_file")"
  _scph_mode="$(_sdk_get_provider_manifest_field "$_scph_ws" "$_scph_provider" "hooks_mode")"
  [ -n "$_scph_file" ] || return 0
  if ! _sdk_validate_workspace_rel_path "$_scph_ws" "$_scph_file"; then
    log_warn "Plugin '$_scph_provider' declares unsafe hooks_file outside workspace: $_scph_file"
    return 1
  fi

  _scph_target="$_scph_ws/$_scph_file"
  _scph_managed="$_scph_ws/.rnex/plugins/$_scph_provider/.managed_hooks"

  if [ "$_scph_mode" = "merge_settings" ]; then
    _sdk_clean_managed_json_hooks "$_scph_target" "$_scph_ws" "$_scph_managed"
  else
    if [ -f "$_scph_target" ] && [ ! -L "$_scph_target" ]; then
      _scph_exp=""
      [ -f "$_scph_managed" ] && _scph_exp="$(cat "$_scph_managed" 2>/dev/null || true)"
      _scph_cur="standalone:$(_sdk_file_cksum "$_scph_target" 2>/dev/null || true)"
      if [ -n "$_scph_exp" ] && [ "$_scph_exp" = "$_scph_cur" ]; then
        rm -f "$_scph_target" "$_scph_managed" 2>/dev/null || true
      else
        log_warn "Preserving user-managed hooks file: $_scph_file"
      fi
    else
      rm -f "$_scph_managed" 2>/dev/null || true
    fi
  fi
  _sdk_rmdir_empty_parents "$_scph_ws" "$(dirname -- "$_scph_target")"
}

# Render the inner `"hooks": { ... }` JSON property block for a given schema style.
# @param $1 Schema style: "copilot" | "flat" | "envelope".
# @param $2 Temp directory containing `ev_<event>.cmds` files.
# @param $3 Space-separated list of mapped event names.
# @returns Formatted `"hooks": { ... }` lines (indented 2 spaces, no trailing newline) on stdout.
# @pure
_sdk_render_hooks_property_block() {
  _srh_style="$1"
  _srh_dir="$2"
  _srh_events="$3"

  printf '  "hooks": {\n'
  _first_ev=1
  for _tev in $_srh_events; do
    [ "$_first_ev" -eq 0 ] && printf ',\n'
    _first_ev=0
    _esc_ev="$(rnex_sdk_escape_json_string "$_tev")"
    printf '    "%s": [\n' "$_esc_ev"
    if [ "$_srh_style" = "envelope" ]; then
      printf '      {\n'
      printf '        "hooks": [\n'
    fi
    _first_cmd=1
    while IFS= read -r _cmd || [ -n "$_cmd" ]; do
      [ -n "$_cmd" ] || continue
      [ "$_first_cmd" -eq 0 ] && printf ',\n'
      _first_cmd=0
      _esc_cmd="$(rnex_sdk_escape_json_string "$_cmd")"
      case "$_srh_style" in
        copilot)
          printf '      {\n'
          printf '        "type": "command",\n'
          printf '        "bash": "%s",\n' "$_esc_cmd"
          printf '        "command": "%s"\n' "$_esc_cmd"
          printf '      }'
          ;;
        flat)
          printf '      {\n'
          printf '        "command": "%s"\n' "$_esc_cmd"
          printf '      }'
          ;;
        envelope)
          printf '          {\n'
          printf '            "type": "command",\n'
          printf '            "command": "%s"\n' "$_esc_cmd"
          printf '          }'
          ;;
      esac
    done < "$_srh_dir/ev_${_tev}.cmds"
    if [ "$_srh_style" = "envelope" ]; then
      printf '\n        ]\n'
      printf '      }\n'
    else
      printf '\n'
    fi
    printf '    ]'
  done
  printf '\n  }\n'
}

# ============================================================================
# rnex_sdk_sync_provider_hooks
# ============================================================================
# Universal AI provider hook projection engine. Translates declarative hook
# specifications from rnex.yaml / .local.rnex.yaml into native hook configuration
# files across all 6 supported AI providers.
#
# Supported Native Hook Targets:
#   - copilot:  .github/hooks/rnex.json (version 1 schema with bash and command)
#   - cursor:   .cursor/hooks.json (version 1 schema)
#   - windsurf: .windsurf/hooks.json (Cascade schema)
#   - codex:    .codex/hooks.json (Envelope schema)
#   - claude:   .claude/settings.json (Envelope schema merged with existing settings)
#   - gemini:   .gemini/settings.json (Envelope schema merged with existing settings)
#
# Zero-Hook Invariant:
#   If no hooks are declared, managed files and hooks blocks are removed.
#
# @param ws_root (string) - Path to workspace root directory
# @param provider (string) - Provider identifier (copilot, cursor, windsurf, codex, claude, gemini)
# @returns 0 on success
# @sideEffects Writes or removes provider hook files via atomic temp files
# ============================================================================
rnex_sdk_sync_provider_hooks() {
  _sph_ws="${1:-${RNEX_ROOT:-${NEXUS_DIR:-$PWD}}}"
  _sph_provider="$2"

  _sph_events=""
  if command -v rnex_yaml_get_plugin_hook_events >/dev/null 2>&1; then
    _sph_events="$(rnex_yaml_get_plugin_hook_events "$_sph_ws" "$_sph_provider" 2>/dev/null || true)"
  elif command -v yaml_list_plugin_hooks >/dev/null 2>&1; then
    _sph_events="$(yaml_list_plugin_hooks "$_sph_provider" 2>/dev/null || true)"
  elif command -v provider_hooks_list >/dev/null 2>&1; then
    _sph_events="$(provider_hooks_list "$_sph_provider" 2>/dev/null || true)"
  fi

  mkdir -p "$_sph_ws/.rnex/tmp"
  _sph_tmp_dir="$(mktemp -d "$_sph_ws/.rnex/tmp/sdk_hooks_${_sph_provider}.XXXXXX")"

  _sph_total_cmds=0
  _sph_target_events=""

  for _sph_raw_ev in $_sph_events; do
    [ -n "$_sph_raw_ev" ] || continue
    _sph_mapped_ev="$(rnex_sdk_map_hook_event "$_sph_provider" "$_sph_raw_ev")"
    case "$_sph_mapped_ev" in
      ''|*[!a-zA-Z0-9_.-]*|.|..|*..*|-*) continue ;;
    esac

    _sph_cmds=""
    if command -v rnex_yaml_get_plugin_hook_commands >/dev/null 2>&1; then
      _sph_cmds="$(rnex_yaml_get_plugin_hook_commands "$_sph_ws" "$_sph_provider" "$_sph_raw_ev" 2>/dev/null || true)"
    elif command -v yaml_get_plugin_hook_commands >/dev/null 2>&1; then
      _sph_cmds="$(yaml_get_plugin_hook_commands "$_sph_provider" "$_sph_raw_ev" 2>/dev/null || true)"
    elif command -v provider_hook_commands >/dev/null 2>&1; then
      _sph_cmds="$(provider_hook_commands "$_sph_provider" "$_sph_raw_ev" 2>/dev/null || true)"
    fi
    [ -n "$_sph_cmds" ] || continue

    if [ ! -f "$_sph_tmp_dir/ev_${_sph_mapped_ev}.cmds" ]; then
      _sph_target_events="${_sph_target_events:+$_sph_target_events }$_sph_mapped_ev"
      : > "$_sph_tmp_dir/ev_${_sph_mapped_ev}.cmds"
    fi

    while IFS= read -r _sph_cmd || [ -n "$_sph_cmd" ]; do
      [ -n "$_sph_cmd" ] || continue
      printf '%s\n' "$_sph_cmd" >> "$_sph_tmp_dir/ev_${_sph_mapped_ev}.cmds"
      _sph_total_cmds=$(( _sph_total_cmds + 1 ))
    done <<EOF_SPH_CMDS
$_sph_cmds
EOF_SPH_CMDS
  done

  # Zero-Hook Invariant: if zero commands configured, clean up managed files and return 0
  if [ "$_sph_total_cmds" -eq 0 ]; then
    rm -rf "${_sph_tmp_dir:?}"
    rnex_sdk_clean_provider_hooks "$_sph_ws" "$_sph_provider"
    return 0
  fi

  mkdir -p "$_sph_ws/.rnex/tmp"
  _sph_hfile="$(_sdk_get_provider_manifest_field "$_sph_ws" "$_sph_provider" "hooks_file")"
  _sph_mode="$(_sdk_get_provider_manifest_field "$_sph_ws" "$_sph_provider" "hooks_mode")"
  _sph_style="$(_sdk_get_provider_manifest_field "$_sph_ws" "$_sph_provider" "hooks_style")"
  _sph_ver="$(_sdk_get_provider_manifest_field "$_sph_ws" "$_sph_provider" "hooks_version")"
  [ -n "$_sph_hfile" ] && [ -n "$_sph_style" ] || { rm -rf "${_sph_tmp_dir:?}"; return 0; }
  if ! _sdk_validate_workspace_rel_path "$_sph_ws" "$_sph_hfile"; then
    rm -rf "${_sph_tmp_dir:?}"
    log_err "Plugin '$_sph_provider' declares unsafe hooks_file outside workspace: $_sph_hfile"
    return 1
  fi
  _sph_target_file="$_sph_ws/$_sph_hfile"
  _sph_managed="$_sph_ws/.rnex/plugins/$_sph_provider/.managed_hooks"
  [ ! -L "$_sph_target_file" ] || { rm -rf "${_sph_tmp_dir:?}"; log_warn "Refusing symlinked hooks file: $_sph_hfile"; return 1; }

  _sph_rc=0
  if [ "$_sph_mode" = "merge_settings" ]; then
    _sph_block_tmp="$_sph_tmp_dir/${_sph_provider}_block.tmp"
    _sdk_render_hooks_property_block "$_sph_style" "$_sph_tmp_dir" "$_sph_target_events" > "$_sph_block_tmp"
    _sph_new_ck="$(tr -d ' \t\r\n' < "$_sph_block_tmp" | cksum | awk '{print $1 ":" $2}')"
    _sdk_merge_settings_json "$_sph_target_file" "$_sph_block_tmp" "$_sph_ws" "$_sph_managed" "$_sph_new_ck" || _sph_rc=$?
    rm -f "$_sph_block_tmp"
  else
    mkdir -p "$(dirname -- "$_sph_target_file")" || _sph_rc=1
    if [ "$_sph_rc" -eq 0 ]; then
      _sph_tmp_out="$_sph_tmp_dir/${_sph_provider}_hooks.tmp"
      {
        printf '{\n'
        [ -n "$_sph_ver" ] && printf '  "version": %s,\n' "$_sph_ver"
        _sdk_render_hooks_property_block "$_sph_style" "$_sph_tmp_dir" "$_sph_target_events"
        printf '}\n'
      } > "$_sph_tmp_out"
      if [ -f "$_sph_target_file" ]; then
        _sph_exp=""
        [ -f "$_sph_managed" ] && _sph_exp="$(cat "$_sph_managed" 2>/dev/null || true)"
        _sph_cur="standalone:$(_sdk_file_cksum "$_sph_target_file" 2>/dev/null || true)"
        if [ "$_sph_exp" != "$_sph_cur" ]; then
          log_warn "Preserving user-managed hooks file: $_sph_hfile"
          rm -rf "${_sph_tmp_dir:?}"
          return 0
        fi
      fi
      if _sdk_atomic_write "$_sph_target_file" "$_sph_tmp_out"; then
        _sph_new_st="standalone:$(_sdk_file_cksum "$_sph_target_file" 2>/dev/null || true)"
        _sdk_write_managed_hooks_record "$_sph_managed" "$_sph_new_st" || _sph_rc=$?
      else
        _sph_rc=1
      fi
    fi
  fi

  rm -rf "${_sph_tmp_dir:?}"
  return "$_sph_rc"
}

# ============================================================================
# _sdk_get_provider_manifest_field
# ============================================================================
# Resolves a top-level metadata key (e.g., instruction_file, skill_dir,
# ignore_file) from a provider plugin's plugin.yaml manifest.
#
# @param ws_root  (string) - Workspace root directory
# @param provider (string) - Provider plugin identifier
# @param field    (string) - Top-level manifest field name
# @returns (string) - Resolved manifest value on stdout
# @pure Read-only manifest inspection
# ============================================================================
_sdk_get_provider_manifest_field() {
  _sgm_ws="$1"
  _sgm_prov="$2"
  _sgm_key="$3"
  _sgm_pdir=""
  if command -v plugin_resolve_dir >/dev/null 2>&1; then
    _sgm_pdir="$(plugin_resolve_dir "$_sgm_prov" 2>/dev/null || true)"
  fi
  if [ -z "$_sgm_pdir" ] || [ ! -f "$_sgm_pdir/plugin.yaml" ]; then
    for _sgm_cand_dir in \
      "${RNEX_PLUGINS_DIR:+$RNEX_PLUGINS_DIR/${_sgm_prov}}" \
      "${SCRIPT_LOCATION:-$_sgm_ws}/plugins/${_sgm_prov}" \
      "${_sgm_ws}/plugins/${_sgm_prov}" \
      "${_sgm_ws}/.rnex/plugins/${_sgm_prov}"; do
      [ -n "$_sgm_cand_dir" ] || continue
      if [ -f "$_sgm_cand_dir/plugin.yaml" ]; then
        _sgm_pdir="$_sgm_cand_dir"
        break
      fi
    done
  fi
  [ -n "$_sgm_pdir" ] && [ -f "$_sgm_pdir/plugin.yaml" ] || return 0
  if command -v plugin_get_field >/dev/null 2>&1; then
    plugin_get_field "$_sgm_pdir" "$_sgm_key"
    return 0
  fi
  awk -v k="$_sgm_key" "$_SDK_AWK_SCALAR_FN"'
    $0 ~ ("^" k ":[ \t]*") {
      val = $0
      sub("^" k ":[ \t]*", "", val)
      print _sdk_clean_scalar(val)
      exit
    }
  ' "$_sgm_pdir/plugin.yaml"
}

# ============================================================================
# rnex_sdk_sync_provider
# ============================================================================
# Contract-driven synchronization template method for AI provider plugins.
# Reads instruction_file, skill_dir, and ignore_file from plugin.yaml and
# reconciles ignore rules, instruction markers, skill projections, and hooks.
#
# @param ws_root  (string) - Workspace root directory
# @param provider (string) - Provider plugin identifier
# @returns 0 on success
# @sideEffects Updates provider instruction file, ignore file, skills, and hooks
# ============================================================================
_sdk_validate_workspace_rel_path() {
  _svwr_ws="${1:-}"
  _svwr_rel="${2:-}"
  [ -n "$_svwr_ws" ] && [ -n "$_svwr_rel" ] || return 1
  case "$_svwr_rel" in
    /*|.|..|*"
"*|*"$(printf '\r')"*) return 1 ;;
  esac
  case "/$_svwr_rel/" in
    */../*) return 1 ;;
  esac
  if _sdk_has_symlink_component "$_svwr_ws" "$_svwr_rel"; then
    return 1
  fi
  if command -v validate_repo_target_path >/dev/null 2>&1; then
    validate_repo_target_path "$_svwr_ws/$_svwr_rel" "$_svwr_ws" 0
    return $?
  fi
  _svwr_ws_canon="$(cd -P -- "$_svwr_ws" 2>/dev/null && pwd -P)" || return 1
  _svwr_probe="$_svwr_ws/$_svwr_rel"
  _svwr_tail=""
  while [ ! -d "$_svwr_probe" ]; do
    [ ! -L "$_svwr_probe" ] || return 1
    _svwr_b="$(basename -- "$_svwr_probe")"
    _svwr_p="$(dirname -- "$_svwr_probe")"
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

rnex_sdk_sync_provider() {
  _ssp_ws="${1:-${RNEX_ROOT:-${NEXUS_DIR:-$PWD}}}"
  _ssp_prov="$2"

  _ssp_ign="$(_sdk_get_provider_manifest_field "$_ssp_ws" "$_ssp_prov" "ignore_file")"
  if [ -n "$_ssp_ign" ]; then
    if ! _sdk_validate_workspace_rel_path "$_ssp_ws" "$_ssp_ign"; then
      log_err "Plugin '$_ssp_prov' declares unsafe ignore_file outside workspace: $_ssp_ign"
      return 1
    fi
    _ssp_ign_cmt="$(_sdk_get_provider_manifest_field "$_ssp_ws" "$_ssp_prov" "ignore_comment")"
    _ssp_ign_msg="$(_sdk_get_provider_manifest_field "$_ssp_ws" "$_ssp_prov" "ignore_message")"
    ensure_provider_ignore "$_ssp_ws/$_ssp_ign" "$_ssp_ign_cmt" "$_ssp_ign_msg"
  fi

  _ssp_instr="$(_sdk_get_provider_manifest_field "$_ssp_ws" "$_ssp_prov" "instruction_file")"
  if [ -n "$_ssp_instr" ]; then
    if ! _sdk_validate_workspace_rel_path "$_ssp_ws" "$_ssp_instr"; then
      log_err "Plugin '$_ssp_prov' declares unsafe instruction_file outside workspace: $_ssp_instr"
      return 1
    fi
    mkdir -p "$(dirname -- "$_ssp_ws/$_ssp_instr")"
    merge_rnex_instructions "$_ssp_ws/$_ssp_instr"
  fi

  _ssp_sk_dir="$(_sdk_get_provider_manifest_field "$_ssp_ws" "$_ssp_prov" "skill_dir")"
  if [ -n "$_ssp_sk_dir" ]; then
    if ! _sdk_validate_workspace_rel_path "$_ssp_ws" "$_ssp_sk_dir"; then
      log_err "Plugin '$_ssp_prov' declares unsafe skill_dir outside workspace: $_ssp_sk_dir"
      return 1
    fi
    if ! provider_option_enabled "$_ssp_prov" "skills" 2>/dev/null; then
      clean_provider_user_skills "$_ssp_ws/$_ssp_sk_dir"
    fi
  fi

  rnex_sdk_sync_provider_hooks "$_ssp_ws" "$_ssp_prov"

  if [ -n "$_ssp_sk_dir" ] && _sdk_is_safe_rel_dir "$_ssp_sk_dir"; then
    _ssp_parent="$(dirname -- "$_ssp_sk_dir")"
    [ "$_ssp_parent" != "." ] && rmdir "$_ssp_ws/$_ssp_parent" 2>/dev/null || true
  fi
  if [ -n "$_ssp_instr" ]; then
    _ssp_iparent="$(dirname -- "$_ssp_instr")"
    [ "$_ssp_iparent" != "." ] && rmdir "$_ssp_ws/$_ssp_iparent" 2>/dev/null || true
  fi
  return 0
}

# ============================================================================
# rnex_sdk_disable_provider
# ============================================================================
# Contract-driven cleanup template method for AI provider plugins on disable.
# Reads instruction_file, skill_dir, and ignore_file from plugin.yaml and
# removes managed skills, hooks, ignore blocks, and instruction blocks.
#
# @param ws_root  (string) - Workspace root directory
# @param provider (string) - Provider plugin identifier
# @returns 0 on success
# @sideEffects Removes managed provider artifacts and empty directories
# ============================================================================
rnex_sdk_disable_provider() {
  _sdp_ws="${1:-${RNEX_ROOT:-${NEXUS_DIR:-$PWD}}}"
  _sdp_prov="$2"

  _sdp_ign="$(_sdk_get_provider_manifest_field "$_sdp_ws" "$_sdp_prov" "ignore_file")"
  if [ -n "$_sdp_ign" ]; then
    if ! _sdk_validate_workspace_rel_path "$_sdp_ws" "$_sdp_ign"; then
      log_err "Plugin '$_sdp_prov' declares unsafe ignore_file outside workspace: $_sdp_ign"
      return 1
    fi
    clean_provider_ignore "$_sdp_ws/$_sdp_ign"
  fi

  _sdp_sk_dir="$(_sdk_get_provider_manifest_field "$_sdp_ws" "$_sdp_prov" "skill_dir")"
  if [ -n "$_sdp_sk_dir" ]; then
    if ! _sdk_validate_workspace_rel_path "$_sdp_ws" "$_sdp_sk_dir"; then
      log_err "Plugin '$_sdp_prov' declares unsafe skill_dir outside workspace: $_sdp_sk_dir"
      return 1
    fi
    clean_provider_user_skills "$_sdp_ws/$_sdp_sk_dir"
  fi

  rnex_sdk_clean_provider_hooks "$_sdp_ws" "$_sdp_prov"

  _sdp_instr="$(_sdk_get_provider_manifest_field "$_sdp_ws" "$_sdp_prov" "instruction_file")"
  if [ -n "$_sdp_instr" ]; then
    if ! _sdk_validate_workspace_rel_path "$_sdp_ws" "$_sdp_instr"; then
      log_err "Plugin '$_sdp_prov' declares unsafe instruction_file outside workspace: $_sdp_instr"
      return 1
    fi
    clean_rnex_instructions "$_sdp_ws/$_sdp_instr"
  fi

  if [ -n "$_sdp_sk_dir" ] && _sdk_is_safe_rel_dir "$_sdp_sk_dir"; then
    rmdir "$_sdp_ws/$_sdp_sk_dir" 2>/dev/null || true
    _sdp_parent="$(dirname -- "$_sdp_sk_dir")"
    [ "$_sdp_parent" != "." ] && rmdir "$_sdp_ws/$_sdp_parent" 2>/dev/null || true
  fi
  if [ -n "$_sdp_instr" ]; then
    _sdp_iparent="$(dirname -- "$_sdp_instr")"
    [ "$_sdp_iparent" != "." ] && rmdir "$_sdp_ws/$_sdp_iparent" 2>/dev/null || true
  fi
  return 0
}

# ============================================================================
# Scoped Plugin Configuration, Repository Metadata & Gitignore SDK Contracts
# ============================================================================
# Dependency Inversion Principle (DIP) & Interface Segregation Principle (ISP):
# Provides clean, read-only workspace/repository/plugin configuration contracts
# and managed .gitignore registration so scoped plugins never parse rnex.yaml
# or .local.rnex.yaml directly.
# ============================================================================

# Internal helper: resolve canonical workspace root and (_sdk_wy, _sdk_wly) paths.
_sdk_resolve_ws_config_files() {
  _sdk_ws="${1:-${RNEX_ROOT:-${NEXUS_DIR:-$PWD}}}"
  if command -v resolve_path >/dev/null 2>&1; then
    _sdk_ws="$(resolve_path "$_sdk_ws" 2>/dev/null || printf '%s' "$_sdk_ws")"
  elif [ -d "$_sdk_ws" ]; then
    _sdk_ws="$(cd "$_sdk_ws" 2>/dev/null && pwd -P)"
  fi

  if [ -n "${NEXUS_DIR:-}" ] && [ "$_sdk_ws" = "$NEXUS_DIR" ] && [ -n "${WORKSPACE_YAML:-}" ]; then
    _sdk_wy="$WORKSPACE_YAML"
    _sdk_wly="${WORKSPACE_LOCAL_YAML:-$_sdk_ws/${RNEX_LOCAL_CONFIG_FILE:-.local.rnex.yaml}}"
  else
    _sdk_wy="$_sdk_ws/${RNEX_CONFIG_FILE:-rnex.yaml}"
    if [ ! -f "$_sdk_wy" ] && [ -f "$_sdk_ws/.rnex.yaml" ]; then
      _sdk_wy="$_sdk_ws/.rnex.yaml"
    fi
    _sdk_wly="$_sdk_ws/${RNEX_LOCAL_CONFIG_FILE:-.local.rnex.yaml}"
  fi
}

# ============================================================================
# rnex_sdk_get_workspace_root
# ============================================================================
# Resolves the canonical physical workspace root directory path.
#
# @param ws_root (string, optional) - Candidate workspace root path
# @returns (string) - Canonical absolute workspace root path on stdout
# @pure
# ============================================================================
rnex_sdk_get_workspace_root() {
  (
    _sdk_resolve_ws_config_files "${1:-}"
    [ -n "$_sdk_ws" ] || exit 1
    printf '%s' "$_sdk_ws"
  )
}

# ============================================================================
# rnex_sdk_get_repos_dir
# ============================================================================
# Resolves the normalized workspace-relative member repositories directory
# (`reposDir`, defaulting to `"repos"`), honoring `.local.rnex.yaml` overrides.
#
# @param ws_root (string, optional) - Workspace root directory
# @returns (string) - Normalized relative directory path on stdout
# @pure
# ============================================================================
rnex_sdk_get_repos_dir() {
  (
    _sdk_resolve_ws_config_files "${1:-}"
    NEXUS_DIR="$_sdk_ws"
    WORKSPACE_YAML="$_sdk_wy"
    WORKSPACE_LOCAL_YAML="$_sdk_wly"
    if command -v yaml_get_repos_dir >/dev/null 2>&1; then
      yaml_get_repos_dir
    else
      printf '%s' "${REPOS_DIR_REL:-repos}"
    fi
  )
}

# ============================================================================
# rnex_sdk_plugin_is_enabled
# ============================================================================
# Determines whether a plugin is declared and enabled in merged workspace
# configuration (`.local.rnex.yaml` > `rnex.yaml`).
#
# @param ws_root     (string) - Workspace root directory
# @param plugin_name (string) - Target plugin identifier
# @returns 0 if enabled, 1 if disabled or undeclared
# @pure
# ============================================================================
rnex_sdk_plugin_is_enabled() {
  [ $# -ge 2 ] && [ -n "$2" ] || return 1
  (
    _sdk_resolve_ws_config_files "$1"
    NEXUS_DIR="$_sdk_ws"
    RNEX_ROOT="$_sdk_ws"
    WORKSPACE_YAML="$_sdk_wy"
    WORKSPACE_LOCAL_YAML="$_sdk_wly"
    provider_plugin_enabled "$2"
  )
}

# ============================================================================
# rnex_sdk_plugin_has_config
# ============================================================================
# Checks whether a nested configuration key path `plugins.<plugin>.<key1>...`
# is explicitly declared in `.local.rnex.yaml` or `rnex.yaml`.
#
# @param ws_root     (string) - Workspace root directory
# @param plugin_name (string) - Target plugin identifier
# @param keys...     (string) - One or more nested key path segments
# @returns 0 if declared in either manifest file; 1 if absent
# @pure
# ============================================================================
rnex_sdk_plugin_has_config() {
  [ $# -ge 3 ] || return 1
  (
    _sdk_resolve_ws_config_files "$1"
    _sp_plugin="$2"
    shift 2
    if [ -f "$_sdk_wly" ] && rnex_yaml_has_path "$_sdk_wly" "plugins" "$_sp_plugin" "$@"; then
      exit 0
    fi
    if [ -f "$_sdk_wy" ] && rnex_yaml_has_path "$_sdk_wy" "plugins" "$_sp_plugin" "$@"; then
      exit 0
    fi
    exit 1
  )
}

# ============================================================================
# rnex_sdk_plugin_validate_config_map
# ============================================================================
# Validates that a nested configuration path `plugins.<plugin>.<key1>...`
# (whenever declared in `.local.rnex.yaml` or `rnex.yaml`) is a YAML mapping
# object rather than a stray scalar or sequence.
#
# @param ws_root     (string) - Workspace root directory
# @param plugin_name (string) - Target plugin identifier
# @param keys...     (string) - Nested key path segments
# @returns 0 if valid mapping ( in at least one file ); 1 if absent; 2 if non-mapping
# @pure
# ============================================================================
rnex_sdk_plugin_validate_config_map() {
  [ $# -ge 3 ] || return 1
  (
    set +e
    _sdk_resolve_ws_config_files "$1"
    _sp_plugin="$2"
    shift 2
    _any_found=0
    for _f in "$_sdk_wly" "$_sdk_wy"; do
      [ -f "$_f" ] || continue
      rnex_yaml_is_path_mapping "$_f" "plugins" "$_sp_plugin" "$@"
      _rc=$?
      if [ "$_rc" -eq 2 ]; then
        exit 2
      elif [ "$_rc" -eq 0 ]; then
        _any_found=1
      fi
    done
    [ "$_any_found" -eq 1 ] && exit 0
    exit 1
  )
}

# ============================================================================
# rnex_sdk_plugin_get_config_scalar
# ============================================================================
# Resolves a single-line scalar setting at `plugins.<plugin>.<key1>...` with
# strict `.local.rnex.yaml` > `rnex.yaml` override precedence.
# Distinguishes omitted keys (exit 1) from explicitly empty `""` scalars (exit 0)
# and malformed/non-scalar values (exit 2) for Fail-Fast validation.
#
# @param ws_root     (string) - Workspace root directory
# @param plugin_name (string) - Target plugin identifier
# @param keys...     (string) - Nested key path segments
# @returns Unquoted scalar on stdout (exit 0); exit 1 if omitted; exit 2 if invalid
# @pure
# ============================================================================
rnex_sdk_plugin_get_config_scalar() {
  [ $# -ge 3 ] || return 1
  (
    set +e
    _sdk_resolve_ws_config_files "$1"
    _sp_plugin="$2"
    shift 2
    for _f in "$_sdk_wly" "$_sdk_wy"; do
      [ -f "$_f" ] || continue
      if rnex_yaml_has_path "$_f" "plugins" "$_sp_plugin" "$@"; then
        rnex_yaml_get_path_scalar "$_f" "plugins" "$_sp_plugin" "$@"
        exit $?
      fi
    done
    exit 1
  )
}

# ============================================================================
# rnex_sdk_plugin_get_config_json
# ============================================================================
# Resolves a nested YAML mapping at `plugins.<plugin>.<key1>...` with atomic
# block replacement (`.local.rnex.yaml` > `rnex.yaml`) and serializes it into
# 2-space-indented strict RFC 8259 JSON.
#
# @param ws_root     (string) - Workspace root directory
# @param plugin_name (string) - Target plugin identifier
# @param keys...     (string) - Nested key path segments
# @returns JSON object string on stdout (exit 0); exit 1 if omitted; exit 2 if invalid
# @pure
# ============================================================================
rnex_sdk_plugin_get_config_json() {
  [ $# -ge 3 ] || return 1
  (
    set +e
    _sdk_resolve_ws_config_files "$1"
    _sp_plugin="$2"
    shift 2
    for _f in "$_sdk_wly" "$_sdk_wy"; do
      [ -f "$_f" ] || continue
      if rnex_yaml_has_path "$_f" "plugins" "$_sp_plugin" "$@"; then
        rnex_yaml_is_path_mapping "$_f" "plugins" "$_sp_plugin" "$@"
        _mrc=$?
        [ "$_mrc" -eq 0 ] || exit 2
        _blk="$(rnex_yaml_extract_path_block "$_f" "plugins" "$_sp_plugin" "$@")" || exit 2
        _json="$(printf '%s\n' "$_blk" | rnex_yaml_block_to_json 2>/dev/null)" || exit 2
        [ "$_json" = "null" ] && _json="{}"
        case "$_json" in
          "{"*) printf '%s\n' "$_json"; exit 0 ;;
          *) exit 2 ;;
        esac
      fi
    done
    exit 1
  )
}

# ============================================================================
# rnex_sdk_plugin_get_config_seq_records
# ============================================================================
# Resolves a nested YAML sequence at `plugins.<plugin>.<key1>...` with strict
# atomic replacement precedence (`.local.rnex.yaml` > `rnex.yaml`).
# Distinguishes omitted keys (exit 1) from explicitly empty lists `[]` (exit 0,
# empty stdout) and malformed/non-sequence values (exit 2) for Fail-Fast checks.
#
# Each sequence element is emitted on stdout as a `\037`-delimited record:
#   - Scalar element:  `S\037<raw_value>`
#   - Mapping element: `M\037<has_f1>\037<val_f1>[\037<has_f2>\037<val_f2>...]`
#
# @param ws_root     (string) - Workspace root directory
# @param plugin_name (string) - Target plugin identifier
# @param fields_csv  (string) - Comma-separated mapping fields to project
# @param keys...     (string) - Nested key path segments
# @returns Record lines on stdout (exit 0); exit 1 if omitted; exit 2 if invalid
# @pure
# ============================================================================
rnex_sdk_plugin_get_config_seq_records() {
  [ $# -ge 4 ] || return 1
  (
    set +e
    _sdk_resolve_ws_config_files "$1"
    _sp_plugin="$2"
    _sp_fields="$3"
    shift 3
    for _f in "$_sdk_wly" "$_sdk_wy"; do
      [ -f "$_f" ] || continue
      if rnex_yaml_has_path "$_f" "plugins" "$_sp_plugin" "$@"; then
        rnex_yaml_is_path_sequence "$_f" "plugins" "$_sp_plugin" "$@"
        _src=$?
        [ "$_src" -eq 0 ] || exit 2
        _blk="$(rnex_yaml_extract_path_block "$_f" "plugins" "$_sp_plugin" "$@")" || exit 2
        _old_ifs="$IFS"
        set -f
        IFS=','
        # shellcheck disable=SC2086
        set -- $_sp_fields
        IFS="$_old_ifs"
        set +f
        _recs="$(printf '%s\n' "$_blk" | rnex_yaml_seq_block_to_records "$@" 2>/dev/null)" || exit 2
        [ -n "$_recs" ] && printf '%s\n' "$_recs"
        exit 0
      fi
    done
    exit 1
  )
}

# ============================================================================
# rnex_sdk_list_repos
# ============================================================================
# Enumerates all configured member repository identifiers in declaration order
# across `rnex.yaml` and `.local.rnex.yaml` (deduplicated).
#
# @param ws_root (string, optional) - Workspace root directory
# @returns Newline-delimited repository names on stdout
# @pure
# ============================================================================
rnex_sdk_list_repos() {
  (
    _sdk_resolve_ws_config_files "${1:-}"
    NEXUS_DIR="$_sdk_ws"
    WORKSPACE_YAML="$_sdk_wy"
    WORKSPACE_LOCAL_YAML="$_sdk_wly"
    yaml_list_repos
  )
}

# ============================================================================
# rnex_sdk_repo_is_enabled
# ============================================================================
# Canonical read-only predicate checking whether a member repository is enabled
# in merged workspace configuration (`.local.rnex.yaml` > `rnex.yaml`).
#
# @param ws_root   (string) - Workspace root directory
# @param repo_name (string) - Member repository name
# @returns 0 if enabled, 1 if disabled
# @pure
# ============================================================================
rnex_sdk_repo_is_enabled() {
  [ $# -ge 2 ] && [ -n "$2" ] || return 1
  (
    _sdk_resolve_ws_config_files "$1"
    NEXUS_DIR="$_sdk_ws"
    WORKSPACE_YAML="$_sdk_wy"
    WORKSPACE_LOCAL_YAML="$_sdk_wly"
    repo_is_enabled "$2"
  )
}

# ============================================================================
# rnex_sdk_repo_is_readonly
# ============================================================================
# Canonical read-only predicate checking whether a member repository is
# configured as read-only (`readonly: true`, `mode: readonly`, `access: readonly`)
# in merged workspace configuration (`.local.rnex.yaml` > `rnex.yaml`).
#
# @param ws_root   (string) - Workspace root directory
# @param repo_name (string) - Member repository name
# @returns 0 if read-only, 1 if read-write
# @pure
# ============================================================================
rnex_sdk_repo_is_readonly() {
  [ $# -ge 2 ] && [ -n "$2" ] || return 1
  (
    _sdk_resolve_ws_config_files "$1"
    NEXUS_DIR="$_sdk_ws"
    WORKSPACE_YAML="$_sdk_wy"
    WORKSPACE_LOCAL_YAML="$_sdk_wly"
    repo_is_readonly "$2"
  )
}

# ============================================================================
# rnex_sdk_repo_get_path
# ============================================================================
# Resolves the normalized workspace-relative folder path (or explicit custom
# `path`) for a member repository under `reposDir`.
#
# @param ws_root   (string) - Workspace root directory
# @param repo_name (string) - Member repository name
# @returns Normalized repository folder path on stdout
# @pure
# ============================================================================
rnex_sdk_repo_get_path() {
  [ $# -ge 2 ] && [ -n "$2" ] || return 1
  (
    _sdk_resolve_ws_config_files "$1"
    NEXUS_DIR="$_sdk_ws"
    WORKSPACE_YAML="$_sdk_wy"
    WORKSPACE_LOCAL_YAML="$_sdk_wly"
    repo_get_workspace_rel_path "$2"
  )
}

# ============================================================================
# rnex_sdk_list_repos_metadata
# ============================================================================
# Enumerates all configured member repositories with their resolved metadata in
# a single pass, emitting tab-delimited records:
#   <repo_name>\t<enabled:true|false>\t<readonly:true|false>\t<rel_path>
#
# @param ws_root (string, optional) - Workspace root directory
# @returns Tab-delimited repository metadata lines on stdout
# @pure
# ============================================================================
rnex_sdk_list_repos_metadata() {
  (
    _sdk_resolve_ws_config_files "${1:-}"
    NEXUS_DIR="$_sdk_ws"
    WORKSPACE_YAML="$_sdk_wy"
    WORKSPACE_LOCAL_YAML="$_sdk_wly"
    yaml_list_repos | while IFS= read -r _slrm_name || [ -n "$_slrm_name" ]; do
      [ -n "$_slrm_name" ] || continue
      _slrm_en="false"
      repo_is_enabled "$_slrm_name" && _slrm_en="true"
      _slrm_ro="false"
      repo_is_readonly "$_slrm_name" && _slrm_ro="true"
      _slrm_path="$(repo_get_workspace_rel_path "$_slrm_name")"
      printf '%s\t%s\t%s\t%s\n' "$_slrm_name" "$_slrm_en" "$_slrm_ro" "$_slrm_path"
    done
  )
}

# ============================================================================
# rnex_sdk_register_gitignore_entries
# ============================================================================
# Registers one or more plugin-managed `.gitignore` entries inside the plugin's
# encapsulated scope (`.rnex/plugins/<plugin_name>/.gitignore_entries`) and
# reconciles the workspace root `.gitignore` delimited block.
#
# @param ws_root     (string) - Workspace root directory
# @param plugin_name (string) - Owning plugin identifier (allowlist-validated)
# @param entries...  (string) - Managed `.gitignore` entries to register
# @returns 0 on success; 1 on invalid plugin identifier or workspace root
# @sideEffects Writes `.rnex/plugins/<plugin>/.gitignore_entries` and reconciles `.gitignore`
# ============================================================================
rnex_sdk_register_gitignore_entries() {
  [ $# -ge 2 ] || return 1
  _srge_ws="$1"
  _srge_plugin="$2"
  shift 2

  case "$_srge_plugin" in
    *[!a-zA-Z0-9._-]*|""|.|..) return 1 ;;
  esac

  (
    _sdk_resolve_ws_config_files "$_srge_ws"
    [ -d "$_sdk_ws" ] || exit 1
    _srge_pdir="$_sdk_ws/.rnex/plugins/$_srge_plugin"
    _srge_file="$_srge_pdir/.gitignore_entries"

    _srge_lock="$_sdk_ws/.rnex/tmp/gitignore.lock"
    _SDK_LOCK_OWNER=""
    _RNEX_LOCK_OWNER=""
    _srge_tmp=""
    _srge_dedup=""
    _srge_cleanup() {
      [ -n "${_srge_tmp:-}" ] && rm -f "$_srge_tmp" 2>/dev/null || true
      [ -n "${_srge_dedup:-}" ] && rm -f "$_srge_dedup" 2>/dev/null || true
      _sdk_lock_release "$_srge_lock"
    }
    trap '_srge_cleanup' EXIT
    trap '_srge_cleanup; exit 130' INT
    trap '_srge_cleanup; exit 143' TERM
    trap '_srge_cleanup; exit 129' HUP
    _sdk_lock_acquire "$_srge_lock" || exit 1
    _srge_rc=0
    if [ $# -eq 0 ]; then
      rm -f "$_srge_file"
    else
      mkdir -p "$_srge_pdir" || exit 1
      _srge_tmp="$(mktemp "$_srge_pdir/.tmp.gitignore_entries.XXXXXX")" || exit 1
      : > "$_srge_tmp"
      for _srge_item in "$@"; do
        [ -n "$_srge_item" ] || continue
        printf '%s\n' "$_srge_item" >> "$_srge_tmp"
      done
      _srge_dedup="${_srge_tmp}.dedup"
      if awk '!seen[$0]++' "$_srge_tmp" > "$_srge_dedup" && mv "$_srge_dedup" "$_srge_tmp"; then
        _srge_dedup=""
        if [ -f "$_srge_file" ] && cmp -s "$_srge_tmp" "$_srge_file"; then
          rm -f "$_srge_tmp"
          _srge_tmp=""
        else
          if mv "$_srge_tmp" "$_srge_file"; then
            _srge_tmp=""
          else
            rm -f "$_srge_tmp"
            _srge_tmp=""
            _srge_rc=1
          fi
        fi
      else
        rm -f "$_srge_tmp" "$_srge_dedup"
        _srge_tmp=""
        _srge_dedup=""
        _srge_rc=1
      fi
    fi

    if [ "$_srge_rc" -eq 0 ]; then
      if ! command -v reconcile_gitignore >/dev/null 2>&1 && [ -n "${RNEX_LIB_DIR:-}" ] && [ -f "$RNEX_LIB_DIR/ai.sh" ]; then
        # shellcheck source=/dev/null
        . "$RNEX_LIB_DIR/ai.sh" 2>/dev/null || true
      fi
      if command -v reconcile_gitignore >/dev/null 2>&1; then
        NEXUS_DIR="$_sdk_ws" WORKSPACE_YAML="$_sdk_wy" WORKSPACE_LOCAL_YAML="$_sdk_wly" \
          _RNEX_GITIGNORE_LOCK_HELD=1 _sync_quiet=1 reconcile_gitignore "$_sdk_ws" || _srge_rc=$?
      fi
    fi
    exit "$_srge_rc"
  )
}

# ============================================================================
# rnex_sdk_unregister_gitignore_entries
# ============================================================================
# Removes all managed `.gitignore` entries registered by `<plugin_name>` and
# reconciles the workspace root `.gitignore` delimited block.
#
# @param ws_root     (string) - Workspace root directory
# @param plugin_name (string) - Owning plugin identifier
# @returns 0 on success; 1 on invalid plugin identifier
# @sideEffects Deletes `.rnex/plugins/<plugin>/.gitignore_entries` and reconciles `.gitignore`
# ============================================================================
rnex_sdk_unregister_gitignore_entries() {
  [ $# -ge 2 ] || return 1
  rnex_sdk_register_gitignore_entries "$1" "$2"
}
