#!/bin/sh
# shellcheck shell=sh
# ============================================================================
# lib/sdk/skills.sh — User skill registration & cleanup across AI providers
# ============================================================================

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
  [ -n "$_skill_desc" ] || _skill_desc="Repo Nexus agentic skill protocol for ${full_name}."
  _skill_desc="$(printf '%s' "$_skill_desc" | tr '\n\r' '  ' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//;s/"/\\"/g')"

  for provider_dir in $_dirs; do
    if ! rnex_sdk_validate_rel_path "$_r" "$provider_dir"; then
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
        _sk_tmp="$(rnex_sdk_mktemp_in "$_dst_dir" ".rnex_sk")" || continue
        cat << EOF > "$_sk_tmp"
# User Skill: ${full_name}

CRITICAL: Do not execute inline heuristics. Read and strictly follow the agentic skill protocol at:
\`${target_path}\`
EOF
        rnex_sdk_atomic_write "$_dst_file" "$_sk_tmp" || rm -f "$_sk_tmp"
        rm -f "$_sk_tmp" 2>/dev/null || true
        ;;
      *)
        if ! rnex_sdk_validate_rel_path "$_r" "$provider_dir/${full_name}"; then
          log_warn "Refusing unsafe or symlinked skill directory: $provider_dir/${full_name}"
          continue
        fi
        _dst_dir="$_r/$provider_dir/${full_name}"
        _dst_file="$_dst_dir/SKILL.md"
        mkdir -p "$_dst_dir" || continue
        [ ! -L "$_r/$provider_dir/${full_name}.md" ] || { log_warn "Refusing symlinked skill file: $provider_dir/${full_name}.md"; continue; }
        [ ! -L "$_dst_file" ] || { log_warn "Refusing symlinked skill file: $provider_dir/${full_name}/SKILL.md"; continue; }
        rm -f "$_r/$provider_dir/${full_name}.md" 2>/dev/null || true
        _sk_tmp="$(rnex_sdk_mktemp_in "$_dst_dir" ".rnex_sk")" || continue
        cat << EOF > "$_sk_tmp"
---
name: ${full_name}
description: "${_skill_desc}"
---

# User Skill: ${full_name}

CRITICAL: Do not execute inline heuristics. Read and strictly follow the agentic skill protocol at:
\`${target_path}\`
EOF
        rnex_sdk_atomic_write "$_dst_file" "$_sk_tmp" || rm -f "$_sk_tmp"
        rm -f "$_sk_tmp" 2>/dev/null || true
        ;;
    esac
  done
}

rnex_register_user_skill() {
  rnex_generate_user_skill "$@"
}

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
    rnex_sdk_validate_rel_path "$_r" "$provider_dir" || continue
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
    case "$_sk_dir" in
      "$_cp_ws"/?*)
        _cp_rel="${_sk_dir#"$_cp_ws"/}"
        if rnex_sdk_has_symlink_component "$_cp_ws" "$_cp_rel"; then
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
  _pname="${_pdir##*/}"
  if [ -d "$_pdir/skills" ]; then
    for _sk_file in "$_pdir/skills"/*.md; do
      [ -f "$_sk_file" ] || continue
      _sk_name="${_sk_file##*/}"
      _sk_name="${_sk_name%.md}"
      rnex_unregister_user_skill "$_sk_name" "$_pname"
      rnex_unregister_user_skill "$_sk_name"
    done
  fi
}

# Register all skills/*.md belonging to <plugin> across active provider directories.
rnex_sdk_sync_plugin_skills() {
  _ssps_ws="${1:-${RNEX_ROOT:-${NEXUS_DIR:-$PWD}}}"
  _ssps_plugin="$2"
  _ssps_sdir="$_ssps_ws/.rnex/plugins/$_ssps_plugin/skills"
  [ -d "$_ssps_sdir" ] || return 0
  for _ssps_f in "$_ssps_sdir"/*.md; do
    [ -f "$_ssps_f" ] || continue
    _ssps_name="${_ssps_f##*/}"
    _ssps_name="${_ssps_name%.md}"
    rnex_register_user_skill "$_ssps_name" ".rnex/plugins/$_ssps_plugin/skills/${_ssps_name}.md" "$_ssps_plugin"
  done
}

# Unregister all skills/*.md belonging to <plugin> from active provider directories.
rnex_sdk_clean_plugin_skills() {
  _scps_ws="${1:-${RNEX_ROOT:-${NEXUS_DIR:-$PWD}}}"
  _scps_plugin="$2"
  _scps_pdir="$_scps_ws/.rnex/plugins/$_scps_plugin"
  if [ -d "$_scps_pdir/skills" ]; then
    clean_plugin_user_skills "$_scps_pdir"
    return 0
  fi
  _scps_src="${RNEX_PLUGINS_DIR:-}/$_scps_plugin"
  [ -d "$_scps_src/skills" ] && clean_plugin_user_skills "$_scps_src"
  return 0
}
