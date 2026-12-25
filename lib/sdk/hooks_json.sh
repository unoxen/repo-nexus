#!/bin/sh
# shellcheck shell=sh
# ============================================================================
# lib/sdk/hooks_json.sh — JSON provider lifecycle hooks projection & ownership
# ============================================================================

# Safely escape a string for embedding inside a JSON literal (RFC 8259).
rnex_sdk_escape_json_string() {
  case "${1:-}" in
    '') return 0 ;;
    *[!a-zA-Z0-9\ ._,:/-]*) ;;
    *) printf '%s' "$1"; return 0 ;;
  esac
  LC_ALL=C _RNEX_JSON_IN="$1" awk '
    BEGIN {
      for (i = 1; i < 32; i++) ESC[sprintf("%c", i)] = sprintf("\\u%04x", i)
      ESC["\""] = "\\\""; ESC["\\"] = "\\\\"
      ESC["\b"] = "\\b"; ESC["\f"] = "\\f"; ESC["\n"] = "\\n"; ESC["\r"] = "\\r"; ESC["\t"] = "\\t"
      s = ENVIRON["_RNEX_JSON_IN"]; n = length(s); out = ""
      for (i = 1; i <= n; i++) { c = substr(s, i, 1); out = out ((c in ESC) ? ESC[c] : c) }
      printf "%s", out
    }
  '
}

# Map canonical lifecycle event names to provider-native event keys via plugin.yaml.
rnex_sdk_map_hook_event() {
  _provider="$1"; _event="$2"
  _map_ws="${RNEX_ROOT:-${NEXUS_DIR:-$PWD}}"
  _ev_map="$(_sdk_get_provider_manifest_field "$_map_ws" "$_provider" "hooks_events" 2>/dev/null || true)"
  for _pair in $_ev_map; do
    case "$_pair" in
      *:*)
        _src_ev="${_pair%%:*}"; _dst_ev="${_pair#*:}"
        if [ "$_src_ev" = "$_event" ] && [ -n "$_dst_ev" ]; then
          printf '%s\n' "$_dst_ev"
          return 0
        fi
        ;;
    esac
  done
  printf '%s\n' "$_event"
}

_sdk_lock_acquire() {
  if command -v rnex_lock_acquire >/dev/null 2>&1; then
    rnex_lock_acquire "$1" 30
    return $?
  fi
  log_err "rnex_lock_acquire unavailable (lib/core.sh not loaded)"
  return 1
}

_sdk_lock_release() {
  if command -v rnex_lock_release >/dev/null 2>&1; then
    rnex_lock_release "$1"
    return $?
  fi
  return 0
}

# Unified single-pass scanner for top-level `"hooks"` in a JSON object file.
# mode="strip":   writes JSON without `"hooks"` to stdout.
# mode="extract": writes raw `"hooks":<value>` substring to stdout.
_sdk_json_hooks_scan() {
  _sjhs_file="$1"; _sjhs_mode="$2"
  awk -v MODE="$_sjhs_mode" '
    BEGIN {
      in_str = 0; esc = 0; obj_d = 0; arr_d = 0
      scan_h = 0; h_state = ""; h_d = 0; skip_c = 0; had_prev_comma = 0
      buf = ""; hbuf = ""
    }
    {
      len = length($0)
      for (i = 1; i <= len; i++) {
        c = substr($0, i, 1)
        if (esc) {
          if (scan_h) { if (MODE == "extract") hbuf = hbuf c } else buf = buf c
          esc = 0; continue
        }
        if (c == "\\") {
          if (scan_h) { if (MODE == "extract") hbuf = hbuf c } else buf = buf c
          esc = 1; continue
        }
        if (c == "\"") {
          if (scan_h && h_state == "init") {
            in_str = 1; h_state = "str"
            if (MODE == "extract") hbuf = hbuf c
            continue
          }
          in_str = !in_str
          if (scan_h && h_state == "str" && !in_str) {
            if (MODE == "extract") { hbuf = hbuf c; exit 0 }
            scan_h = 0; h_state = ""
            if (!had_prev_comma) skip_c = 1
            had_prev_comma = 0; continue
          }
          if (scan_h) { if (MODE == "extract") hbuf = hbuf c } else buf = buf c
          continue
        }
        if (in_str) {
          if (scan_h) { if (MODE == "extract") hbuf = hbuf c } else buf = buf c
          continue
        }
        if (scan_h) {
          if (MODE == "extract") hbuf = hbuf c
          if (h_state == "init") {
            if (c == " " || c == "\t" || c == "\n" || c == "\r") continue
            if (c == "{") { obj_d++; h_state = "obj"; h_d = 1; continue }
            if (c == "[") { arr_d++; h_state = "arr"; h_d = 1; continue }
            h_state = "prim"; continue
          } else if (h_state == "obj") {
            if (c == "{") { obj_d++; h_d++ }
            else if (c == "}") {
              obj_d--; h_d--
              if (h_d == 0) {
                if (MODE == "extract") exit 0
                scan_h = 0; h_state = ""; if (!had_prev_comma) skip_c = 1; had_prev_comma = 0
              }
            }
            else if (c == "[") arr_d++
            else if (c == "]") arr_d--
            continue
          } else if (h_state == "arr") {
            if (c == "[") { arr_d++; h_d++ }
            else if (c == "]") {
              arr_d--; h_d--
              if (h_d == 0) {
                if (MODE == "extract") exit 0
                scan_h = 0; h_state = ""; if (!had_prev_comma) skip_c = 1; had_prev_comma = 0
              }
            }
            else if (c == "{") obj_d++
            else if (c == "}") obj_d--
            continue
          } else if (h_state == "prim") {
            if (c == "," || c == "}" || c == " " || c == "\t" || c == "\n" || c == "\r") {
              if (MODE == "extract") { hbuf = substr(hbuf, 1, length(hbuf) - 1); exit 0 }
              scan_h = 0; h_state = ""
              if (c == ",") { if (had_prev_comma) buf = buf c }
              else if (c == "}") { obj_d--; buf = buf c }
              else if (!had_prev_comma) skip_c = 1
              had_prev_comma = 0; continue
            }
            continue
          }
        }
        if (c == "{") obj_d++
        else if (c == "}") obj_d--
        else if (c == "[") arr_d++
        else if (c == "]") arr_d--

        if (MODE == "strip" && skip_c) {
          if (c == " " || c == "\t" || c == "\n" || c == "\r") continue
          skip_c = 0; if (c == ",") continue
        }

        if (obj_d == 1 && c == ":" && match(buf, /"hooks"[ \t\r\n]*$/)) {
          prefix = substr(buf, 1, RSTART - 1); trimmed_p = prefix
          sub(/[ \t\r\n]*$/, "", trimmed_p)
          last_ch = (length(trimmed_p) > 0) ? substr(trimmed_p, length(trimmed_p), 1) : ""
          if (last_ch == "{" || last_ch == ",") {
            if (MODE == "strip") {
              if (last_ch == ",") { had_prev_comma = 1; buf = substr(trimmed_p, 1, length(trimmed_p) - 1) }
              else { had_prev_comma = 0; buf = trimmed_p }
            } else {
              hbuf = "\"hooks\":"
            }
            scan_h = 1; h_state = "init"; h_d = 0; continue
          }
        }
        buf = buf c
      }
      if (!scan_h) buf = buf "\n"
    }
    END {
      if (MODE == "extract") { if (length(hbuf) > 0) printf "%s", hbuf }
      else printf "%s", buf
    }
  ' "$_sjhs_file"
}

_sdk_settings_lock_path() {
  _sslp_file="$1"; _sslp_ws="${2:-${RNEX_ROOT:-${NEXUS_DIR:-}}}"
  if [ -n "$_sslp_ws" ] && [ -d "$_sslp_ws/.rnex" ]; then
    printf '%s/.rnex/tmp/sdk-settings.lock' "$_sslp_ws"
  else
    _sslp_dir="${_sslp_file%/*}"
    [ -n "$_sslp_dir" ] && [ "$_sslp_dir" != "$_sslp_file" ] || _sslp_dir="."
    printf '%s/.sdk-settings.lock' "$_sslp_dir"
  fi
}

_sdk_clean_json_hooks_unlocked() {
  _scjh_file="$1"; _scjh_ws="${2:-${RNEX_ROOT:-${NEXUS_DIR:-}}}"
  [ -f "$_scjh_file" ] || return 0
  _scjh_initial_clean="$(tr -d ' \t\r\n{}' < "$_scjh_file" 2>/dev/null)" || return 1
  if [ -z "$_scjh_initial_clean" ]; then
    rm -f "$_scjh_file" || return 1
    return 0
  fi
  if grep -q '"hooks"' "$_scjh_file" 2>/dev/null; then
    if [ -n "$_scjh_ws" ] && [ -d "$_scjh_ws/.rnex" ]; then
      _scjh_tmp="$(rnex_sdk_mktemp_in "$_scjh_ws/.rnex/tmp" "hooks_clean")" || return 1
    else
      _scjh_dir="${_scjh_file%/*}"
      [ -n "$_scjh_dir" ] && [ "$_scjh_dir" != "$_scjh_file" ] || _scjh_dir="."
      _scjh_tmp="$(rnex_sdk_mktemp_in "$_scjh_dir" ".rnex_hooks_clean")" || return 1
    fi
    if ! _sdk_json_hooks_scan "$_scjh_file" "strip" > "$_scjh_tmp"; then
      rm -f "$_scjh_tmp"
      return 1
    fi
    _scjh_clean="$(tr -d ' \t\r\n{}' < "$_scjh_tmp")" || { rm -f "$_scjh_tmp"; return 1; }
    if [ -z "$_scjh_clean" ]; then
      rm -f "$_scjh_tmp" "$_scjh_file" || { rm -f "$_scjh_tmp"; return 1; }
    else
      rnex_sdk_atomic_write "$_scjh_file" "$_scjh_tmp" || { rm -f "$_scjh_tmp"; return 1; }
    fi
  fi
  return 0
}

_sdk_clean_json_hooks() {
  _scjh_pub_file="$1"
  _scjh_pub_ws="${2:-${RNEX_ROOT:-${NEXUS_DIR:-}}}"
  [ -f "$_scjh_pub_file" ] || return 0
  _scjh_lock="$(_sdk_settings_lock_path "$_scjh_pub_file" "$_scjh_pub_ws")"
  rnex_sdk_with_lock "$_scjh_lock" 30 -- _sdk_clean_json_hooks_unlocked "$_scjh_pub_file" "$_scjh_pub_ws"
}

_sdk_file_cksum() {
  [ -f "$1" ] || return 1
  cksum < "$1" 2>/dev/null | awk '{print $1 ":" $2}'
}

_sdk_json_hooks_fingerprint() {
  _sjhf_file="$1"
  [ -f "$_sjhf_file" ] || return 0
  _sjhf_raw="$(_sdk_json_hooks_scan "$_sjhf_file" "extract" 2>/dev/null || true)"
  [ -n "$_sjhf_raw" ] || return 0
  printf '%s' "$_sjhf_raw" | tr -d ' \t\r\n' | cksum | awk '{print $1 ":" $2}'
}

_sdk_write_managed_hooks_record() {
  _swmhr_file="$1"; _swmhr_val="$2"
  _swmhr_dir="${_swmhr_file%/*}"
  mkdir -p "$_swmhr_dir" || return 1
  _swmhr_tmp="$(rnex_sdk_mktemp_in "$_swmhr_dir" ".rnex_mh")" || return 1
  printf '%s\n' "$_swmhr_val" > "$_swmhr_tmp"
  _swmhr_rc=0
  rnex_sdk_atomic_write "$_swmhr_file" "$_swmhr_tmp" || _swmhr_rc=$?
  rm -f "$_swmhr_tmp"
  return "$_swmhr_rc"
}

_sdk_check_managed_json_ownership() {
  _scmjo_file="$1"; _scmjo_managed="$2"
  [ -f "$_scmjo_file" ] || return 0
  _scmjo_cur="$(_sdk_json_hooks_fingerprint "$_scmjo_file")"
  [ -n "$_scmjo_cur" ] || return 0
  _scmjo_exp=""
  [ -n "$_scmjo_managed" ] && [ -f "$_scmjo_managed" ] && _scmjo_exp="$(cat "$_scmjo_managed" 2>/dev/null || true)"
  [ "$_scmjo_exp" = "hooks_cksum:${_scmjo_cur}" ] && return 0
  return 1
}

_sdk_clean_managed_json_hooks_unlocked() {
  _scmh_file="$1"; _scmh_ws="$2"; _scmh_managed="$3"
  if ! _sdk_check_managed_json_ownership "$_scmh_file" "$_scmh_managed"; then
    log_warn "Preserving user-managed hooks in $_scmh_file"
    return 0
  fi
  _scmh_rc=0
  _sdk_clean_json_hooks_unlocked "$_scmh_file" "$_scmh_ws" || _scmh_rc=$?
  [ "$_scmh_rc" -eq 0 ] && [ -n "$_scmh_managed" ] && rm -f "$_scmh_managed" 2>/dev/null || true
  return "$_scmh_rc"
}

_sdk_clean_managed_json_hooks() {
  _scmh_file="$1"; _scmh_ws="$2"; _scmh_managed="$3"
  [ -f "$_scmh_file" ] || { [ -n "$_scmh_managed" ] && rm -f "$_scmh_managed" 2>/dev/null || true; return 0; }
  _scmh_lock="$(_sdk_settings_lock_path "$_scmh_file" "$_scmh_ws")"
  rnex_sdk_with_lock "$_scmh_lock" 30 -- _sdk_clean_managed_json_hooks_unlocked "$_scmh_file" "$_scmh_ws" "$_scmh_managed"
}

_sdk_merge_settings_json_unlocked() {
  _smj_file="$1"; _smj_block_file="$2"; _smj_ws="$3"; _smj_managed="${4:-}"; _smj_new_ck="${5:-}"
  if [ -n "$_smj_managed" ] && ! _sdk_check_managed_json_ownership "$_smj_file" "$_smj_managed"; then
    log_warn "Preserving user-managed hooks in $_smj_file"
    return 0
  fi
  _sdk_clean_json_hooks_unlocked "$_smj_file" "$_smj_ws" || return 1
  _smj_tmp=""
  if [ -f "$_smj_file" ]; then
    _smj_tmp="$(rnex_sdk_mktemp_in "$_smj_ws/.rnex/tmp" "settings_merge")" || return 1
    if ! awk -v hfile="$_smj_block_file" '
      BEGIN { inserted = 0; hooks_text = ""; while ((getline line < hfile) > 0) hooks_text = hooks_text (hooks_text == "" ? "" : "\n") line; close(hfile) }
      {
        if (!inserted && match($0, /\{/)) {
          before = substr($0, 1, RSTART); after = substr($0, RSTART + 1)
          if (after ~ /^[ \t]*$/) printf "%s\n%s,\n", before, hooks_text
          else printf "%s\n%s,\n%s\n", before, hooks_text, after
          inserted = 1; next
        }
        print
      }
    ' "$_smj_file" > "$_smj_tmp" || ! rnex_sdk_atomic_write "$_smj_file" "$_smj_tmp"; then
      rm -f "$_smj_tmp"
      return 1
    fi
  else
    mkdir -p "${_smj_file%/*}" || return 1
    _smj_tmp="$(rnex_sdk_mktemp_in "$_smj_ws/.rnex/tmp" "settings_new")" || return 1
    if ! { printf '{\n'; cat "$_smj_block_file"; printf '}\n'; } > "$_smj_tmp" || ! rnex_sdk_atomic_write "$_smj_file" "$_smj_tmp"; then
      rm -f "$_smj_tmp"
      return 1
    fi
  fi
  rm -f "$_smj_tmp" 2>/dev/null || true
  if [ -n "$_smj_managed" ] && [ -n "$_smj_new_ck" ]; then
    _sdk_write_managed_hooks_record "$_smj_managed" "hooks_cksum:${_smj_new_ck}" || return 1
  fi
  return 0
}

_sdk_merge_settings_json() {
  _smj_ws="$3"
  mkdir -p "$_smj_ws/.rnex/tmp" || return 1
  rnex_sdk_with_lock "$_smj_ws/.rnex/tmp/sdk-settings.lock" 30 -- _sdk_merge_settings_json_unlocked "$@"
}

_sdk_rmdir_empty_parents() {
  _srep_ws="${1%/}"; _srep_dir="$2"
  while [ -n "$_srep_dir" ] && [ "$_srep_dir" != "$_srep_ws" ] && [ "$_srep_dir" != "/" ] && [ "$_srep_dir" != "." ]; do
    rmdir "$_srep_dir" 2>/dev/null || break
    _srep_dir="${_srep_dir%/*}"
    [ -n "$_srep_dir" ] || _srep_dir="/"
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
  if ! rnex_sdk_validate_rel_path "$_scph_ws" "$_scph_file"; then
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
  _sdk_rmdir_empty_parents "$_scph_ws" "${_scph_target%/*}"
}

_sdk_render_hooks_property_block() {
  _srh_style="$1"; _srh_dir="$2"; _srh_events="$3"

  printf '  "hooks": {\n'
  _first_ev=1
  for _tev in $_srh_events; do
    [ "$_first_ev" -eq 0 ] && printf ',\n'
    _first_ev=0
    _esc_ev="$(rnex_sdk_escape_json_string "$_tev")"
    printf '    "%s": [\n' "$_esc_ev"
    [ "$_srh_style" = "envelope" ] && printf '      {\n        "hooks": [\n'
    _first_cmd=1
    while IFS= read -r _cmd || [ -n "$_cmd" ]; do
      [ -n "$_cmd" ] || continue
      [ "$_first_cmd" -eq 0 ] && printf ',\n'
      _first_cmd=0
      _esc_cmd="$(rnex_sdk_escape_json_string "$_cmd")"
      case "$_srh_style" in
        dual_command|copilot)
          printf '      {\n        "type": "command",\n        "bash": "%s",\n        "command": "%s"\n      }' "$_esc_cmd" "$_esc_cmd"
          ;;
        flat)
          printf '      {\n        "command": "%s"\n      }' "$_esc_cmd"
          ;;
        envelope)
          printf '          {\n            "type": "command",\n            "command": "%s"\n          }' "$_esc_cmd"
          ;;
      esac
    done < "$_srh_dir/ev_${_tev}.cmds"
    if [ "$_srh_style" = "envelope" ]; then
      printf '\n        ]\n      }\n'
    else
      printf '\n'
    fi
    printf '    ]'
  done
  printf '\n  }\n'
}

rnex_sdk_sync_provider_hooks() {
  _sph_ws="${1:-${RNEX_ROOT:-${NEXUS_DIR:-$PWD}}}"
  _sph_provider="$2"

  _sph_events=""
  if command -v rnex_yaml_get_plugin_hook_events >/dev/null 2>&1; then
    _sph_events="$(rnex_yaml_get_plugin_hook_events "$_sph_ws" "$_sph_provider" 2>/dev/null || true)"
  elif command -v yaml_list_plugin_hooks >/dev/null 2>&1; then
    _sph_events="$(yaml_list_plugin_hooks "$_sph_provider" 2>/dev/null || true)"
  fi

  mkdir -p "$_sph_ws/.rnex/tmp"
  _sph_tmp_dir="$(mktemp -d "$_sph_ws/.rnex/tmp/sdk_hooks_${_sph_provider}.XXXXXX")"

  _sph_total_cmds=0
  _sph_target_events=""

  for _sph_raw_ev in $_sph_events; do
    [ -n "$_sph_raw_ev" ] || continue
    _sph_mapped_ev="$(rnex_sdk_map_hook_event "$_sph_provider" "$_sph_raw_ev")"
    case "$_sph_mapped_ev" in ''|*[!a-zA-Z0-9_.-]*|.|..|*..*|-*) continue ;; esac

    _sph_cmds=""
    if command -v rnex_yaml_get_plugin_hook_commands >/dev/null 2>&1; then
      _sph_cmds="$(rnex_yaml_get_plugin_hook_commands "$_sph_ws" "$_sph_provider" "$_sph_raw_ev" 2>/dev/null || true)"
    elif command -v yaml_get_plugin_hook_commands >/dev/null 2>&1; then
      _sph_cmds="$(yaml_get_plugin_hook_commands "$_sph_provider" "$_sph_raw_ev" 2>/dev/null || true)"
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

  if [ "$_sph_total_cmds" -eq 0 ]; then
    rm -rf "${_sph_tmp_dir:?}"
    rnex_sdk_clean_provider_hooks "$_sph_ws" "$_sph_provider"
    return 0
  fi

  _sph_hfile="$(_sdk_get_provider_manifest_field "$_sph_ws" "$_sph_provider" "hooks_file")"
  _sph_mode="$(_sdk_get_provider_manifest_field "$_sph_ws" "$_sph_provider" "hooks_mode")"
  _sph_style="$(_sdk_get_provider_manifest_field "$_sph_ws" "$_sph_provider" "hooks_style")"
  _sph_ver="$(_sdk_get_provider_manifest_field "$_sph_ws" "$_sph_provider" "hooks_version")"
  [ -n "$_sph_hfile" ] && [ -n "$_sph_style" ] || { rm -rf "${_sph_tmp_dir:?}"; return 0; }
  if ! rnex_sdk_validate_rel_path "$_sph_ws" "$_sph_hfile"; then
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
    mkdir -p "${_sph_target_file%/*}" || _sph_rc=1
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
      if rnex_sdk_atomic_write "$_sph_target_file" "$_sph_tmp_out"; then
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
