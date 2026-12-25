#!/bin/sh
# shellcheck shell=sh
# ============================================================================
# lib/sdk/provider.sh — Manifest-driven AI provider sync & disable lifecycle
# ============================================================================

_sdk_get_provider_manifest_field() {
  _sgm_ws="$1"; _sgm_prov="$2"; _sgm_key="$3"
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
      [ -n "$_sgm_cand_dir" ] && [ -f "$_sgm_cand_dir/plugin.yaml" ] && { _sgm_pdir="$_sgm_cand_dir"; break; }
    done
  fi
  [ -n "$_sgm_pdir" ] && [ -f "$_sgm_pdir/plugin.yaml" ] || return 0
  if command -v plugin_get_field >/dev/null 2>&1; then
    plugin_get_field "$_sgm_pdir" "$_sgm_key"
    return 0
  fi
  _sdk_clean_plugin_field "$_sgm_pdir/plugin.yaml" "$_sgm_key"
}

rnex_sdk_sync_provider() {
  _ssp_ws="${1:-${RNEX_ROOT:-${NEXUS_DIR:-$PWD}}}"
  _ssp_prov="$2"

  _ssp_ign="$(_sdk_get_provider_manifest_field "$_ssp_ws" "$_ssp_prov" "ignore_file")"
  if [ -n "$_ssp_ign" ]; then
    rnex_sdk_validate_rel_path "$_ssp_ws" "$_ssp_ign" || { log_err "Plugin '$_ssp_prov' declares unsafe ignore_file outside workspace: $_ssp_ign"; return 1; }
    _ssp_ign_cmt="$(_sdk_get_provider_manifest_field "$_ssp_ws" "$_ssp_prov" "ignore_comment")"
    _ssp_ign_msg="$(_sdk_get_provider_manifest_field "$_ssp_ws" "$_ssp_prov" "ignore_message")"
    ensure_provider_ignore "$_ssp_ws/$_ssp_ign" "$_ssp_ign_cmt" "$_ssp_ign_msg"
  fi

  _ssp_instr="$(_sdk_get_provider_manifest_field "$_ssp_ws" "$_ssp_prov" "instruction_file")"
  if [ -n "$_ssp_instr" ]; then
    rnex_sdk_validate_rel_path "$_ssp_ws" "$_ssp_instr" || { log_err "Plugin '$_ssp_prov' declares unsafe instruction_file outside workspace: $_ssp_instr"; return 1; }
    merge_rnex_instructions "$_ssp_ws/$_ssp_instr"
  fi

  _ssp_sk_dir="$(_sdk_get_provider_manifest_field "$_ssp_ws" "$_ssp_prov" "skill_dir")"
  if [ -n "$_ssp_sk_dir" ]; then
    rnex_sdk_validate_rel_path "$_ssp_ws" "$_ssp_sk_dir" || { log_err "Plugin '$_ssp_prov' declares unsafe skill_dir outside workspace: $_ssp_sk_dir"; return 1; }
    if ! provider_option_enabled "$_ssp_prov" "skills" 2>/dev/null; then
      clean_provider_user_skills "$_ssp_ws/$_ssp_sk_dir"
    fi
  fi

  rnex_sdk_sync_provider_hooks "$_ssp_ws" "$_ssp_prov"

  [ -n "$_ssp_sk_dir" ] && _sdk_rmdir_empty_parents "$_ssp_ws" "${_ssp_ws}/${_ssp_sk_dir%/*}"
  [ -n "$_ssp_instr" ] && _sdk_rmdir_empty_parents "$_ssp_ws" "${_ssp_ws}/${_ssp_instr%/*}"
  return 0
}

rnex_sdk_disable_provider() {
  _sdp_ws="${1:-${RNEX_ROOT:-${NEXUS_DIR:-$PWD}}}"
  _sdp_prov="$2"

  _sdp_ign="$(_sdk_get_provider_manifest_field "$_sdp_ws" "$_sdp_prov" "ignore_file")"
  if [ -n "$_sdp_ign" ]; then
    rnex_sdk_validate_rel_path "$_sdp_ws" "$_sdp_ign" || { log_err "Plugin '$_sdp_prov' declares unsafe ignore_file outside workspace: $_sdp_ign"; return 1; }
    clean_provider_ignore "$_sdp_ws/$_sdp_ign"
  fi

  _sdp_sk_dir="$(_sdk_get_provider_manifest_field "$_sdp_ws" "$_sdp_prov" "skill_dir")"
  if [ -n "$_sdp_sk_dir" ]; then
    rnex_sdk_validate_rel_path "$_sdp_ws" "$_sdp_sk_dir" || { log_err "Plugin '$_sdp_prov' declares unsafe skill_dir outside workspace: $_sdp_sk_dir"; return 1; }
    clean_provider_user_skills "$_sdp_ws/$_sdp_sk_dir"
  fi

  rnex_sdk_clean_provider_hooks "$_sdp_ws" "$_sdp_prov"

  _sdp_instr="$(_sdk_get_provider_manifest_field "$_sdp_ws" "$_sdp_prov" "instruction_file")"
  if [ -n "$_sdp_instr" ]; then
    rnex_sdk_validate_rel_path "$_sdp_ws" "$_sdp_instr" || { log_err "Plugin '$_sdp_prov' declares unsafe instruction_file outside workspace: $_sdp_instr"; return 1; }
    clean_rnex_instructions "$_sdp_ws/$_sdp_instr"
  fi

  [ -n "$_sdp_sk_dir" ] && _sdk_rmdir_empty_parents "$_sdp_ws" "$_sdp_ws/$_sdp_sk_dir"
  [ -n "$_sdp_instr" ] && _sdk_rmdir_empty_parents "$_sdp_ws" "${_sdp_ws}/${_sdp_instr%/*}"
  return 0
}
