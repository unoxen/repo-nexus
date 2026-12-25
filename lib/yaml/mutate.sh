#!/bin/sh
# shellcheck shell=sh
# ============================================================================
# lib/yaml/mutate.sh — Atomic YAML section CRUD, repo/plugin add/remove/set
# ============================================================================

# Create a skeletal .local.rnex.yaml file if it does not yet exist.
_ensure_local_yaml_file_unlocked() {
  _ely_sec="${1:-}"
  if [ ! -f "$WORKSPACE_LOCAL_YAML" ]; then
    _ely_dir="${WORKSPACE_LOCAL_YAML%/*}"
    [ -n "$_ely_dir" ] && [ "$_ely_dir" != "$WORKSPACE_LOCAL_YAML" ] || _ely_dir="."
    _ely_tmp="$(rnex_mktemp_in "$_ely_dir" ".rnex_local_yaml")" || return 1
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

# Insert a formatted YAML entry block (from $3 file) under top-level section $2 in file $1.
_yaml_insert_section_entry_unlocked() {
  _yise_file="$1"; _yise_sec="$2"; _yise_entry_file="$3"
  _yise_dir="${_yise_file%/*}"
  [ -n "$_yise_dir" ] && [ "$_yise_dir" != "$_yise_file" ] || _yise_dir="."
  _yise_tmp="$(rnex_mktemp_in "$_yise_dir" ".rnex_yaml")" || return 1

  if [ ! -s "$_yise_file" ]; then
    {
      printf '%s:\n' "$_yise_sec"
      cat "$_yise_entry_file"
    } > "$_yise_tmp" && rnex_atomic_write_file "$_yise_file" "$_yise_tmp"
    _yise_rc=$?
    rm -f "$_yise_tmp" 2>/dev/null || true
    return "$_yise_rc"
  fi

  # shellcheck disable=SC2016
  if LC_ALL=C _YISE_SEC="$_yise_sec" _YISE_ENTRY="$_yise_entry_file" awk "${_RNEX_YAML_AWK_LEX}"'
    BEGIN { sec = ENVIRON["_YISE_SEC"]; entry_file = ENVIRON["_YISE_ENTRY"]; added = 0 }
    function emit_entry(    line) {
      while ((getline line < entry_file) > 0) print line
      close(entry_file)
    }
    !added {
      cl = strip_comment($0)
      if (cl != "" && substr(cl, 1, 1) !~ /[ \t]/) {
        cp = find_colon(cl)
        if (cp > 0 && unquote_val(substr(cl, 1, cp - 1)) == sec) {
          pv = tolower(trim(substr(cl, cp + 1)))
          if (pv == "" || pv == "{}" || pv == "[]" || pv == "null" || pv == "~") {
            printf "%s:\n", sec
            emit_entry()
            added = 1
            next
          }
        }
      }
    }
    { print }
    END {
      if (!added) {
        printf "\n%s:\n", sec
        emit_entry()
      }
    }
  ' "$_yise_file" > "$_yise_tmp"; then
    rnex_atomic_write_file "$_yise_file" "$_yise_tmp"
    return $?
  fi
  rm -f "$_yise_tmp"
  return 1
}

# Update or insert $field: $value under $item in top-level section $sec.
_yaml_section_set_unlocked() {
  _yss_file="$1"; _yss_sec="$2"; _yss_item="$3"; _yss_field="$4"; _yss_value="$5"
  _yaml_validate_scalar "$_yss_item" || { log_err "Unsafe newline in YAML key"; return 1; }
  _yaml_validate_scalar "$_yss_field" || { log_err "Unsafe newline in YAML field"; return 1; }
  _yaml_validate_scalar "$_yss_value" || { log_err "Unsafe newline in YAML value"; return 1; }
  _yss_item_fmt="$(_yaml_format_scalar "$_yss_item")"
  _yss_value="$(_yaml_format_scalar "$_yss_value")"
  _yss_dir="${_yss_file%/*}"
  [ -n "$_yss_dir" ] && [ "$_yss_dir" != "$_yss_file" ] || _yss_dir="."

  if [ ! -s "$_yss_file" ]; then
    _tmp="$(rnex_mktemp_in "$_yss_dir" ".rnex_yaml")" || return 1
    printf '%s:\n  %s:\n    %s: %s\n' "$_yss_sec" "$_yss_item_fmt" "$_yss_field" "$_yss_value" > "$_tmp" && \
      rnex_atomic_write_file "$_yss_file" "$_tmp"
    return $?
  fi

  _tmp="$(rnex_mktemp_in "$_yss_dir" ".rnex_yaml")" || return 1
  # shellcheck disable=SC2016
  if LC_ALL=C _YSS_SEC="$_yss_sec" _YSS_ITEM="$_yss_item" _YSS_ITEM_FMT="$_yss_item_fmt" \
    _YSS_FIELD="$_yss_field" _YSS_VAL="$_yss_value" \
    awk "${_RNEX_YAML_AWK_LEX}"'
    function is_empty_rhs(rhs,    lc) {
      lc = tolower(trim(rhs))
      return (lc == "" || lc == "{}" || lc == "[]" || lc == "null" || lc == "~")
    }
    function expand_inline_map_set(s, ipad, ppad, field, value,    segs, n, i, cp, rk, rv, updated) {
      n = split_flow_csv(substr(s, 2, length(s) - 2), segs); updated = 0
      printf "%s%s:\n", ipad, ITEM_FMT
      for (i = 1; i <= n; i++) {
        cp = find_colon(segs[i])
        if (cp > 0) {
          rk = trim(substr(segs[i], 1, cp - 1))
          rv = trim(substr(segs[i], cp + 1))
          if (unquote_val(rk) == field) {
            printf "%s%s: %s\n", ppad, field, value
            updated = 1
          } else {
            printf "%s%s: %s\n", ppad, rk, rv
          }
        }
      }
      if (!updated) printf "%s%s: %s\n", ppad, field, value
    }
    BEGIN {
      sec = ENVIRON["_YSS_SEC"]; item = ENVIRON["_YSS_ITEM"]
      ITEM_FMT = ENVIRON["_YSS_ITEM_FMT"]; field = ENVIRON["_YSS_FIELD"]; value = ENVIRON["_YSS_VAL"]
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
        if (cp > 0 && unquote_val(substr(tr, 1, cp - 1)) == sec) { seen_sec = 1; p1_in_sec = 1; p1_in_target = 0 }
        else { p1_in_sec = 0; p1_in_target = 0 }
        next
      }
      if (!p1_in_sec) next
      if (p1_sec_ind == -1 && ind > 0) p1_sec_ind = ind
      if (p1_in_target && ind <= p1_sec_ind) p1_in_target = 0
      if (ind == p1_sec_ind) {
        if (sec == "plugins" && is_seq_line(tr)) {
          sv = trim(substr(tr, 2)); cp = find_colon(sv)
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
        if (p2_in_target) { p2_blanks[++p2_blank_cnt] = $0; next }
        print; next
      }
      match(cl, /^[ \t]*/); ind = RLENGTH; tr = substr(cl, ind + 1)
      if (tr == "") { print; next }

      if (ind == 0 && !is_seq_line(tr)) {
        if (p2_in_target && !p2_field_set) { printf "%s%s: %s\n", ppad, field, value; p2_field_set = 1 }
        if (p2_in_target) { for (_b = 1; _b <= p2_blank_cnt; _b++) print p2_blanks[_b]; p2_blank_cnt = 0 }
        p2_in_target = 0
        cp = find_colon(tr)
        if (cp > 0 && unquote_val(substr(tr, 1, cp - 1)) == sec) {
          p2_in_sec = 1; pv0 = trim(substr(tr, cp + 1))
          if (!has_item && !p2_added) {
            if (is_empty_rhs(pv0)) printf "%s:\n%s%s:\n%s%s: %s\n", sec, ipad, ITEM_FMT, ppad, field, value
            else { print; printf "%s%s:\n%s%s: %s\n", ipad, ITEM_FMT, ppad, field, value }
            p2_added = 1; next
          }
          if (is_empty_rhs(pv0)) { printf "%s:\n", sec; next }
          print; next
        }
        p2_in_sec = 0; print; next
      }

      if (p2_in_sec && ind == sec_ind) {
        if (p2_in_target && !p2_field_set) { printf "%s%s: %s\n", ppad, field, value; p2_field_set = 1 }
        if (p2_in_target) { for (_b = 1; _b <= p2_blank_cnt; _b++) print p2_blanks[_b]; p2_blank_cnt = 0; p2_in_target = 0 }
        if (has_item && sec == "plugins" && is_seq_line(tr)) {
          sv = trim(substr(tr, 2)); cp = find_colon(sv)
          if (cp > 0) sv = trim(substr(sv, 1, cp - 1))
          if (unquote_val(sv) == item) { printf "%s%s:\n%s%s: %s\n", ipad, ITEM_FMT, ppad, field, value; p2_field_set = 1; next }
        } else if (has_item && !is_seq_line(tr)) {
          cp = find_colon(tr)
          if (cp > 0 && unquote_val(substr(tr, 1, cp - 1)) == item) {
            pv = trim(substr(tr, cp + 1))
            if (pv == "") { p2_in_target = 1; p2_field_set = 0; print; next }
            if (is_empty_rhs(pv)) { printf "%s%s:\n%s%s: %s\n", ipad, ITEM_FMT, ppad, field, value; p2_field_set = 1; next }
            if (substr(pv, 1, 1) == "{" && substr(pv, length(pv), 1) == "}") { expand_inline_map_set(pv, ipad, ppad, field, value); p2_field_set = 1; next }
            if (sec == "plugins" && is_bool_state(unquote_val(pv))) {
              prev_b = unquote_val(pv)
              printf "%s%s:\n", ipad, ITEM_FMT
              if (field != "enabled") printf "%senabled: %s\n", ppad, prev_b
              printf "%s%s: %s\n", ppad, field, value
              p2_field_set = 1; next
            }
          }
        }
        print; next
      }

      if (p2_in_target) {
        if (ind < sec_ind) {
          if (!p2_field_set) { printf "%s%s: %s\n", ppad, field, value; p2_field_set = 1 }
          for (_b = 1; _b <= p2_blank_cnt; _b++) print p2_blanks[_b]
          p2_blank_cnt = 0; p2_in_target = 0; print; next
        }
        for (_b = 1; _b <= p2_blank_cnt; _b++) print p2_blanks[_b]
        p2_blank_cnt = 0
        if (ind == prop_ind && !is_seq_line(tr)) {
          cp = find_colon(tr)
          if (cp > 0 && unquote_val(substr(tr, 1, cp - 1)) == field) {
            printf "%s%s: %s\n", ppad, field, value
            p2_field_set = 1; next
          }
        }
        print; next
      }

      print
    }
    END {
      if (p2_in_target && !p2_field_set) { printf "%s%s: %s\n", ppad, field, value; p2_field_set = 1 }
      if (p2_in_target) { for (_b = 1; _b <= p2_blank_cnt; _b++) print p2_blanks[_b]; p2_blank_cnt = 0 }
      if (!seen_sec && !p2_added) printf "\n%s:\n%s%s:\n%s%s: %s\n", sec, ipad, ITEM_FMT, ppad, field, value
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
  [ -f "$_ysr_file" ] && [ -s "$_ysr_file" ] || return 0
  _ysr_dir="${_ysr_file%/*}"
  [ -n "$_ysr_dir" ] && [ "$_ysr_dir" != "$_ysr_file" ] || _ysr_dir="."
  _tmp="$(rnex_mktemp_in "$_ysr_dir" ".rnex_yaml")" || return 1
  # shellcheck disable=SC2016
  if LC_ALL=C _YSR_SEC="$_ysr_sec" _YSR_NAME="$_ysr_name" awk "${_RNEX_YAML_AWK_LEX}"'
    BEGIN { sec = ENVIRON["_YSR_SEC"]; name = ENVIRON["_YSR_NAME"]; in_sec = 0; sec_indent = -1; skip = 0; skip_indent = -1 }
    {
      cl = strip_comment($0)
      if (cl == "") { if (!skip) print; next }
      match(cl, /^[ \t]*/); ind = RLENGTH; tr = substr(cl, ind + 1)
      if (tr == "") { if (!skip) print; next }

      if (ind == 0 && !is_seq_line(tr)) {
        skip = 0; skip_indent = -1
        cp = find_colon(tr)
        if (cp > 0 && unquote_val(substr(tr, 1, cp - 1)) == sec) { in_sec = 1; sec_indent = -1 }
        else { in_sec = 0; sec_indent = -1 }
        print; next
      }
      if (!in_sec) { print; next }
      if (sec_indent == -1 && ind > 0) sec_indent = ind
      if (skip) { if (ind > skip_indent) next; skip = 0; skip_indent = -1 }

      if (ind == sec_indent) {
        if (is_seq_line(tr)) {
          sv = trim(substr(tr, 2)); cp = find_colon(sv)
          if (cp > 0) sv = trim(substr(sv, 1, cp - 1))
          if (unquote_val(sv) == name) { skip = 1; skip_indent = ind; next }
        } else {
          cp = find_colon(tr)
          if (cp > 0 && unquote_val(substr(tr, 1, cp - 1)) == name) { skip = 1; skip_indent = ind; next }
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

# ---- Plugin Mutations ------------------------------------------------------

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
  _target_dir="${_target_file%/*}"
  [ -n "$_target_dir" ] && [ "$_target_dir" != "$_target_file" ] || _target_dir="."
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
    _entry_tmp="$(rnex_mktemp_in "$_target_dir" ".rnex_entry")" || return 1
    if [ -n "$_cfg_lines" ]; then
      printf '  %s:\n%s\n' "$_name_fmt" "$_cfg_lines" > "$_entry_tmp"
    else
      printf '  %s: {}\n' "$_name_fmt" > "$_entry_tmp"
    fi
    _yep_rc=0
    _yaml_insert_section_entry_unlocked "$_target_file" "plugins" "$_entry_tmp" || _yep_rc=$?
    rm -f "$_entry_tmp" 2>/dev/null || true
    return "$_yep_rc"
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

# ---- Repository Mutations --------------------------------------------------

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

  _yar_dir="${WORKSPACE_YAML%/*}"
  [ -n "$_yar_dir" ] && [ "$_yar_dir" != "$WORKSPACE_YAML" ] || _yar_dir="."
  _entry_tmp="$(rnex_mktemp_in "$_yar_dir" ".rnex_entry")" || return 1
  {
    printf '  %s:\n    url: %s\n' "$_name_fmt" "$_url_fmt"
    [ "$_enabled" = "false" ] && printf '    enabled: false\n'
    [ "$_readonly" = "true" ] && printf '    readonly: true\n'
    [ -n "$_branch_fmt" ] && printf '    branch: %s\n' "$_branch_fmt"
  } > "$_entry_tmp"
  _yar_rc=0
  _yaml_insert_section_entry_unlocked "$WORKSPACE_YAML" "repos" "$_entry_tmp" || _yar_rc=$?
  rm -f "$_entry_tmp" 2>/dev/null || true
  return "$_yar_rc"
}

yaml_add_repo() {
  _yaml_with_lock "$WORKSPACE_YAML" _yaml_add_repo_unlocked "$@"
}

_yaml_remove_repo_from_file() {
  _yaml_section_remove "$1" "repos" "$2"
}

yaml_remove_repo() {
  _name="$1"
  _yaml_with_lock "$WORKSPACE_YAML" _yaml_remove_repo_from_file "$WORKSPACE_YAML" "$_name" || return 1
  _yaml_with_lock "$WORKSPACE_LOCAL_YAML" _yaml_remove_repo_from_file "$WORKSPACE_LOCAL_YAML" "$_name"
}

_yaml_set_in_file() {
  _yaml_section_set "$1" "repos" "$2" "$3" "$4"
}

yaml_set() {
  _yaml_set_in_file "$WORKSPACE_YAML" "$1" "$2" "$3"
}

_yaml_set_local_locked() {
  _ensure_local_yaml_file_unlocked "repos" || return 1
  _yaml_section_set_unlocked "$WORKSPACE_LOCAL_YAML" "repos" "$1" "$2" "$3"
}

yaml_set_local() {
  _yaml_with_lock "$WORKSPACE_LOCAL_YAML" _yaml_set_local_locked "$1" "$2" "$3"
}
