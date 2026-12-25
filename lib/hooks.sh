#!/bin/sh
# shellcheck shell=sh
# ============================================================================
# lib/hooks.sh — Automated Git hooks management and event dispatch
# ============================================================================

# Validate that a hook name adheres strictly to POSIX Git hook naming conventions.
# Pattern: ^[a-z][a-z0-9-]*$ (prevents path traversal and shell injection attacks).
#
# @param $1 Hook name to validate.
# @returns 0 if valid, 1 otherwise.
# @pure
hooks_validate_name() {
  _hvn_name="${1:-}"
  case "$_hvn_name" in
    "") return 1 ;;
    [!a-z]*) return 1 ;;
    *[!a-z0-9-]*) return 1 ;;
    *) return 0 ;;
  esac
}

# ---- Shared Hook Resolution & Environment Helpers --------------------------

# Resolve active workspace root for hook execution without mutating global state
_resolve_hook_workspace() {
  _hook_root="$(try_find_workspace 2>/dev/null || true)"
  [ -n "$_hook_root" ] || return 1
  if [ -n "$CUSTOM_CONFIG" ]; then
    _hook_config_merged="$(resolve_path "$CUSTOM_CONFIG" 2>/dev/null || true)"
  elif [ -f "$_hook_root/$RNEX_CONFIG_FILE" ]; then
    _hook_config_merged="$_hook_root/$RNEX_CONFIG_FILE"
  else
    _hook_config_merged="$_hook_root/.rnex.yaml"
  fi
  [ -f "$_hook_config_merged" ] || return 1
  return 0
}

# Locate a hook script for a plugin (checks scoped .rnex/plugins/<name>/hooks first,
# then built-in plugin source directory). Accepts multiple candidate filenames in priority order.
_resolve_plugin_hook_script() {
  _rphs_root="$1"; _rphs_plugin="$2"
  shift 2
  if command -v rnex_validate_safe_identifier >/dev/null 2>&1; then
    rnex_validate_safe_identifier "$_rphs_plugin" || return 1
  fi
  _rphs_scoped="$_rphs_root/.rnex/plugins/$_rphs_plugin/hooks"
  _rphs_src=""

  _rphs_src="$(plugin_resolve_dir "$_rphs_plugin" 2>/dev/null || true)"
  [ -n "$_rphs_src" ] || _rphs_src="$(find_plugin_dir "$_rphs_plugin" 2>/dev/null || true)"
  if [ -n "$_rphs_src" ]; then
    for _cand_name in "$@"; do
      if [ -f "$_rphs_src/hooks/$_cand_name" ]; then
        printf '%s' "$_rphs_src/hooks/$_cand_name"
        return 0
      fi
    done
  fi

  # B1 security gate: under --ignore-hooks, never fall back to workspace-committed .rnex/plugins/ scripts
  if [ "${RNEX_IGNORE_HOOKS:-0}" = "1" ]; then
    return 1
  fi

  for _cand_name in "$@"; do
    if [ -f "$_rphs_scoped/$_cand_name" ]; then
      printf '%s' "$_rphs_scoped/$_cand_name"
      return 0
    fi
  done
  return 1
}

# ---- Action Command Hook Dispatcher -----------------------------------------

# Inject --ignore-hooks into rnex invocations in a hook command string so
# triggered commands and consequential rnex invocations receive --ignore-hooks.
_inject_ignore_hooks_flag() {
  printf '%s\n' "$1" | sed -e 's|^\([[:blank:]]*\)\./rnex\([[:blank:]]\)|\1./rnex --ignore-hooks\2|g' \
                           -e 's|^\([[:blank:]]*\)rnex\([[:blank:]]\)|\1rnex --ignore-hooks\2|g' \
                           -e 's|\([;&|][[:blank:]]*\)\./rnex\([[:blank:]]\)|\1./rnex --ignore-hooks\2|g' \
                           -e 's|\([;&|][[:blank:]]*\)rnex\([[:blank:]]\)|\1rnex --ignore-hooks\2|g'
}

# Execute a hook command in a workspace subshell with PATH resolution,
# RNEX_IGNORE_HOOKS=1 exported, and --ignore-hooks injected into rnex calls.
_exec_hook_cmd() {
  _ehc_root="$1"
  _ehc_cmd="$(_inject_ignore_hooks_flag "$2")"
  # shellcheck disable=SC2030
  (
    RNEX_IGNORE_HOOKS=1
    export RNEX_IGNORE_HOOKS
    if [ -n "${SCRIPT_LOCATION:-}" ] && [ -d "$SCRIPT_LOCATION" ]; then
      PATH="$SCRIPT_LOCATION:$PATH"
      export PATH
      rnex() {
        "$SCRIPT_LOCATION/rnex" --ignore-hooks "$@"
      }
    fi
    cd "$_ehc_root" && eval "$_ehc_cmd"
  )
}

# Check if a plugin declares any manifest-driven AI provider contract fields.
_hook_plugin_is_manifest_provider() {
  _hpimp_dir="$1"
  [ -f "$_hpimp_dir/plugin.yaml" ] || return 1
  for _hpimp_k in instruction_file skill_dir hooks_file ignore_file; do
    if [ -n "$(plugin_get_field "$_hpimp_dir" "$_hpimp_k" 2>/dev/null || true)" ]; then
      return 0
    fi
  done
  return 1
}

_run_hook_internal() {
  _hook_target_plugin="$1"
  _hook_phase_cmd="$2"
  shift 2 2>/dev/null || true

  _resolve_hook_workspace || return 0

  _hook_cmd="${_hook_phase_cmd#*_}"
  _hook_file="${_hook_phase_cmd}.sh"
  _hook_args="$*"
  _hook_quiet="${_sync_quiet:-0}"
  [ "${RNEX_QUIET:-0}" -eq 1 ] && _hook_quiet=1
  # shellcheck disable=SC2031
  _ignore_hooks="${RNEX_IGNORE_HOOKS:-0}"

  _old_nexus="$NEXUS_DIR"
  _old_yaml="$WORKSPACE_YAML"
  _old_local_yaml="$WORKSPACE_LOCAL_YAML"
  NEXUS_DIR="$_hook_root"
  WORKSPACE_YAML="$_hook_config_merged"
  WORKSPACE_LOCAL_YAML="$_hook_root/$RNEX_LOCAL_CONFIG_FILE"
  _skill_dirs="$(get_active_provider_skill_dirs 2>/dev/null || true)"

  # 1. Execute internal plugin hook scripts (or plugin.sh / manifest provider fallback)
  _run_plugin_scripts=1
  if [ "$_ignore_hooks" = "1" ]; then
    case "$_hook_phase_cmd" in
      after_sync|after_init|before_plugin_disable|after_plugin_enable) _run_plugin_scripts=1 ;;
      *) _run_plugin_scripts=0 ;;
    esac
  fi

  _plugin_hook_rc=0
  if [ "$_run_plugin_scripts" -eq 1 ]; then
    if [ -n "$_hook_target_plugin" ]; then
      _plugins="$_hook_target_plugin"
    else
      _plugins="$(yaml_list_plugins 2>/dev/null || true)"
    fi

    if [ -n "$_plugins" ]; then
      while IFS= read -r _pname || [ -n "$_pname" ]; do
        [ -n "$_pname" ] || continue
        if [ -z "$_hook_target_plugin" ]; then
          yaml_plugin_enabled "$_pname" 2>/dev/null || continue
        fi

        RNEX_PLUGIN_DIR="$_hook_root/.rnex/plugins/$_pname"
        if [ "$_hook_phase_cmd" = "after_init" ]; then
          _hook_script="$(_resolve_plugin_hook_script "$_hook_root" "$_pname" "after_init.sh" "after_sync.sh" || true)"
        else
          _hook_script="$(_resolve_plugin_hook_script "$_hook_root" "$_pname" "$_hook_file" || true)"
        fi

        _hook_facade=""
        _hook_src_dir=""
        if [ -z "$_hook_script" ]; then
          _hook_src_dir="$(plugin_resolve_dir "$_pname" 2>/dev/null || true)"
          [ -n "$_hook_src_dir" ] || _hook_src_dir="$(find_plugin_dir "$_pname" 2>/dev/null || true)"
          if [ -n "$_hook_src_dir" ] && [ -f "$_hook_src_dir/plugin.sh" ]; then
            _hook_facade="$_hook_src_dir/plugin.sh"
          elif [ "$_ignore_hooks" != "1" ] && [ -f "$RNEX_PLUGIN_DIR/plugin.sh" ]; then
            _hook_facade="$RNEX_PLUGIN_DIR/plugin.sh"
          fi
        fi

        _hook_manifest_action=""
        if [ -z "$_hook_script" ] && [ -z "$_hook_facade" ] && [ -n "$_hook_src_dir" ]; then
          if _hook_plugin_is_manifest_provider "$_hook_src_dir"; then
            case "$_hook_phase_cmd" in
              after_sync|after_init) _hook_manifest_action="sync" ;;
              before_plugin_disable) _hook_manifest_action="disable" ;;
            esac
          fi
        fi

        if [ -n "$_hook_script" ] || [ -n "$_hook_facade" ]; then
          _hook_target_path="${_hook_script:-$_hook_facade}"
          _hook_pdir="${_hook_src_dir:-${_hook_target_path%/*}}"
          [ -n "$_hook_script" ] && _hook_pdir="${_hook_script%/*/*}"
          if [ "$_ignore_hooks" = "1" ] && command -v _plugin_is_builtin >/dev/null 2>&1; then
            if ! _plugin_is_builtin "$_pname" "$_hook_pdir"; then
              continue
            fi
          fi
          chmod +x "$_hook_target_path" 2>/dev/null || true
          _ph_rc=0
          case "$-" in
            *e*) _ph_had_e=1 ;;
            *)   _ph_had_e=0 ;;
          esac
          set +e
          # shellcheck disable=SC2030
          (
            set -e
            RNEX_ROOT="$_hook_root"
            RNEX_CONFIG_MERGED="$_hook_config_merged"
            RNEX_CMD="$_hook_cmd"
            RNEX_ARGS="$_hook_args"
            RNEX_QUIET="$_hook_quiet"
            RNEX_PROVIDER_SKILL_DIRS="$_skill_dirs"
            RNEX_IGNORE_HOOKS=1
            export RNEX_ROOT RNEX_CONFIG_MERGED RNEX_PLUGIN_DIR RNEX_PLUGINS_DIR RNEX_CMD RNEX_ARGS RNEX_QUIET RNEX_PROVIDER_SKILL_DIRS RNEX_LIB_DIR RNEX_IGNORE_HOOKS
            set -- "$@"
            if [ -n "$_hook_script" ]; then
              # shellcheck source=/dev/null
              . "$_hook_script"
            else
              # shellcheck source=/dev/null
              . "$_hook_facade"
              _hf_fn=""
              case "$_hook_phase_cmd" in
                after_init)
                  if command -v on_init >/dev/null 2>&1; then _hf_fn="on_init"
                  elif command -v on_sync >/dev/null 2>&1; then _hf_fn="on_sync"; fi
                  ;;
                before_plugin_disable)
                  command -v on_plugin_disable >/dev/null 2>&1 && _hf_fn="on_plugin_disable"
                  ;;
                after_*)
                  _hf_short="on_${_hook_phase_cmd#after_}"
                  command -v "$_hf_short" >/dev/null 2>&1 && _hf_fn="$_hf_short"
                  ;;
              esac
              if [ -z "$_hf_fn" ] && command -v "on_${_hook_phase_cmd}" >/dev/null 2>&1; then
                _hf_fn="on_${_hook_phase_cmd}"
              fi
              [ -z "$_hf_fn" ] || "$_hf_fn" "$_hook_root"
            fi
          )
          _ph_rc=$?
          [ "$_ph_had_e" -eq 1 ] && set -e
          [ "$_ph_rc" -eq 0 ] || _plugin_hook_rc="$_ph_rc"
        elif [ -n "$_hook_manifest_action" ]; then
          _ph_rc=0
          case "$-" in
            *e*) _ph_had_e=1 ;;
            *)   _ph_had_e=0 ;;
          esac
          set +e
          # shellcheck disable=SC2030
          (
            set -e
            RNEX_ROOT="$_hook_root"
            RNEX_CONFIG_MERGED="$_hook_config_merged"
            RNEX_QUIET="$_hook_quiet"
            RNEX_PROVIDER_SKILL_DIRS="$_skill_dirs"
            export RNEX_ROOT RNEX_CONFIG_MERGED RNEX_PLUGIN_DIR RNEX_PLUGINS_DIR RNEX_QUIET RNEX_PROVIDER_SKILL_DIRS RNEX_LIB_DIR
            if [ "$_hook_manifest_action" = "sync" ]; then
              rnex_sdk_sync_provider "$_hook_root" "$_pname"
            else
              RNEX_PLUGIN_NAME="$_pname"
              export RNEX_PLUGIN_NAME
              rnex_sdk_disable_provider "$_hook_root" "$_pname"
            fi
          )
          _ph_rc=$?
          [ "$_ph_had_e" -eq 1 ] && set -e
          [ "$_ph_rc" -eq 0 ] || _plugin_hook_rc="$_ph_rc"
        fi
      done <<EOF_RHI_PLUGINS
$_plugins
EOF_RHI_PLUGINS
    fi
  fi

  # 2. Execute configured commands from rnexHooks.<hookName>
  _stage_rc=0
  if [ -z "$_hook_target_plugin" ] && [ "${_RNEX_INTERNAL_PLUGIN_ONLY:-0}" != "1" ] && [ "$_ignore_hooks" != "1" ]; then
    rnex_hooks_run_stage "$_hook_root" "$_hook_phase_cmd" "$@" || _stage_rc=$?
  fi
  WORKSPACE_LOCAL_YAML="$_old_local_yaml"
  WORKSPACE_YAML="$_old_yaml"
  NEXUS_DIR="$_old_nexus"
  if [ "$_stage_rc" -ne 0 ]; then
    return "$_stage_rc"
  fi
  return "$_plugin_hook_rc"
}

# ==============================================================================
# rnex_hooks_run_stage
#
# Summary:
#   Executes configured workspace lifecycle hook commands for a specified stage
#   (e.g., preSync, postSync, afterSync, beforeSync, afterInit) strictly
#   declared in rnex.yaml or .local.rnex.yaml under rnexHooks.<stage>.
#   Adheres to strict opt-in execution: if no hook commands are declared for
#   the stage, zero commands are executed.
#
# Architectural Layer:
#   Lifecycle & Git Hook Dispatcher
#
# Design Pattern:
#   Strategy / Command Dispatcher
#
# Arguments:
#   $1 - Workspace root directory or stage name.
#   $2 - Stage name if $1 was workspace root directory.
#
# Returns:
#   0 on success or if no hooks configured, non-zero if a blocking hook fails.
#
# Purity:
#   @sideEffects Executes user-configured shell commands in workspace subshell.
# ==============================================================================
rnex_hooks_run_stage() {
  if [ $# -ge 2 ] && [ -d "$1" ]; then
    _rhrs_root="$1"
    _rhrs_stage="$2"
    shift 2
  else
    # shellcheck disable=SC2031
    _rhrs_root="${NEXUS_DIR:-${RNEX_ROOT:-.}}"
    _rhrs_stage="${1:-}"
    shift 2>/dev/null || true
  fi
  [ -n "$_rhrs_stage" ] || return 0

  # Check global hook suppression
  # shellcheck disable=SC2031
  [ "${RNEX_IGNORE_HOOKS:-0}" = "1" ] && return 0

  _stage_norm="$(printf '%s' "$_rhrs_stage" | tr '-' '_')"
  if command -v _yaml_to_camel >/dev/null 2>&1; then
    _stage_camel="$(_yaml_to_camel "$_stage_norm")"
  else
    _stage_camel="$(printf '%s' "$_stage_norm" | awk -F'_' '{ out=$1; for(i=2;i<=NF;i++) if($i!="") out=out toupper(substr($i,1,1)) substr($i,2); print out }')"
  fi

  # Re-entrant loop guard: skip re-entrant execution of this hook event
  case ":${RNEX_HOOK_ACTIVE:-}:" in
    *":${_stage_camel}:"*|*":${_stage_norm}:"*) return 0 ;;
  esac

  _stage_cmds=""
  if command -v rnex_yaml_get_rnex_hooks >/dev/null 2>&1; then
    _stage_cmds="$(rnex_yaml_get_rnex_hooks "$_rhrs_root" "$_stage_camel" 2>/dev/null || true)"
  elif command -v yaml_get_rnex_hook_commands >/dev/null 2>&1; then
    _stage_cmds="$(yaml_get_rnex_hook_commands "$_stage_camel" 2>/dev/null || true)"
  fi

  [ -n "$_stage_cmds" ] || return 0

  _prev_active="${RNEX_HOOK_ACTIVE:-}"
  export RNEX_HOOK_ACTIVE="${RNEX_HOOK_ACTIVE:+${RNEX_HOOK_ACTIVE}:}${_stage_camel}"

  _is_blocking=0
  case "$_stage_camel" in
    before*|pre*) _is_blocking=1 ;;
  esac

  # shellcheck disable=SC2031
  _rhrs_args="$*"
  # shellcheck disable=SC2031
  if [ -z "$_rhrs_args" ] && [ -n "${RNEX_ARGS:-}" ]; then
    _rhrs_args="$RNEX_ARGS"
  fi
  # shellcheck disable=SC2031
  _rhrs_cmd="${RNEX_CMD:-${_stage_norm#*_}}"
  # shellcheck disable=SC2031
  _rhrs_config="${RNEX_CONFIG_MERGED:-$_rhrs_root/rnex.yaml}"
  # shellcheck disable=SC2031
  _rhrs_quiet="${RNEX_QUIET:-${_sync_quiet:-0}}"
  # shellcheck disable=SC2031
  _rhrs_skill_dirs="${RNEX_PROVIDER_SKILL_DIRS:-}"
  [ -n "$_rhrs_skill_dirs" ] || _rhrs_skill_dirs="$(get_active_provider_skill_dirs 2>/dev/null || true)"

  while IFS= read -r _rcmd <&3 || [ -n "$_rcmd" ]; do
    [ -n "$_rcmd" ] || continue
    _cmd_rc=0
    case "$-" in
      *e*) _rh_had_e=1 ;;
      *)   _rh_had_e=0 ;;
    esac
    set +e
    (
      RNEX_ROOT="$_rhrs_root"
      RNEX_CONFIG_MERGED="$_rhrs_config"
      RNEX_CMD="$_rhrs_cmd"
      RNEX_ARGS="$_rhrs_args"
      RNEX_HOOK_EVENT="$_stage_camel"
      RNEX_HOOK_ARGS="$_rhrs_args"
      RNEX_QUIET="$_rhrs_quiet"
      RNEX_PROVIDER_SKILL_DIRS="$_rhrs_skill_dirs"
      export RNEX_ROOT RNEX_CONFIG_MERGED RNEX_CMD RNEX_ARGS RNEX_HOOK_EVENT RNEX_HOOK_ARGS RNEX_QUIET RNEX_PROVIDER_SKILL_DIRS RNEX_LIB_DIR NEXUS_DIR WORKSPACE_YAML WORKSPACE_LOCAL_YAML
      _exec_hook_cmd "$_rhrs_root" "$_rcmd"
    )
    _cmd_rc=$?
    [ "$_rh_had_e" -eq 1 ] && set -e
    if [ "$_cmd_rc" -ne 0 ] && [ "$_is_blocking" -eq 1 ]; then
      export RNEX_HOOK_ACTIVE="$_prev_active"
      return "$_cmd_rc"
    fi
  done 3<<EOF_STAGE_CMDS
$_stage_cmds
EOF_STAGE_CMDS
  export RNEX_HOOK_ACTIVE="$_prev_active"
  return 0
}

run_hook() {
  _hook_phase_cmd="$1"
  shift 2>/dev/null || true
  _run_hook_internal "" "$_hook_phase_cmd" "$@"
}

run_internal_plugin_hooks() {
  _hook_phase_cmd="$1"
  shift 2>/dev/null || true
  _RNEX_INTERNAL_PLUGIN_ONLY=1 _run_hook_internal "" "$_hook_phase_cmd" "$@"
}

run_plugin_hook() {
  _hook_target_plugin="$1"
  _hook_phase_cmd="$2"
  shift 2 2>/dev/null || true
  _run_hook_internal "$_hook_target_plugin" "$_hook_phase_cmd" "$@"
}

run_plugin_git_hooks() {
  _hook_name="$1"
  shift 2>/dev/null || true
  hooks_validate_name "$_hook_name" || return 1

  _ws="${NEXUS_DIR:-}"
  _wy="${WORKSPACE_YAML:-$_ws/rnex.yaml}"
  [ -n "$_ws" ] && [ -f "$_wy" ] || return 0

  RNEX_ROOT="$(cd "$_ws" 2>/dev/null && pwd -P)"
  RNEX_CONFIG_MERGED="$_wy"
  RNEX_CMD="hooks"
  RNEX_ARGS="$*"
  RNEX_QUIET="${_sync_quiet:-0}"

  _stdin_data=""
  if [ ! -t 0 ]; then
    _stdin_data="$(cat)"
  fi

  _rpgh_rc=0
  _rpgh_plugins="$(yaml_list_plugins 2>/dev/null || true)"
  [ -n "$_rpgh_plugins" ] || return 0
  while IFS= read -r _pname || [ -n "$_pname" ]; do
    [ -n "$_pname" ] || continue
    yaml_plugin_enabled "$_pname" 2>/dev/null || continue

    RNEX_PLUGIN_DIR="$RNEX_ROOT/.rnex/plugins/$_pname"
    _h_cand="$(_resolve_plugin_hook_script "$RNEX_ROOT" "$_pname" "git_${_hook_name}.sh" "${_hook_name}.sh" || true)"

    if [ -n "$_h_cand" ] && [ -f "$_h_cand" ]; then
      # shellcheck disable=SC2031
      _rpgh_ignore_hooks="${RNEX_IGNORE_HOOKS:-0}"
      if [ "$_rpgh_ignore_hooks" = "1" ] && command -v _plugin_is_builtin >/dev/null 2>&1; then
        _h_pdir="${_h_cand%/*/*}"
        if ! _plugin_is_builtin "$_pname" "$_h_pdir"; then
          continue
        fi
      fi
      chmod +x "$_h_cand" 2>/dev/null || true
      _rpgh_item_rc=0
      if [ -n "$_stdin_data" ]; then
        printf '%s\n' "$_stdin_data"
      fi | env \
        NEXUS_DIR="$RNEX_ROOT" \
        WORKSPACE_YAML="$RNEX_ROOT/${RNEX_CONFIG_FILE:-rnex.yaml}" \
        WORKSPACE_LOCAL_YAML="$RNEX_ROOT/${RNEX_LOCAL_CONFIG_FILE:-.local.rnex.yaml}" \
        RNEX_ROOT="$RNEX_ROOT" \
        RNEX_CONFIG_MERGED="$RNEX_CONFIG_MERGED" \
        RNEX_PLUGIN_DIR="$RNEX_PLUGIN_DIR" \
        RNEX_PLUGINS_DIR="${RNEX_PLUGINS_DIR:-}" \
        RNEX_CMD="$RNEX_CMD" \
        RNEX_ARGS="$RNEX_ARGS" \
        RNEX_QUIET="$RNEX_QUIET" \
        RNEX_LIB_DIR="${RNEX_LIB_DIR:-}" \
        RNEX_IGNORE_HOOKS="$_rpgh_ignore_hooks" \
        RNEX_CONFIG_FILE="${RNEX_CONFIG_FILE:-rnex.yaml}" \
        RNEX_LOCAL_CONFIG_FILE="${RNEX_LOCAL_CONFIG_FILE:-.local.rnex.yaml}" \
        "$_h_cand" "$@" || _rpgh_item_rc=$?
      if [ "$_rpgh_item_rc" -ne 0 ] && [ "$_rpgh_rc" -eq 0 ]; then
        _rpgh_rc="$_rpgh_item_rc"
      fi
    fi
  done <<EOF_RPGH
$_rpgh_plugins
EOF_RPGH
  return "$_rpgh_rc"
}

# ---- Git Hooks Management --------------------------------------------------

# Resolve the canonical filesystem path to the Git hooks directory (.git/hooks).
# Handles standard repositories, git worktrees, and custom gitdirs.
#
# @param $1 Optional workspace root path (defaults to $NEXUS_DIR or current directory).
# @returns Outputs absolute or canonical path to the hooks directory.
# @pure Does not mutate filesystem state.
hooks_get_dir() {
  _hgd_ws="${1:-${NEXUS_DIR:-.}}"
  if ! git -C "$_hgd_ws" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    return 1
  fi
  _hgd_path="$(git -C "$_hgd_ws" rev-parse --git-path hooks 2>/dev/null || true)"
  if [ -z "$_hgd_path" ]; then
    if [ -d "$_hgd_ws/.git" ]; then
      _hgd_path="$_hgd_ws/.git/hooks"
    else
      return 1
    fi
  fi
  case "$_hgd_path" in
    /*) ;;
    *)  _hgd_path="$_hgd_ws/$_hgd_path" ;;
  esac
  printf '%s' "$_hgd_path"
  return 0
}

# Verify whether an executable Repo Nexus hook wrapper is installed in .git/hooks.
# Checks that the file exists, is executable, and contains the official wrapper marker.
#
# @param $1 Hook name to inspect (e.g., pre-commit, post-merge).
# @param $2 Optional workspace root path.
# @returns 0 if installed and valid, 1 otherwise.
# @pure
hooks_is_wrapper_installed() {
  _hiw_name="$1"
  _hiw_ws="${2:-${NEXUS_DIR:-.}}"
  hooks_validate_name "$_hiw_name" || return 1
  _hiw_dir="$(hooks_get_dir "$_hiw_ws")" || return 1
  _hiw_file="$_hiw_dir/$_hiw_name"
  [ -f "$_hiw_file" ] || return 1
  [ -x "$_hiw_file" ] || return 1
  if grep -q "REPO-NEXUS-HOOK-WRAPPER" "$_hiw_file" 2>/dev/null || \
     grep -q "Managed automatically by rnex" "$_hiw_file" 2>/dev/null; then
    return 0
  fi
  # Also consider installed if preserved user wrapper or custom team hook is active
  if [ -f "$_hiw_dir/${_hiw_name}.user" ]; then
    return 0
  fi
  return 1
}

# Install or update an executable Repo Nexus hook wrapper in .git/hooks.
# Preserves existing non-managed user hooks:
# - If the hook has configured commands in rnex.yaml, moves existing hook to <hook>.user and chains it.
# - If the hook has no configured commands, preserves the custom wrapper in place untouched.
# Prevents self-rewrite / inode churn by checking cmp -s before writing.
#
# @param $1 Hook name to install.
# @param $2 Optional workspace root path.
# @returns 0 on success, 1 on failure.
# @sideEffects Creates/modifies files in .git/hooks/.
hooks_install_wrapper() {
  _hiw_hook="$1"
  _hiw_ws="${2:-${NEXUS_DIR:-.}}"
  hooks_validate_name "$_hiw_hook" || return 1
  _hiw_dir="$(hooks_get_dir "$_hiw_ws")" || return 1
  mkdir -p "$_hiw_dir"
  _hiw_dst="$_hiw_dir/$_hiw_hook"

  # If a custom non-sample hook exists without Repo Nexus marker:
  if [ -f "$_hiw_dst" ]; then
    if ! grep -q "REPO-NEXUS-HOOK-WRAPPER" "$_hiw_dst" 2>/dev/null && \
       ! grep -q "Managed automatically by rnex" "$_hiw_dst" 2>/dev/null; then
      _hook_cmds="$(yaml_get_git_hook_commands "$_hiw_hook" 2>/dev/null || true)"
      if [ -n "$_hook_cmds" ]; then
        # Hook has configured rnex commands: preserve user hook as .user and chain (fail closed if .user already exists)
        if [ -e "${_hiw_dst}.user" ]; then
          log_warn "Refusing to overwrite custom git hook .git/hooks/$_hiw_hook because ${_hiw_hook}.user already exists"
          return 0
        fi
        mv "$_hiw_dst" "${_hiw_dst}.user" || return 1
        chmod +x "${_hiw_dst}.user" 2>/dev/null || true
      else
        # Hook has no custom rnex commands: preserve custom wrapper untouched in place
        return 0
      fi
    fi
  fi

  _hiw_bin_esc=""
  if [ -n "${RNEX_BIN_PATH:-}" ]; then
    _hiw_bin_esc="$(printf '%s' "$RNEX_BIN_PATH" | sed "s/'/'\\\\''/g")"
  fi
  _sub_tmp="$(rnex_mktemp_in "$(dirname "$_hiw_dst")" ".rnex_hook" 2>/dev/null || mktemp "${_hiw_dst}.tmp.XXXXXX" 2>/dev/null || mktemp)" || return 1
  cat > "$_sub_tmp" <<HOOK_EOF
#!/bin/sh
# Repo Nexus Git Hook: $_hiw_hook
# REPO-NEXUS-HOOK-WRAPPER
# Managed automatically by rnex. Do not edit manually.

_dir="\$(git rev-parse --show-toplevel 2>/dev/null)"
[ -n "\$_dir" ] || _dir="\$(cd "\$(dirname "\$0")/../.." 2>/dev/null && pwd -P)"
_hooks_dir="\$(dirname "\$0")"
_rnex_installed_bin='${_hiw_bin_esc}'
_stdin_tmp=""
if [ ! -t 0 ] && [ -x "\$_hooks_dir/${_hiw_hook}.user" ]; then
  _stdin_tmp="\$(mktemp)"
  cat > "\$_stdin_tmp"
  trap 'rm -f "\$_stdin_tmp"' EXIT
fi

if [ -n "\$_rnex_installed_bin" ] && [ -x "\$_rnex_installed_bin" ]; then
  if [ -n "\$_stdin_tmp" ]; then
    "\$_rnex_installed_bin" _hook $_hiw_hook "\$@" < "\$_stdin_tmp"
  else
    "\$_rnex_installed_bin" _hook $_hiw_hook "\$@"
  fi
elif command -v rnex >/dev/null 2>&1; then
  if [ -n "\$_stdin_tmp" ]; then
    rnex _hook $_hiw_hook "\$@" < "\$_stdin_tmp"
  else
    rnex _hook $_hiw_hook "\$@"
  fi
fi
_rnex_rc=\$?

# Chain preserved user hook if present
if [ -x "\$_hooks_dir/${_hiw_hook}.user" ]; then
  if [ -n "\$_stdin_tmp" ]; then
    "\$_hooks_dir/${_hiw_hook}.user" "\$@" < "\$_stdin_tmp" || exit \$?
  else
    "\$_hooks_dir/${_hiw_hook}.user" "\$@" || exit \$?
  fi
fi

exit \$_rnex_rc
HOOK_EOF

  chmod +x "$_sub_tmp"

  # Avoid rewriting / modifying file if already identical (prevents inode churn & self-rewrite)
  if [ -f "$_hiw_dst" ] && cmp -s "$_sub_tmp" "$_hiw_dst"; then
    rm -f "$_sub_tmp"
    return 0
  fi

  _hiw_rc=0
  rnex_atomic_write_file "$_hiw_dst" "$_sub_tmp" 0755 || _hiw_rc=$?
  rm -f "$_sub_tmp"
  return "$_hiw_rc"
}

# Synchronize all configured Git hooks into .git/hooks wrappers.
# 1. Installs/updates wrappers for all configured hooks from yaml_get_git_hooks.
# 2. Removes stale Repo Nexus wrappers for hooks no longer configured, restoring <hook>.user if present.
# 3. Cleans up legacy .rnex/hooks if core.hooksPath was configured to it.
#
# @param $1 Optional workspace root path.
# @returns 0 on success.
# @sideEffects Modifies files in .git/hooks/.
hooks_sync_all() {
  _hsa_ws="${1:-${NEXUS_DIR:-.}}"
  _hsa_dir="$(hooks_get_dir "$_hsa_ws")" || return 0
  mkdir -p "$_hsa_dir"

  _configured_hooks="$(yaml_get_git_hooks 2>/dev/null || true)"

  # 1. Install or update wrappers for all configured hooks
  for _hsa_hook in $_configured_hooks; do
    [ -n "$_hsa_hook" ] || continue
    hooks_install_wrapper "$_hsa_hook" "$_hsa_ws"
  done

  # 2. Clean up stale Repo Nexus wrappers for hooks no longer configured
  if [ -d "$_hsa_dir" ]; then
    for _hsa_file in "$_hsa_dir"/*; do
      [ -f "$_hsa_file" ] || continue
      case "$_hsa_file" in
        *.sample|*.user|*.tmp.*) continue ;;
      esac
      _hsa_base="$(basename "$_hsa_file")"
      if grep -q "REPO-NEXUS-HOOK-WRAPPER" "$_hsa_file" 2>/dev/null || \
         grep -q "Managed automatically by rnex" "$_hsa_file" 2>/dev/null; then
        if [ -n "$_configured_hooks" ] && printf '%s\n' "$_configured_hooks" | grep -Fxq -- "$_hsa_base"; then
          : # Configured hook, keep active
        else
          rm -f "$_hsa_file"
          # Restore preserved user hook if present
          if [ -f "$_hsa_dir/${_hsa_base}.user" ]; then
            mv "$_hsa_dir/${_hsa_base}.user" "$_hsa_file"
            chmod +x "$_hsa_file" 2>/dev/null || true
          fi
        fi
      fi
    done
  fi

  # 3. Clean up legacy .rnex/hooks if core.hooksPath was previously set to it
  _hp="$(git -C "$_hsa_ws" config --get core.hooksPath 2>/dev/null || true)"
  if [ "$_hp" = ".rnex/hooks" ] || [ "$_hp" = "$_hsa_ws/.rnex/hooks" ]; then
    git -C "$_hsa_ws" config --unset core.hooksPath 2>/dev/null || true
  fi
  rm -rf "${_hsa_ws:?}/.rnex/hooks" 2>/dev/null || true
  return 0
}

# Verify that all configured Git hooks have active wrappers installed in .git/hooks.
#
# @param $1 Optional workspace root path.
# @returns 0 if all configured hooks are installed and executable,
#          1 if any configured hook wrapper is missing/invalid,
#          2 if no Git hooks are configured in workspace.
# @pure
hooks_verify_all() {
  _hva_ws="${1:-${NEXUS_DIR:-.}}"
  _hva_hooks="$(yaml_get_git_hooks 2>/dev/null || true)"
  [ -n "$_hva_hooks" ] || return 2

  _hva_dir="$(hooks_get_dir "$_hva_ws")" || return 1
  [ -d "$_hva_dir" ] || return 1

  for _hva_h in $_hva_hooks; do
    [ -n "$_hva_h" ] || continue
    if ! hooks_is_wrapper_installed "$_hva_h" "$_hva_ws"; then
      return 1
    fi
  done
  return 0
}

# ==============================================================================
# rnex_hooks_sync_git
#
# Summary:
#   Synchronizes Git hook wrappers in .git/hooks based strictly on configured
#   git.hooks in rnex.yaml or .local.rnex.yaml. If git.hooks is absent, empty,
#   or has all hooks disabled, zero wrappers are installed and any stale
#   Repo Nexus wrappers are cleaned up.
#
# Architectural Layer:
#   Lifecycle & Git Hook Dispatcher
#
# Design Pattern:
#   Facade / Reconciler
#
# Arguments:
#   $1 - Optional workspace root directory (defaults to NEXUS_DIR or .).
#
# Returns:
#   0 on success.
#
# Purity:
#   @sideEffects Reconciles .git/hooks directory files.
# ==============================================================================
rnex_hooks_sync_git() {
  _rhsg_ws="${1:-${NEXUS_DIR:-.}}"
  hooks_sync_all "$_rhsg_ws"
}

# Backward compatibility wrapper for rnex_hooks_sync_git
install_git_hooks() {
  _ws_dir="${1:-${NEXUS_DIR:-.}}"
  if ! git -C "$_ws_dir" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    return 0
  fi
  rnex_hooks_sync_git "$_ws_dir"
}

# Delegate to repository-owned hook in scripts/githooks/<hook> or .githooks/<hook>
_delegate_repo_githook() {
  _drg_hook="$1"; _drg_non_blocking="$2"; _drg_stdin="$3"
  shift 3 || true

  _drg_script=""
  if [ -x "$NEXUS_DIR/scripts/githooks/$_drg_hook" ]; then
    _drg_script="$NEXUS_DIR/scripts/githooks/$_drg_hook"
  elif [ -x "$NEXUS_DIR/.githooks/$_drg_hook" ]; then
    _drg_script="$NEXUS_DIR/.githooks/$_drg_hook"
  fi
  [ -n "$_drg_script" ] || return 0

  if [ -n "$_drg_stdin" ]; then
    if [ "$_drg_non_blocking" -eq 1 ]; then
      printf '%s\n' "$_drg_stdin" | "$_drg_script" "$@" || true
    else
      printf '%s\n' "$_drg_stdin" | "$_drg_script" "$@" || return $?
    fi
  else
    if [ "$_drg_non_blocking" -eq 1 ]; then
      "$_drg_script" "$@" || true
    else
      "$_drg_script" "$@" || return $?
    fi
  fi
}

# Execute a Git hook by name, reading configured commands from git.hooks.<hook_name>,
# running active plugin git hooks, and delegating to repo-owned hooks.
run_git_hook() {
  _hook_name="$1"
  shift 2>/dev/null || true
  hooks_validate_name "$_hook_name" || die "Invalid Git hook name: $_hook_name"
  # shellcheck disable=SC2031
  [ "${RNEX_IGNORE_HOOKS:-0}" = "1" ] && return 0
  export _RNEX_INSIDE_HOOK=1
  require_workspace

  _is_blocking=1
  case "$_hook_name" in
    post-*) _is_blocking=0 ;;
  esac

  _stdin_data=""
  if [ ! -t 0 ]; then
    _stdin_data="$(cat)"
  fi

  # 1. Execute configured commands from git.hooks.<hook_name>
  _cmds="$(yaml_get_git_hook_commands "$_hook_name" 2>/dev/null || true)"
  if [ -n "$_cmds" ]; then
    while IFS= read -r _c || [ -n "$_c" ]; do
      [ -n "$_c" ] || continue
      if [ "$_is_blocking" -eq 1 ]; then
        _exec_hook_cmd "$NEXUS_DIR" "$_c" || return $?
      else
        _exec_hook_cmd "$NEXUS_DIR" "$_c" || true
      fi
    done <<EOF_GH_CMDS
$_cmds
EOF_GH_CMDS
  fi

  # 2. Plugin git hooks (only if hook is configured in workspace git.hooks)
  _configured_git_hooks="$(yaml_get_git_hooks 2>/dev/null || true)"
  if [ -n "$_configured_git_hooks" ] && printf '%s\n' "$_configured_git_hooks" | grep -Fxq -- "$_hook_name"; then
    _pgh_rc=0
    if [ -n "$_stdin_data" ]; then
      printf '%s\n' "$_stdin_data" | run_plugin_git_hooks "$_hook_name" "$@" || _pgh_rc=$?
    else
      run_plugin_git_hooks "$_hook_name" "$@" || _pgh_rc=$?
    fi
    if [ "$_is_blocking" -eq 1 ] && [ "$_pgh_rc" -ne 0 ]; then
      return "$_pgh_rc"
    fi
  fi

  # 3. Delegate to repository-owned githook in scripts/githooks or .githooks
  _drg_blocking=1
  [ "$_is_blocking" -eq 1 ] && _drg_blocking=0
  _drg_rc=0
  _delegate_repo_githook "$_hook_name" "$_drg_blocking" "$_stdin_data" "$@" || _drg_rc=$?
  if [ "$_is_blocking" -eq 1 ] && [ "$_drg_rc" -ne 0 ]; then
    return "$_drg_rc"
  fi

  return 0
}
