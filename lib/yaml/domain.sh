#!/bin/sh
# shellcheck shell=sh
# ============================================================================
# lib/yaml/domain.sh — Domain YAML queries for git, rnexHooks, plugins, and repos
# ============================================================================

: "${_wy:=}" "${_wly:=}"

# ---- Git Configuration Operations (git.ignore & git.hooks) -----------------

_yaml_git_ignore_from_file() {
  _yaml_extract_list_at_path "list" "$1" "git" "ignore"
}

yaml_get_git_ignore() {
  _yaml_resolve_files
  {
    _yaml_git_ignore_from_file "$_wy"
    _yaml_git_ignore_from_file "$_wly"
  } | awk '!seen[$0]++'
}

# Parse Git hook declarations under git.hooks from a single YAML file, filtering by state.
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
      match(cl, /^[ \t]*/); indent = RLENGTH; trimmed = substr(cl, indent + 1)
    }
    trimmed == "" { next }
    in_hooks && indent <= hooks_indent { in_hooks=0 }
    !in_hooks {
      if (trimmed ~ /^hooks:[ \t]*/) {
        in_hooks = 1; hooks_indent = indent; hook_item_indent = -1; current_hook = ""
        val = trimmed; sub(/^hooks:[ \t]*/, "", val); val = trim(val)
        if (substr(val, 1, 1) == "[") {
          n = split_inline_array(extract_inline_bracket(val), parts, 0)
          for (i = 1; i <= n; i++) {
            item = parts[i]
            if (item ~ /^[a-z][a-z0-9-]*$/) {
              if (!(item in hook_seen)) { hook_seen[item] = 1; hook_names[++hook_count] = item }
              hook_enabled[item] = 1
            }
          }
          in_hooks = 0
        }
      }
      next
    }
    in_hooks {
      if (hook_item_indent == -1) hook_item_indent = indent
      if (indent == hook_item_indent) {
        if (trimmed ~ /^-([ \t]|$)/) {
          current_hook = ""; item = unquote(substr(trimmed, 2))
          if (item ~ /^[a-z][a-z0-9-]*$/) {
            if (!(item in hook_seen)) { hook_seen[item] = 1; hook_names[++hook_count] = item }
            hook_enabled[item] = 1
          }
          next
        }
        if (trimmed ~ /^[a-z0-9"\047][^:]*:[ \t]*/) {
          k = trimmed; sub(/:.*/, "", k); k = unquote(k)
          if (k ~ /^[a-z][a-z0-9-]*$/) {
            current_hook = k
            if (!(k in hook_seen)) { hook_seen[k] = 1; hook_names[++hook_count] = k }
            val = trimmed; sub(/^[^:]*:[ \t]*/, "", val); val = unquote(val)
            hook_enabled[k] = (val == "false" || val ~ /^\{[ \t]*enabled:[ \t]*false[ \t]*\}/) ? 0 : 1
          } else current_hook = ""
          next
        }
      }
      if (current_hook != "" && indent > hook_item_indent && trimmed ~ /^enabled:[ \t]*false([ \t]|$|#)/) {
        hook_enabled[current_hook] = 0
      }
    }
    END {
      want = (mode == "disabled") ? 0 : 1
      for (i = 1; i <= hook_count; i++) {
        h = hook_names[i]
        if (hook_enabled[h] == want) print h
      }
    }
  ' "$_ypghs_f"
}

_yaml_parse_git_hooks_from_file()          { _yaml_parse_git_hooks_by_state "$1" "enabled"; }
_yaml_parse_disabled_git_hooks_from_file() { _yaml_parse_git_hooks_by_state "$1" "disabled"; }

yaml_get_git_hooks() {
  _yaml_resolve_files
  _local_hooks=""
  _local_disabled=""
  if [ -f "$_wly" ]; then
    _local_hooks="$(_yaml_parse_git_hooks_from_file "$_wly")"
    _local_disabled="$(_yaml_parse_disabled_git_hooks_from_file "$_wly")"
  fi
  _base_hooks=""
  [ -f "$_wy" ] && _base_hooks="$(_yaml_parse_git_hooks_from_file "$_wy")"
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

_yaml_git_hook_commands_from_file() {
  _yaml_extract_list_at_path "cmd" "$1" "git" "hooks" "$2"
}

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

# ---- Lifecycle Hooks Configuration Operations (rnexHooks) ------------------

_yaml_rnex_hooks_list_from_file() {
  [ -f "$1" ] || return 0
  _rnex_yaml_path_query "keys" "$1" "rnexHooks" 2>/dev/null || true
}

_yaml_rnex_hook_commands_from_file() {
  _yaml_extract_list_at_path "cmd" "$1" "rnexHooks" "$2"
}

rnex_yaml_get_rnex_hooks() {
  _rygh_ws="${1:-${NEXUS_DIR:-${RNEX_ROOT:-.}}}"
  _rygh_stage="${2:-}"
  [ -n "$_rygh_stage" ] || return 0

  _rygh_stage_norm="$(_yaml_to_camel "$_rygh_stage")"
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

  for _rygh_f in "$_rygh_wly" "$_rygh_wy"; do
    [ -f "$_rygh_f" ] || continue
    _rygh_stages="$(_yaml_rnex_hooks_list_from_file "$_rygh_f")"
    if printf '%s\n' "$_rygh_stages" | grep -Fxq -- "$_rygh_stage_norm"; then
      _yaml_rnex_hook_commands_from_file "$_rygh_f" "$_rygh_stage_norm"
      return 0
    elif [ -n "$_rygh_alias" ] && printf '%s\n' "$_rygh_stages" | grep -Fxq -- "$_rygh_alias"; then
      _yaml_rnex_hook_commands_from_file "$_rygh_f" "$_rygh_alias"
      return 0
    fi
  done
  return 0
}

yaml_get_rnex_hook_commands() {
  rnex_yaml_get_rnex_hooks "${NEXUS_DIR:-${RNEX_ROOT:-.}}" "$1"
}

# ---- Plugin Configuration Queries ------------------------------------------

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

yaml_get_plugin_config() {
  _ygpc_plugin="$1"
  _ygpc_key="$2"
  _yaml_resolve_files

  _ygpc_local="${NEXUS_LOCAL_CONFIG:-$_wly}"
  _ygpc_main="${NEXUS_CONFIG:-$_wy}"

  if [ -f "$_ygpc_local" ]; then
    _val="$(_yaml_plugin_get_from_file "$_ygpc_local" "$_ygpc_plugin" "$_ygpc_key")"
    if [ -n "$_val" ]; then
      printf '%s' "$_val"
      return 0
    fi
  fi

  if [ -f "$_ygpc_main" ]; then
    _val="$(_yaml_plugin_get_from_file "$_ygpc_main" "$_ygpc_plugin" "$_ygpc_key")"
    if [ -n "$_val" ]; then
      printf '%s' "$_val"
      return 0
    fi
  fi

  if [ "$_ygpc_key" != "path" ]; then
    _ygpc_pdir=""
    if command -v plugin_resolve_dir >/dev/null 2>&1; then
      _ygpc_pdir="$(plugin_resolve_dir "$_ygpc_plugin" 2>/dev/null || true)"
    elif command -v find_plugin_dir >/dev/null 2>&1; then
      _ygpc_pdir="$(find_plugin_dir "$_ygpc_plugin" 2>/dev/null || true)"
    fi
    if [ -n "$_ygpc_pdir" ] && [ -f "$_ygpc_pdir/plugin.yaml" ]; then
      _def_val="$(rnex_yaml_get_path_scalar "$_ygpc_pdir/plugin.yaml" "config_defaults" "$_ygpc_key" 2>/dev/null || true)"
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

_yaml_parse_plugin_list_from_file() {
  _yaml_extract_list_at_path "list" "$1" "plugins" "$2" "$3"
}

_yaml_parse_plugin_default_from_manifest() {
  _yaml_extract_list_at_path "list" "$1" "config_defaults" "$2"
}

yaml_get_plugin_list() {
  _ygpl_plugin="$1"
  _ygpl_key="$2"
  _yaml_resolve_files

  _ygpl_local="${NEXUS_LOCAL_CONFIG:-$_wly}"
  _ygpl_main="${NEXUS_CONFIG:-$_wy}"

  if [ -f "$_ygpl_local" ] && rnex_yaml_has_path "$_ygpl_local" "plugins" "$_ygpl_plugin" "$_ygpl_key" 2>/dev/null; then
    _ygpl_out="$(_yaml_parse_plugin_list_from_file "$_ygpl_local" "$_ygpl_plugin" "$_ygpl_key")"
    [ -z "$_ygpl_out" ] || printf '%s\n' "$_ygpl_out"
    return 0
  fi

  if [ -f "$_ygpl_main" ] && rnex_yaml_has_path "$_ygpl_main" "plugins" "$_ygpl_plugin" "$_ygpl_key" 2>/dev/null; then
    _ygpl_out="$(_yaml_parse_plugin_list_from_file "$_ygpl_main" "$_ygpl_plugin" "$_ygpl_key")"
    [ -z "$_ygpl_out" ] || printf '%s\n' "$_ygpl_out"
    return 0
  fi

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

get_plugin_config_list() {
  yaml_get_plugin_list "$1" "$2" 2>/dev/null || true
}

_yaml_plugin_hooks_defined_in_file() {
  [ -f "$1" ] && rnex_yaml_has_path "$1" "plugins" "$2" "hooks" 2>/dev/null
}

_yaml_plugin_hooks_list_from_file() {
  [ -f "$1" ] || return 0
  _rnex_yaml_path_query "keys" "$1" "plugins" "$2" "hooks" 2>/dev/null || true
}

_yaml_plugin_hook_commands_from_file() {
  _yphc_f="$1"; _yphc_plugin="$2"; _yphc_event="$3"
  [ -f "$_yphc_f" ] || return 0
  if rnex_yaml_has_path "$_yphc_f" "plugins" "$_yphc_plugin" "hooks" "$_yphc_event" 2>/dev/null; then
    _yaml_extract_list_at_path "cmd" "$_yphc_f" "plugins" "$_yphc_plugin" "hooks" "$_yphc_event"
    return 0
  fi
  # Case-insensitive event fallback
  _yphc_lc="$(printf '%s' "$_yphc_event" | tr '[:upper:]' '[:lower:]')"
  _yphc_match=""
  while IFS= read -r _yphc_k || [ -n "$_yphc_k" ]; do
    [ -n "$_yphc_k" ] || continue
    _yphc_klc="$(printf '%s' "$_yphc_k" | tr '[:upper:]' '[:lower:]')"
    if [ "$_yphc_klc" = "$_yphc_lc" ]; then
      _yphc_match="$_yphc_k"
      break
    fi
  done <<EOF_YPHC
$(_yaml_plugin_hooks_list_from_file "$_yphc_f" "$_yphc_plugin")
EOF_YPHC
  [ -n "$_yphc_match" ] && _yaml_extract_list_at_path "cmd" "$_yphc_f" "plugins" "$_yphc_plugin" "hooks" "$_yphc_match"
  return 0
}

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

rnex_yaml_get_plugin_hook_events() {
  _rygpe_plugin="${2:-}"
  [ -n "$_rygpe_plugin" ] || return 0
  _rygpe_file="$(_yaml_resolve_active_plugin_hooks_file "${1:-}" "$_rygpe_plugin")" || return 0
  _yaml_plugin_hooks_list_from_file "$_rygpe_file" "$_rygpe_plugin"
}

yaml_list_plugin_hooks() {
  rnex_yaml_get_plugin_hook_events "${NEXUS_DIR:-${RNEX_ROOT:-.}}" "$1"
}

rnex_yaml_get_plugin_hook_commands() {
  _rygpc_plugin="${2:-}"
  _rygpc_event="${3:-}"
  [ -n "$_rygpc_plugin" ] && [ -n "$_rygpc_event" ] || return 0
  _rygpc_file="$(_yaml_resolve_active_plugin_hooks_file "${1:-}" "$_rygpc_plugin")" || return 0
  _yaml_plugin_hook_commands_from_file "$_rygpc_file" "$_rygpc_plugin" "$_rygpc_event"
}

yaml_get_plugin_hook_commands() {
  rnex_yaml_get_plugin_hook_commands "${NEXUS_DIR:-${RNEX_ROOT:-.}}" "$1" "$2"
}

yaml_has_plugin() {
  yaml_list_plugins | grep -Fxq -- "$1" 2>/dev/null
}

yaml_plugin_enabled() {
  yaml_has_plugin "$1" || return 1
  is_enabled_val "$(yaml_plugin_get "$1" "enabled")"
}

provider_plugin_enabled() {
  yaml_plugin_enabled "$1"
}

provider_option_enabled() {
  provider_plugin_enabled "$1" || return 1
  is_enabled_val "$(yaml_plugin_get "$1" "$2")"
}

# ---- Repository Configuration Queries --------------------------------------

_yaml_list_repos_from_file() {
  _yaml_section_keys "$1" "repos"
}

yaml_list_repos() {
  _yaml_resolve_files
  {
    _yaml_list_repos_from_file "$_wy"
    _yaml_list_repos_from_file "$_wly"
  } | awk '!seen[$0]++'
}

_yaml_get_from_file() {
  _yaml_section_get "$1" "repos" "$2" "$3"
}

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

yaml_repo_enabled() {
  is_enabled_val "$(yaml_get "$1" "enabled")"
}

# Check if a repo is readonly (supports readonly: true, mode: readonly/reference, access: readonly).
yaml_repo_readonly() {
  _yrr_name="${1:-}"
  [ -n "$_yrr_name" ] || return 1
  _yrr_ro="$(yaml_get "$_yrr_name" "readonly" 2>/dev/null || true)"
  if [ -n "$_yrr_ro" ]; then
    is_truthy "$_yrr_ro"
    return $?
  fi
  for _yrr_fld in mode access; do
    _yrr_val="$(yaml_get "$_yrr_name" "$_yrr_fld" 2>/dev/null || true)"
    if [ -n "$_yrr_val" ]; then
      case "$_yrr_val" in
        [Rr][Ee][Aa][Dd][Oo][Nn][Ll][Yy]|[Rr][Ee][Aa][Dd]-[Oo][Nn][Ll][Yy]|[Rr][Oo]|[Rr][Ee][Ff][Ee][Rr][Ee][Nn][Cc][Ee]) return 0 ;;
        [Rr][Ee][Aa][Dd][Ww][Rr][Ii][Tt][Ee]|[Rr][Ee][Aa][Dd]-[Ww][Rr][Ii][Tt][Ee]|[Rr][Ww]|[Dd][Ee][Ff][Aa][Uu][Ll][Tt]|[Ww][Rr][Ii][Tt][Aa][Bb][Ll][Ee]) return 1 ;;
      esac
    fi
  done
  return 1
}

yaml_get_repo_branch() {
  yaml_get "$1" "branch"
}

yaml_list_all_repos_sorted() {
  yaml_list_repos | LC_ALL=C sort -u
}

yaml_get_merged_repo_field() {
  _ygmr_val="$(yaml_get "$1" "$2")"
  [ -n "$_ygmr_val" ] || _ygmr_val="${3:-}"
  printf '%s' "$_ygmr_val"
}
