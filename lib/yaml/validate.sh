#!/bin/sh
# shellcheck shell=sh
# ============================================================================
# lib/yaml/validate.sh — Workspace manifest schema audit & plugin defaults
# ============================================================================

# Audit a single YAML configuration file for deprecated schema keys and malformed hook items.
_yaml_audit_config_file() {
  _yacf_f="$1"
  [ -f "$_yacf_f" ] || return 0
  awk '
    /^[ \t]*#/ || /^[ \t]*$/ { next }
    { match($0, /^[ \t]*/); indent = RLENGTH; trimmed = substr($0, indent + 1) }
    trimmed ~ /^([#]|$)/ { next }

    indent == 0 && trimmed ~ /^repos_dir:[ \t]*/ { printf "LEGACY_REPOS_DIR|%d|repos_dir\n", NR; in_rnex_hooks = 0; in_plugins = 0; plugin_entry_indent = -1; plugin_setting_indent = -1; next }
    indent == 0 && trimmed ~ /^rnex_hooks:[ \t]*(#.*)?$/ { printf "LEGACY_RNEX_HOOKS|%d|%s\n", NR, trimmed; in_rnex_hooks = 0; in_plugins = 0; plugin_entry_indent = -1; plugin_setting_indent = -1; next }
    indent == 0 && trimmed ~ /^rnex-hooks:[ \t]*(#.*)?$/ { printf "LEGACY_RNEX_HOOKS_KEBAB|%d|%s\n", NR, trimmed; in_rnex_hooks = 0; in_plugins = 0; plugin_entry_indent = -1; plugin_setting_indent = -1; next }
    indent == 0 && trimmed ~ /^git_hooks:[ \t]*/ { printf "LEGACY_GIT_HOOKS|%d|%s\n", NR, trimmed; in_rnex_hooks = 0; in_plugins = 0; plugin_entry_indent = -1; plugin_setting_indent = -1; next }
    indent == 0 && trimmed ~ /^sources:[ \t]*/ { printf "LEGACY_ROOT_SOURCES|%d|%s\n", NR, trimmed; in_rnex_hooks = 0; in_plugins = 0; plugin_entry_indent = -1; plugin_setting_indent = -1; next }

    indent == 0 && trimmed ~ /^plugins:[ \t]*(#.*)?$/ {
      in_plugins = 1; plugins_child_indent = -1; plugin_entry_indent = -1; plugin_setting_indent = -1; in_rnex_hooks = 0; in_hooks_sub = 0; next
    }
    indent == 0 && trimmed ~ /^rnexHooks:[ \t]*(#.*)?$/ {
      in_rnex_hooks = 1; hooks_child_indent = -1; in_hooks_sub = 0; in_plugins = 0; plugin_entry_indent = -1; plugin_setting_indent = -1; next
    }
    indent == 0 && trimmed ~ /^[a-zA-Z0-9_.-]+:/ {
      in_rnex_hooks = 0; in_hooks_sub = 0; in_plugins = 0; plugin_entry_indent = -1; plugin_setting_indent = -1; next
    }

    in_plugins {
      if (plugins_child_indent < 0) plugins_child_indent = indent
      if (indent == plugins_child_indent && trimmed ~ /^[a-zA-Z0-9_.-]+:[ \t]*(\{\})?[ \t]*(#.*)?$/) {
        plugin_entry_indent = indent; plugin_setting_indent = -1; in_hooks_sub = 0; next
      }
      if (plugin_entry_indent >= 0 && indent > plugin_entry_indent) {
        if (trimmed !~ /^-/ && plugin_setting_indent < 0) plugin_setting_indent = indent
        if (indent == plugin_setting_indent && trimmed !~ /^-/ && trimmed ~ /^[a-zA-Z0-9_.-]+:[ \t]*/) {
          k = trimmed; sub(/:.*/, "", k)
          if (k ~ /_/) printf "LEGACY_PLUGIN_KEY|%d|%s\n", NR, k
        }
      }
    }

    trimmed ~ /^hooks:[ \t]*(#.*)?$/ && indent > 0 { in_hooks_sub = 1; hooks_sub_indent = indent; next }
    in_hooks_sub && indent <= hooks_sub_indent { in_hooks_sub = 0 }

    in_rnex_hooks {
      if (trimmed !~ /^-/ && trimmed ~ /^[a-zA-Z0-9_.-]+:[ \t]*/) {
        if (hooks_child_indent < 0) hooks_child_indent = indent
        if (indent == hooks_child_indent) {
          k = trimmed; sub(/:.*/, "", k)
          if (k ~ /[_-]/) printf "LEGACY_RNEX_HOOK_STAGE|%d|%s\n", NR, k
        }
      }
    }

    in_rnex_hooks || in_hooks_sub {
      if (trimmed ~ /^-[^ \t-]/ || trimmed ~ /^[a-zA-Z0-9_.-]+:[ \t]*-[^ \t-]/) {
        printf "MALFORMED_HOOK_ITEM|%d|%s\n", NR, trimmed
        next
      }
    }
  ' "$_yacf_f"
}

# Collect plugin-declared `deprecated_top_level_keys` mappings across available plugins.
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
    _ycpdk_pname="${_ycpdk_dir##*/}"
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
          dep_ind = -1; next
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

# Detect removed top-level workspace keys (`version` and plugin `deprecated_top_level_keys`).
yaml_check_deprecated_manifest_keys() {
  _yaml_resolve_files
  _ycd_err=0
  _ycd_plugin_map="$(_yaml_collect_plugin_deprecated_keys 2>/dev/null || true)"
  for _ycd_file in "${NEXUS_CONFIG:-$_wy}" "${NEXUS_LOCAL_CONFIG:-$_wly}"; do
    [ -f "$_ycd_file" ] || continue
    _ycd_name="${_ycd_file##*/}"
    # shellcheck disable=SC2016
    _ycd_hits="$(LC_ALL=C _YCD_PMAP="$_ycd_plugin_map" awk "${_RNEX_YAML_AWK_LEX}"'
      BEGIN {
        n = split(ENVIRON["_YCD_PMAP"], rows, "\n")
        for (i = 1; i <= n; i++) {
          if (rows[i] == "") continue
          split(rows[i], cols, "|")
          if (cols[1] != "") { dep_owner[cols[1]] = cols[2]; dep_target[cols[1]] = cols[3] }
        }
      }
      {
        cl = strip_comment($0)
        if (cl == "" || substr(cl, 1, 1) ~ /[ \t]/) next
        cp = find_colon(cl)
        if (cp <= 0) next
        k = unquote_val(substr(cl, 1, cp - 1))
        if (k == "version") printf "%d|%s||\n", NR, k
        else if (k in dep_target) printf "%d|%s|%s|%s\n", NR, k, dep_owner[k], dep_target[k]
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

# Validate merged workspace configuration files (rnex.yaml and .local.rnex.yaml).
validate_workspace_config() {
  _yaml_resolve_files
  _vwc_err=0
  for _vwc_file in "${NEXUS_CONFIG:-$_wy}" "${NEXUS_LOCAL_CONFIG:-$_wly}"; do
    [ -f "$_vwc_file" ] || continue
    _vwc_name="${_vwc_file##*/}"
    _vwc_findings="$(_yaml_audit_config_file "$_vwc_file" 2>/dev/null || true)"
    [ -n "$_vwc_findings" ] || continue

    _vwc_rc_tmp=0
    while IFS='|' read -r _f_code _f_line _f_detail; do
      [ -n "$_f_code" ] || continue
      case "$_f_code" in
        LEGACY_REPOS_DIR)       log_err "Deprecated configuration key 'repos_dir:' at $_vwc_name:$_f_line — rename it to 'reposDir:'." ;;
        LEGACY_RNEX_HOOKS)      log_err "Deprecated configuration key 'rnex_hooks:' at $_vwc_name:$_f_line — rename it to 'rnexHooks:'." ;;
        LEGACY_RNEX_HOOKS_KEBAB) log_err "Deprecated configuration key 'rnex-hooks:' at $_vwc_name:$_f_line — rename it to 'rnexHooks:'." ;;
        LEGACY_RNEX_HOOK_STAGE) log_err "Deprecated hook event '$_f_detail:' under 'rnexHooks:' at $_vwc_name:$_f_line — rename it to '$(_yaml_to_camel "$_f_detail"):'." ;;
        LEGACY_PLUGIN_KEY)      log_err "Deprecated plugin configuration setting '$_f_detail:' at $_vwc_name:$_f_line — rename it to '$(_yaml_to_camel "$_f_detail"):'." ;;
        LEGACY_GIT_HOOKS)       log_err "Deprecated configuration key 'git_hooks:' at $_vwc_name:$_f_line — move Git hooks under 'git: hooks:'." ;;
        LEGACY_ROOT_SOURCES)    log_err "Deprecated top-level key 'sources:' at $_vwc_name:$_f_line — move 'sources:' under the owning plugin section (plugins.<name>.sources)." ;;
        MALFORMED_HOOK_ITEM)    log_err "Malformed YAML hook entry at $_vwc_name:$_f_line ('$_f_detail'): add a space after '-' (e.g. '- \"...\"')." ;;
        *) continue ;;
      esac
      _vwc_rc_tmp=1
    done <<EOF_VWC
$_vwc_findings
EOF_VWC
    [ "$_vwc_rc_tmp" -eq 0 ] || _vwc_err=1
  done
  yaml_check_deprecated_manifest_keys || _vwc_err=1
  return "$_vwc_err"
}

# Emit a plugin's config_defaults block from plugin.yaml, shifted +2 spaces with {reposDir} resolved.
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
    in_c { line = $0; gsub(/\{reposDir\}/, rdir, line); print "  " line }
  ' "$_pcd_file"
}
