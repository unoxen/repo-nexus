#!/bin/sh
# shellcheck shell=sh
# ============================================================================
# lib/commands/plugin.sh — Plugin management commands
# ============================================================================

_plugin_join_comma() {
  awk '{ out = (NR == 1) ? $0 : out ", " $0 } END { if (NR) print out }'
}

_plugin_parse_scope_and_name() {
  _ppsn_usage="$1"; shift
  _pp_is_local=0
  _pp_pname=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --local) _pp_is_local=1 ;;
      *) _pp_pname="$1" ;;
    esac
    shift
  done
  [ -n "$_pp_pname" ] || die "$_ppsn_usage"
  rnex_validate_safe_identifier "$_pp_pname" || die "Invalid plugin name: $_pp_pname"
  _pp_pdir="$(plugin_resolve_dir "$_pp_pname" 2>/dev/null || true)"
  _pp_name="$_pp_pname"
  if ! yaml_has_plugin "$_pp_pname" 2>/dev/null && [ -n "$_pp_pdir" ]; then
    _ppsn_mname="$(plugin_get_field "$_pp_pdir" "name" 2>/dev/null || true)"
    if [ -n "$_ppsn_mname" ] && rnex_validate_safe_identifier "$_ppsn_mname"; then
      _pp_name="$_ppsn_mname"
    fi
  fi
}

_plugin_dispatch_lifecycle() {
  _pdl_base="$1"; _pdl_fn="$2"; shift 2
  _h_pname=""
  for _arg in "$@"; do
    case "$_arg" in -*) ;; *) _h_pname="$_arg" ;; esac
  done
  RNEX_PLUGIN_NAME="$_h_pname"
  export RNEX_PLUGIN_NAME
  rnex_hooks_run_stage "$NEXUS_DIR" "before_plugin_${_pdl_base}" "$@" || return $?
  "$_pdl_fn" "$@"
  _pdl_rc=$?
  [ "$_pdl_rc" -eq 0 ] && rnex_hooks_run_stage "$NEXUS_DIR" "after_plugin_${_pdl_base}" "$@"
  return "$_pdl_rc"
}

cmd_plugin_list() {
  require_workspace
  printf '\n%b%s%b\n' "$_B" "Repo Nexus Plugins" "$_NC"
  printf '=%.0s' 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18
  printf '\n\n'

  list_all_available_plugin_dirs | while read -r _pdir; do
    [ -n "$_pdir" ] || continue
    _name="$(plugin_get_field "$_pdir" "name")"
    [ -n "$_name" ] || _name="${_pdir##*/}"
    _version="$(plugin_get_version "$_name" "$_pdir")"
    _desc="$(plugin_get_field "$_pdir" "description")"

    if yaml_plugin_enabled "$_name"; then
      printf '  %b[enabled]%b   %b%-15s%b %b(v%s)%b - %s\n' \
        "$_G" "$_NC" "$_BOLD" "$_name" "$_NC" "$_DIM" "${_version:-0.1.0}" "$_NC" "$_desc"
    elif yaml_has_plugin "$_name"; then
      printf '  %b[disabled]%b  %b%-15s%b %b(v%s)%b - %s\n' \
        "$_Y" "$_NC" "$_BOLD" "$_name" "$_NC" "$_DIM" "${_version:-0.1.0}" "$_NC" "$_desc"
    else
      printf '  %b[available]%b %b%-15s%b %b(v%s)%b - %s\n' \
        "$_DIM" "$_NC" "$_BOLD" "$_name" "$_NC" "$_DIM" "${_version:-0.1.0}" "$_NC" "$_desc"
    fi

    _pcmds="$(plugin_list_commands "$_name" 2>/dev/null || true)"
    if [ -n "$_pcmds" ]; then
      printf '%s\n' "$_pcmds" | while read -r _c; do
        [ -n "$_c" ] || continue
        _cdesc="$(plugin_get_command_desc "$_name" "$_c" 2>/dev/null || true)"
        if [ -n "$_cdesc" ]; then
          printf '                 %b↳ rnex plugin %s %-10s%b %s\n' "$_DIM" "$_name" "$_c" "$_NC" "$_cdesc"
        else
          printf '                 %b↳ rnex plugin %s %s%b\n' "$_DIM" "$_name" "$_c" "$_NC"
        fi
      done
    fi
  done
  printf '\n'
  log_dim "To enable a plugin:  rnex plugin enable <name>"
  log_dim "To view details:    rnex plugin info <name>"
  log_dim "To disable:         rnex plugin disable <name>"
  log_dim "To run commands:    rnex plugin <name> <command> [options...]"
  printf '\n'
}

cmd_plugin_info() {
  require_workspace
  _pname="$1"
  [ -n "$_pname" ] || die "Usage: rnex plugin info <name>"

  _pdir="$(plugin_resolve_dir "$_pname" 2>/dev/null || true)"
  [ -n "$_pdir" ] || die "Plugin '$_pname' not found."

  _name="$_pname"
  if ! yaml_has_plugin "$_pname" 2>/dev/null; then
    _mname="$(plugin_get_field "$_pdir" "name")"
    [ -n "$_mname" ] && _name="$_mname"
  fi
  _ver="$(plugin_get_version "$_name" "$_pdir")"
  _desc="$(plugin_get_field "$_pdir" "description")"
  _author="$(plugin_get_field "$_pdir" "author")"
  _home="$(plugin_get_field "$_pdir" "homepage")"

  if yaml_plugin_enabled "$_name"; then
    _status="${_G}enabled${_NC}"
  elif yaml_has_plugin "$_name"; then
    _status="${_DIM}disabled in configuration${_NC}"
  else
    _status="${_DIM}available (not enabled)${_NC}"
  fi

  printf '\n'
  printf '%bPlugin:%b       %b%s%b %b(v%s)%b\n' "$_BOLD" "$_NC" "$_BOLD" "$_name" "$_NC" "$_DIM" "${_ver:-0.1.0}" "$_NC"
  printf '%bStatus:%b       %b\n' "$_BOLD" "$_NC" "$_status"
  [ -n "$_desc" ] && printf '%bDescription:%b  %s\n' "$_BOLD" "$_NC" "$_desc"
  [ -n "$_author" ] && printf '%bAuthor:%b       %s\n' "$_BOLD" "$_NC" "$_author"
  [ -n "$_home" ] && printf '%bHomepage:%b     %s\n' "$_BOLD" "$_NC" "$_home"
  printf '%bLocation:%b     %s\n' "$_BOLD" "$_NC" "$_pdir"

  _skill_target="$(plugin_get_skill_dir "$_name" "$_pdir")"
  case "$_skill_target" in */|"") ;; *) _skill_target="${_skill_target}/" ;; esac

  if [ -f "$_pdir/plugin.yaml" ]; then
    _cfg_lines="$(awk '
      /^config_descriptions:[ ]*(#.*)?$/ { in_d=1; next }
      in_d && /^[^ #]/ { exit }
      in_d && /^[ ]*[a-zA-Z0-9_.-]+:[ ]*/ { print $0 }
    ' "$_pdir/plugin.yaml")"

    if [ -n "$_cfg_lines" ]; then
      printf '\n%bConfigurable Options (in rnex.yaml or .local.rnex.yaml):%b\n' "$_BOLD" "$_NC"
      printf '%s\n' "$_cfg_lines" | while read -r _cline; do
        [ -n "$_cline" ] || continue
        _opt="${_cline%%:*}"
        _opt="$(normalize_rel_path "$_opt")"
        _desc="$(printf '%s' "${_cline#*:}" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' -e 's/^"//' -e 's/"$//')"
        if [ -n "$_skill_target" ]; then
          _desc="$(_DESC_IN="$_desc" _SKILL_TGT="$_skill_target" awk '
            BEGIN {
              s = ENVIRON["_DESC_IN"]; rep = ENVIRON["_SKILL_TGT"]; out = ""
              while ((i = index(s, "{skill_dir}")) > 0) { out = out substr(s, 1, i - 1) rep; s = substr(s, i + 11) }
              printf "%s%s", out, s
            }
          ')"
        fi

        if [ "$_opt" = "hooks" ]; then
          _cur="$(yaml_list_plugin_hooks "$_name" 2>/dev/null | _plugin_join_comma)"
          [ -n "$_cur" ] || _cur="none"
        else
          _cur="$(yaml_plugin_get "$_name" "$_opt" 2>/dev/null || true)"
          [ -n "$_cur" ] || _cur="$(get_plugin_config_list "$_name" "$_opt" 2>/dev/null | _plugin_join_comma)"
        fi
        case "$_opt" in
          *Dir|*_dir|dir) _cur="$(normalize_rel_path "$_cur")" ;;
        esac
        printf '  - %s: %s  (current: %s)\n' "$_opt" "$_desc" "${_cur:-default}"
      done
    fi
  fi

  printf '\n%bScoped Directory:%b .rnex/plugins/%s\n' "$_BOLD" "$_NC" "$_name"

  _cmds="$(plugin_list_commands "$_name" 2>/dev/null || true)"
  if [ -n "$_cmds" ]; then
    printf '\n%bCommands:%b\n' "$_BOLD" "$_NC"
    printf '%s\n' "$_cmds" | while read -r _c; do
      [ -n "$_c" ] || continue
      _cdesc="$(plugin_get_command_desc "$_name" "$_c")"
      if [ -n "$_cdesc" ]; then
        printf '  - rnex plugin %s %-12s - %s\n' "$_name" "$_c" "$_cdesc"
      else
        printf '  - rnex plugin %s %s\n' "$_name" "$_c"
      fi
    done
  fi

  _tmpl="$(plugin_list_templates "$_pdir")"
  if [ -n "$_tmpl" ]; then
    printf '\n%bExternal Directories & Templates:%b\n' "$_BOLD" "$_NC"
    printf '%s\n' "$_tmpl" | while read -r _item; do
      [ -n "$_item" ] || continue
      _s="$(normalize_rel_path "${_item%%:*}")"
      _d="$(plugin_resolve_placeholders "$_name" "$_pdir" "${_item#*:}")"
      printf '  - %s → %s\n' "$_s" "$_d"
    done
  fi
  printf '\n'
}

cmd_plugin_enable() {
  require_workspace
  _plugin_parse_scope_and_name "Usage: rnex plugin enable [--local] <name>" "$@"
  [ -n "$_pp_pdir" ] || die "Plugin '$_pp_pname' not found."

  if [ "$_pp_is_local" -eq 1 ]; then
    yaml_enable_plugin "$_pp_name" "$WORKSPACE_LOCAL_YAML"
    yaml_plugin_set_local "$_pp_name" "enabled" "true"
    log_ok "Plugin '$_pp_name' enabled locally in ${WORKSPACE_LOCAL_YAML##*/}"
  else
    yaml_enable_plugin "$_pp_name" "$WORKSPACE_YAML"
    log_ok "Plugin '$_pp_name' enabled in ${WORKSPACE_YAML##*/}"
  fi

  cmd_sync
  run_plugin_hook "$_pp_name" "after_sync"
  log_ok "Plugin '$_pp_name' active in workspace (.rnex/plugins/$_pp_name)"
}

cmd_plugin_disable() {
  require_workspace
  _plugin_parse_scope_and_name "Usage: rnex plugin disable [--local] <name>" "$@"

  _RNEX_DISABLE_HOOK_RAN=""
  if [ -n "$_pp_pdir" ] || [ -d "$NEXUS_DIR/.rnex/plugins/$_pp_name" ] || yaml_has_plugin "$_pp_name" 2>/dev/null; then
    RNEX_PLUGIN_NAME="$_pp_name"
    export RNEX_PLUGIN_NAME
    run_plugin_hook "$_pp_name" "before_plugin_disable"
    _RNEX_DISABLE_HOOK_RAN="$_pp_name"
  fi

  if [ "$_pp_is_local" -eq 1 ]; then
    if _yaml_list_plugins_from_file "$WORKSPACE_YAML" | grep -Fxq -- "$_pp_name" 2>/dev/null; then
      yaml_plugin_set_local "$_pp_name" "enabled" "false"
      log_ok "Plugin '$_pp_name' disabled locally in ${WORKSPACE_LOCAL_YAML##*/}"
    else
      _yaml_disable_plugin_in_file "$WORKSPACE_LOCAL_YAML" "$_pp_name"
      log_ok "Plugin '$_pp_name' removed from ${WORKSPACE_LOCAL_YAML##*/}"
    fi
  else
    yaml_disable_plugin "$_pp_name"
    log_ok "Plugin '$_pp_name' disabled from workspace"
  fi

  _RNEX_DISABLE_HOOK_RAN="$_RNEX_DISABLE_HOOK_RAN" cmd_sync -q
}

cmd_plugin_update() {
  require_workspace
  _update_pname="${1:-}"
  if [ -n "$_update_pname" ]; then
    rnex_validate_safe_identifier "$_update_pname" || die "Invalid plugin name: $_update_pname"
    yaml_plugin_enabled "$_update_pname" || die "Plugin '$_update_pname' is not enabled in workspace"
    _pdir="$(plugin_resolve_dir "$_update_pname" 2>/dev/null || true)"
    [ -n "$_pdir" ] || die "Plugin '$_update_pname' not found."
    log_info "Updating plugin '$_update_pname'..."
    cmd_sync
    run_plugin_hook "$_update_pname" "after_sync"
    log_ok "Plugin '$_update_pname' updated"
  else
    log_info "Updating all enabled plugins..."
    cmd_sync
    run_hook "after_sync"
    log_ok "All plugins updated"
  fi
}

cmd_plugin_help() {
  printf '\n%bUsage:%b rnex plugin <action|plugin> [command] [options...]\n\n' "$_BOLD" "$_NC"
  printf '%bPlugin Lifecycle Actions:%b\n' "$_BOLD" "$_NC"
  printf '  rnex plugin list                         List available, enabled, and disabled plugins\n'
  printf '  rnex plugin info <name>                  Display metadata, commands, and options for a plugin\n'
  printf '  rnex plugin enable [--local] <name>      Enable a plugin in workspace\n'
  printf '  rnex plugin disable [--local] <name>     Disable a plugin\n'
  printf '  rnex plugin update [<name>]              Update enabled plugin(s)\n\n'
  printf '%bPlugin Commands:%b\n' "$_BOLD" "$_NC"
  printf '  rnex plugin <name> <command> [opts...]   Execute a command provided by a plugin\n'
  printf '  rnex plugin <command> [opts...]          Execute command (shorthand across enabled plugins)\n\n'
}

cmd_plugin() {
  require_workspace
  _action="${1:-list}"

  case "$_action" in
    list) shift; cmd_plugin_list "$@"; return $? ;;
    info) shift; cmd_plugin_info "$@"; return $? ;;
    enable|install)
      shift; _plugin_dispatch_lifecycle "enable" cmd_plugin_enable "$@"; return $? ;;
    disable|uninstall|remove)
      shift; _plugin_dispatch_lifecycle "disable" cmd_plugin_disable "$@"; return $? ;;
    update|upgrade) shift; cmd_plugin_update "$@"; return $? ;;
    help|-h|--help) shift; cmd_plugin_help "$@"; return $? ;;
  esac

  if plugin_exists "$_action"; then
    _target_plugin="$1"; shift
    if [ $# -eq 0 ]; then
      cmd_plugin_info "$_target_plugin"
      return $?
    fi
    _target_cmd="$1"; shift
    yaml_plugin_enabled "$_target_plugin" || die "Plugin '$_target_plugin' is not enabled in workspace (run 'rnex plugin enable $_target_plugin')"
    plugin_has_command "$_target_plugin" "$_target_cmd" || die "Unknown command '$_target_cmd' for plugin '$_target_plugin' (run 'rnex plugin info $_target_plugin' to see available commands)"
    run_plugin_command "$_target_plugin" "$_target_cmd" "$@"
    return $?
  fi

  _found_plugin=""
  _cp_y_list="$(yaml_list_plugins 2>/dev/null || true)"
  if [ -n "$_cp_y_list" ]; then
    while IFS= read -r _p || [ -n "$_p" ]; do
      [ -n "$_p" ] || continue
      if yaml_plugin_enabled "$_p" 2>/dev/null && plugin_has_command "$_p" "$_action"; then
        _found_plugin="$_p"
        break
      fi
    done <<EOF_CP_Y
$_cp_y_list
EOF_CP_Y
  fi
  if [ -n "$_found_plugin" ]; then
    _shorthand_cmd="$1"; shift
    run_plugin_command "$_found_plugin" "$_shorthand_cmd" "$@"
    return $?
  fi

  _disabled_owner=""
  _cp_d_list="$(list_all_available_plugin_dirs 2>/dev/null || true)"
  if [ -n "$_cp_d_list" ]; then
    while IFS= read -r _pdir || [ -n "$_pdir" ]; do
      [ -n "$_pdir" ] && [ -d "$_pdir" ] || continue
      _p="$(plugin_get_field "$_pdir" "name" 2>/dev/null || printf '%s' "${_pdir##*/}")"
      [ -n "$_p" ] || continue
      if plugin_has_command "$_p" "$_action"; then
        _disabled_owner="$_p"
        break
      fi
    done <<EOF_CP_D
$_cp_d_list
EOF_CP_D
  fi
  [ -z "$_disabled_owner" ] || die "Command '$_action' belongs to plugin '$_disabled_owner', which is currently disabled. Run: rnex plugin enable $_disabled_owner"

  die "Unknown plugin subcommand or plugin: $_action (try 'rnex plugin list')"
}
