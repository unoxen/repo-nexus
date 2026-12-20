#!/bin/sh
# shellcheck shell=sh
# ============================================================================
# lib/plugins.sh — Plugin Engine (discovery, metadata, and scoped synchronization)
# ============================================================================

# ============================================================================
# plugin_resolve_dir
#
# Summary:
#   Resolve the directory for a given plugin name according to the resolution
#   priority order:
#     1. Explicit per-plugin path override (`plugins.<name>.path` in
#        .local.rnex.yaml > rnex.yaml). Normalizes trailing `/plugin.yaml`
#        to its parent directory.
#     2. Built-in embedded plugin in `$RNEX_PLUGINS_DIR/<name>`.
#     3. Standard candidate plugin directory search.
#
# Arguments:
#   $1 - Plugin name (e.g. "copilot", "claude", "custom-plugin")
#
# Returns:
#   Outputs the resolved directory path to stdout; returns 0 on success,
#   or 1 if the plugin directory cannot be resolved.
#
# Purity:
#   @pure (stateless filesystem inspection based on configuration)
# ============================================================================
# Return 0 if the resolved plugin directory belongs to a built-in embedded plugin
# (shipped with the rnex CLI rather than a repo-committed or external plugin).
# Shared POSIX awk scalar cleaner: strips unquoted trailing # comments and unquotes outer '...' or "..." without corrupting # inside quotes or apostrophes inside double quotes.
_PLUGIN_AWK_SCALAR_FN='
function _rnex_clean_scalar(s,   i, ch, q, out, n, body, j, c2, res) {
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

_plugin_is_builtin() {
  _pib_name="${1:-}"
  _pib_dir="${2:-}"
  [ -n "$_pib_name" ] && [ -n "$_pib_dir" ] || return 1
  rnex_validate_safe_identifier "$_pib_name" || return 1

  _pib_res="$(cd -P -- "$_pib_dir" 2>/dev/null && pwd -P)" || return 1
  case "$_pib_res" in
    */.rnex|*/.rnex/*) return 1 ;;
  esac
  _pib_sdir=""
  if [ -n "${SCRIPT_LOCATION:-}" ]; then
    _pib_sdir="$(dirname -- "$SCRIPT_LOCATION")"
  fi

  for _pib_root in \
    "${RNEX_PLUGINS_DIR:-}" \
    "${SCRIPT_LOCATION:+$SCRIPT_LOCATION/plugins}" \
    "${_pib_sdir:+$_pib_sdir/plugins}"; do
    [ -n "$_pib_root" ] && [ -d "$_pib_root/$_pib_name" ] && [ -f "$_pib_root/$_pib_name/plugin.yaml" ] || continue
    _pib_cand="$(cd -P -- "$_pib_root/$_pib_name" 2>/dev/null && pwd -P)" || continue
    if [ "$_pib_res" = "$_pib_cand" ]; then
      return 0
    fi
  done
  return 1
}

plugin_resolve_dir() {
  _prd_name="$1"
  [ -n "$_prd_name" ] || return 1

  # OWASP A03 / Path Traversal Guard: plugin name must strictly match allowlist
  case "$_prd_name" in
    *[!a-zA-Z0-9._-]*|"") return 1 ;;
    .|..) return 1 ;;
  esac

  _ws_root="${NEXUS_DIR:-${RNEX_ROOT:-.}}"

  # Priority 1: Explicit per-plugin path override (.local.rnex.yaml > rnex.yaml)
  # Team rnex.yaml paths are strictly confined to the workspace root; local machine
  # overrides in .local.rnex.yaml are trusted as explicit operator config.
  if command -v _yaml_plugin_get_from_file >/dev/null 2>&1; then
    _yaml_resolve_files 2>/dev/null || true
    _prd_local="${NEXUS_LOCAL_CONFIG:-${_wly:-$_ws_root/${RNEX_LOCAL_CONFIG_FILE:-.local.rnex.yaml}}}"
    _prd_main="${NEXUS_CONFIG:-${_wy:-$_ws_root/${RNEX_CONFIG_FILE:-rnex.yaml}}}"
    _prd_path=""
    _prd_from_local=0
    if [ -f "$_prd_local" ]; then
      _prd_path="$(_yaml_plugin_get_from_file "$_prd_local" "$_prd_name" "path" 2>/dev/null || true)"
      [ -n "$_prd_path" ] && _prd_from_local=1
    fi
    if [ -z "$_prd_path" ] && [ -f "$_prd_main" ]; then
      _prd_path="$(_yaml_plugin_get_from_file "$_prd_main" "$_prd_name" "path" 2>/dev/null || true)"
    fi
    if [ -n "$_prd_path" ]; then
      # Normalize trailing /plugin.yaml to parent directory
      case "$_prd_path" in
        */plugin.yaml) _prd_path="${_prd_path%/plugin.yaml}" ;;
        plugin.yaml)   _prd_path="." ;;
      esac
      # Strip trailing slashes
      _prd_path="$(strip_trailing_slashes "$_prd_path")"
      # If relative path, prefix with workspace root if needed
      case "$_prd_path" in
        /*) _prd_full="$_prd_path" ;;
        *)
          if [ -n "$_ws_root" ] && [ "$_ws_root" != "." ]; then
            _prd_full="$_ws_root/${_prd_path#./}"
          else
            _prd_full="$_prd_path"
          fi
          ;;
      esac
      _prd_resolved="$(resolve_path "$_prd_full" 2>/dev/null || true)"
      if [ "$_prd_from_local" -eq 0 ] && command -v validate_repo_target_path >/dev/null 2>&1; then
        if ! validate_repo_target_path "$_prd_full" "$_ws_root" 0; then
          log_err "Plugin '$_prd_name' declares path outside workspace in team config: $_prd_path"
          return 1
        fi
      fi
      if [ -n "$_prd_resolved" ] && [ -d "$_prd_resolved" ] && [ -f "$_prd_resolved/plugin.yaml" ]; then
        printf '%s' "$_prd_resolved"
        return 0
      fi
      return 1
    fi
  elif command -v yaml_get_plugin_config >/dev/null 2>&1; then
    _prd_path="$(yaml_get_plugin_config "$_prd_name" "path" 2>/dev/null || true)"
    if [ -n "$_prd_path" ]; then
      case "$_prd_path" in
        */plugin.yaml) _prd_path="${_prd_path%/plugin.yaml}" ;;
        plugin.yaml)   _prd_path="." ;;
      esac
      _prd_path="$(strip_trailing_slashes "$_prd_path")"
      case "$_prd_path" in
        /*) _prd_full="$_prd_path" ;;
        *)
          if [ -n "$_ws_root" ] && [ "$_ws_root" != "." ]; then
            _prd_full="$_ws_root/${_prd_path#./}"
          else
            _prd_full="$_prd_path"
          fi
          ;;
      esac
      _prd_resolved="$(resolve_path "$_prd_full" 2>/dev/null || true)"
      if [ -n "$_prd_resolved" ] && [ -d "$_prd_resolved" ] && [ -f "$_prd_resolved/plugin.yaml" ]; then
        printf '%s' "$_prd_resolved"
        return 0
      fi
    fi
  fi

  # Priority 2: Built-in embedded plugin in $RNEX_PLUGINS_DIR/<plugin_name>
  if [ -n "${RNEX_PLUGINS_DIR:-}" ] && [ -d "$RNEX_PLUGINS_DIR/$_prd_name" ] && [ -f "$RNEX_PLUGINS_DIR/$_prd_name/plugin.yaml" ]; then
    resolve_path "$RNEX_PLUGINS_DIR/$_prd_name" 2>/dev/null || printf '%s' "$RNEX_PLUGINS_DIR/$_prd_name"
    return 0
  fi

  # Priority 3: Candidate plugin locations fallback (installed CLI dirs before workspace dirs)
  _sdir="$(dirname "$SCRIPT_LOCATION")"
  for _cand in \
    "$SCRIPT_LOCATION/plugins/$_prd_name" \
    "$_sdir/plugins/$_prd_name" \
    "${RNEX_PLUGINS_DIR:+$RNEX_PLUGINS_DIR/$_prd_name}" \
    "${PLUGINS_DIR:+$PLUGINS_DIR/$_prd_name}" \
    "${RNEX_ROOT:+$RNEX_ROOT/plugins/$_prd_name}" \
    "${NEXUS_DIR:+$NEXUS_DIR/plugins/$_prd_name}" \
    "${NEXUS_DIR:+$NEXUS_DIR/.rnex/plugins/$_prd_name}"; do
    [ -n "$_cand" ] || continue
    if [ -f "$_cand/plugin.yaml" ]; then
      resolve_path "$_cand" 2>/dev/null || printf '%s' "$_cand"
      return 0
    fi
  done

  return 1
}

# Search all candidate plugin directories and locate a plugin by name containing plugin.yaml.
find_plugin_dir() {
  plugin_resolve_dir "$1"
}

# ==============================================================================
# rnex_plugins_list_ordered_active
#
# Summary:
#   Returns the deterministic sequence of active (enabled) plugin names
#   strictly ordered by their declaration position in the merged workspace
#   configuration (rnex.yaml declaration order, followed by any local-only
#   additions in .local.rnex.yaml). Plugins marked with enabled: false (or
#   falsy equivalents) in .local.rnex.yaml or rnex.yaml are filtered out.
#   Each plugin name is strictly validated against a POSIX safe identifier
#   allowlist to prevent path-traversal attacks (OWASP A03).
#
# Architectural Layer:
#   Plugin Discovery & Query Engine
#
# Design Pattern:
#   Information Expert (GRASP)
#
# Arguments:
#   $1 - (Optional) Workspace root directory path (defaults to ambient NEXUS_DIR)
#
# Returns:
#   Outputs active plugin names to stdout, one per line. Exit code 0.
#
# Security:
#   OWASP A03 (Injection / Path Traversal): Enforces POSIX allowlist ^[a-zA-Z0-9._-]+$
#   and explicitly rejects navigation tokens ('.', '..').
#
# Purity:
#   @pure (stateless query of resolved configuration files)
# ==============================================================================
rnex_plugins_list_ordered_active() {
  _rplo_ws="${1:-}"
  _rplo_old_nd="${NEXUS_DIR:-}"
  _rplo_old_wy="${WORKSPACE_YAML:-}"
  _rplo_old_wly="${WORKSPACE_LOCAL_YAML:-}"

  # Set scoped configuration variables if explicit workspace root is passed
  if [ -n "$_rplo_ws" ]; then
    NEXUS_DIR="$_rplo_ws"
    WORKSPACE_YAML="$_rplo_ws/${RNEX_CONFIG_FILE:-rnex.yaml}"
    WORKSPACE_LOCAL_YAML="$_rplo_ws/${RNEX_LOCAL_CONFIG_FILE:-.local.rnex.yaml}"
  fi

  if command -v yaml_list_plugins >/dev/null 2>&1; then
    yaml_list_plugins 2>/dev/null | while IFS= read -r _rplo_p || [ -n "$_rplo_p" ]; do
      [ -n "$_rplo_p" ] || continue

      # OWASP A03 / Path Traversal Guard: plugin name must strictly match ^[a-zA-Z0-9._-]+$
      case "$_rplo_p" in
        *[!a-zA-Z0-9._-]*|"")
          continue
          ;;
        .|..)
          continue
          ;;
      esac

      # Filter out plugins that are disabled in merged configuration (.local.rnex.yaml > rnex.yaml)
      if command -v yaml_plugin_enabled >/dev/null 2>&1; then
        yaml_plugin_enabled "$_rplo_p" 2>/dev/null || continue
      fi

      printf '%s\n' "$_rplo_p"
    done
  fi

  # Restore ambient configuration variables if overridden
  if [ -n "$_rplo_ws" ]; then
    NEXUS_DIR="$_rplo_old_nd"
    WORKSPACE_YAML="$_rplo_old_wy"
    WORKSPACE_LOCAL_YAML="$_rplo_old_wly"
  fi
}

# ============================================================================
# plugin_list_available
#
# Summary:
#   Discovers and lists all unique available plugin directories according to
#   the resolution hierarchy:
#     1. Path-mapped external plugins declared via `plugins.<name>.path` in
#        .local.rnex.yaml or rnex.yaml.
#     2. Built-in embedded plugins shipped with rnex ($RNEX_PLUGINS_DIR/*).
#
# Arguments:
#   None
#
# Returns:
#   Outputs resolved directory paths, one per line.
#
# Purity:
#   @pure (stateless filesystem and configuration inspection)
# ============================================================================
plugin_list_available() {
  _pla_seen=""

  # 1. Path-mapped plugins explicitly configured in YAML (.local.rnex.yaml > rnex.yaml)
  if command -v yaml_list_plugins >/dev/null 2>&1; then
    _pla_tmp="$(rnex_mktemp_in "${TMPDIR:-/tmp}" ".rnex_pla" 2>/dev/null || mktemp)"
    yaml_list_plugins > "$_pla_tmp" 2>/dev/null || true
    while IFS= read -r _pname || [ -n "$_pname" ]; do
      [ -n "$_pname" ] || continue
      _pdir="$(plugin_resolve_dir "$_pname" 2>/dev/null || true)"
      if [ -n "$_pdir" ] && [ -f "$_pdir/plugin.yaml" ]; then
        case " $_pla_seen " in
          *" $_pname "*) ;;
          *)
            _pla_seen="$_pla_seen $_pname"
            printf '%s\n' "$_pdir"
            ;;
        esac
      fi
    done < "$_pla_tmp"
    rm -f "$_pla_tmp"
  fi

  # 2. Built-in embedded plugins ($RNEX_PLUGINS_DIR/*) and standard candidates
  for _parent in \
    "${RNEX_PLUGINS_DIR:-}" \
    "${PLUGINS_DIR:-}" \
    "${RNEX_ROOT:-}/plugins" \
    "$SCRIPT_LOCATION/plugins" \
    "$(dirname "$SCRIPT_LOCATION")/plugins" \
    "$NEXUS_DIR/plugins"; do
    [ -n "$_parent" ] || continue
    if [ -d "$_parent" ]; then
      for _sub in "$_parent"/*; do
        if [ -d "$_sub" ] && [ -f "$_sub/plugin.yaml" ]; then
          _pname="$(plugin_get_field "$_sub" "name" 2>/dev/null || true)"
          [ -n "$_pname" ] || _pname="$(basename "$_sub")"
          case " $_pla_seen " in
            *" $_pname "*) ;;
            *)
              _pla_seen="$_pla_seen $_pname"
              printf '%s\n' "$_sub"
              ;;
          esac
        fi
      done
    fi
  done
}

# Scan and list all unique plugin directories across workspace and built-in plugin locations.
list_all_available_plugin_dirs() {
  plugin_list_available
}

# Extract a top-level scalar field (e.g. name, version, description) from plugin.yaml.
# Strips inline comments, surrounding whitespace, and enclosing single/double quotes.
plugin_get_field() {
  _pdir="$1"; _fld="$2"
  [ -f "$_pdir/plugin.yaml" ] || return 1
  if command -v _yaml_top_level_from_file >/dev/null 2>&1; then
    _yaml_top_level_from_file "$_pdir/plugin.yaml" "$_fld"
    return 0
  fi
  awk -v fld="$_fld" "$_PLUGIN_AWK_SCALAR_FN"'
    $0 ~ ("^" fld ":[ \t]*") {
      line = $0
      sub("^" fld ":[ \t]*", "", line)
      print _rnex_clean_scalar(line)
      exit
    }
  ' "$_pdir/plugin.yaml"
}

# ============================================================================
# plugin_get_version
#
# Summary:
#   Retrieve the effective version of a plugin. Built-in embedded plugins
#   located in $RNEX_PLUGINS_DIR/<name> have version parity with rnex and
#   always report $RNEX_VERSION. External or custom plugins report the
#   'version' field from their plugin.yaml, defaulting to 'custom' if unset.
#
# Arguments:
#   $1 - Plugin name (e.g. "copilot", "claude")
#   $2 - (Optional) Pre-resolved directory path of the plugin
#
# Returns:
#   Outputs the version string to stdout.
#
# Purity:
#   @pure (stateless inspection of plugin metadata, no side effects)
# ============================================================================
plugin_get_version() {
  _pgv_name="$1"
  _pgv_dir="${2:-}"
  [ -n "$_pgv_name" ] || return 1

  # If directory was not provided, attempt resolution
  if [ -z "$_pgv_dir" ]; then
    _pgv_dir="$(plugin_resolve_dir "$_pgv_name" 2>/dev/null || true)"
  fi

  # Resolve canonical path for the built-in plugin directory
  _tk_plugin_dir=""
  if [ -n "$RNEX_PLUGINS_DIR" ] && [ -d "$RNEX_PLUGINS_DIR/$_pgv_name" ]; then
    _tk_plugin_dir="$(resolve_path "$RNEX_PLUGINS_DIR/$_pgv_name" 2>/dev/null || true)"
  fi

  # Resolve canonical path for the candidate plugin directory
  _res_plugin_dir=""
  if [ -n "$_pgv_dir" ]; then
    _res_plugin_dir="$(resolve_path "$_pgv_dir" 2>/dev/null || true)"
  fi

  # Case 1: The resolved directory directly matches the built-in plugin
  if [ -n "$_tk_plugin_dir" ] && [ -n "$_res_plugin_dir" ] && [ "$_tk_plugin_dir" = "$_res_plugin_dir" ]; then
    printf '%s' "${RNEX_VERSION:-0.10.4}"
    return 0
  fi

  # Case 2: The directory is a scoped copy inside .rnex/plugins/<name>
  # originating from a built-in embedded plugin
  case "$_res_plugin_dir" in
    */.rnex/plugins/$_pgv_name)
      if [ -n "$_tk_plugin_dir" ] && [ -d "$_tk_plugin_dir" ]; then
        printf '%s' "${RNEX_VERSION:-0.10.4}"
        return 0
      fi
      ;;
  esac

  # Case 3: External or custom plugin — extract version from plugin.yaml
  _ver=""
  if [ -n "$_pgv_dir" ] && [ -f "$_pgv_dir/plugin.yaml" ]; then
    _ver="$(plugin_get_field "$_pgv_dir" "version" 2>/dev/null || true)"
  fi

  if [ -n "$_ver" ]; then
    printf '%s' "$_ver"
  else
    printf 'custom'
  fi
}

# Resolve target user skill directory for a provider plugin from plugin.yaml.
plugin_get_skill_dir() {
  _pgs_name="$1"
  _pgs_pdir="${2:-}"
  [ -n "$_pgs_pdir" ] || _pgs_pdir="$(plugin_resolve_dir "$_pgs_name" 2>/dev/null || true)"
  _pgs_dir=""
  if [ -n "$_pgs_pdir" ]; then
    _pgs_dir="$(plugin_get_field "$_pgs_pdir" "skill_dir" 2>/dev/null || true)"
  fi
  printf '%s' "$_pgs_dir"
}

# Parse declared template source-to-destination mappings from plugin.yaml.
plugin_list_templates() {
  _pdir="$1"
  [ -f "$_pdir/plugin.yaml" ] || return 0
  awk "$_PLUGIN_AWK_SCALAR_FN"'
    /^templates:/ { t=1; next }
    t && /^[^ #]/ { exit }
    t && /^[ ]*-[ ]*/ {
      sub(/^[ ]*-[ ]*/, "");
      val = _rnex_clean_scalar($0)
      if (length(val) > 0) print val
    }
  ' "$_pdir/plugin.yaml"
}

# Escape \, &, and | characters in a string for safe use as a POSIX sed replacement.
#
# @param $1 raw_value Unescaped replacement value.
# @returns Escaped string on stdout.
# @pure
_sed_escape_replacement() {
  printf '%s' "$1" | sed -e 's/[\\&|]/\\&/g'
}

# Extract direct scalar configuration key names declared under config_defaults: in
# a plugin manifest, skipping structured sequence/map keys (sources, hooks).
#
# @param $1 manifest_file Path to plugin.yaml.
# @returns Newline-separated key names on stdout.
# @pure
_plugin_config_default_keys() {
  _pcdk_file="$1"
  [ -f "$_pcdk_file" ] || return 0
  awk '
    /^config_defaults:[ ]*(#.*)?$/ { in_c=1; def_indent=-1; next }
    in_c && /^[^ #]/ { exit }
    in_c && /^[ ]*(#|$)/ { next }
    in_c {
      match($0, /^[ ]*/)
      ind = RLENGTH
      if (def_indent == -1) def_indent = ind
      if (ind == def_indent && $0 ~ /^[ ]*[a-zA-Z0-9_.-]+:[ ]*/) {
        k = $0
        sub(/^[ ]*/, "", k)
        sub(/:.*/, "", k)
        if (k != "sources" && k != "exclude" && k != "hooks") print k
      }
    }
  ' "$_pcdk_file"
}

# Resolve a single scalar plugin configuration value, preferring workspace YAML
# overrides (.local.rnex.yaml > rnex.yaml) and falling back to plugin.yaml defaults.
# Normalizes *_dir / dir values as clean relative paths.
#
# @param $1 plugin_name Target plugin name.
# @param $2 plugin_dir  Resolved plugin directory.
# @param $3 key_name    Configuration key name.
# @returns Resolved string value on stdout.
# @pure
_plugin_resolve_scalar_value() {
  _prsv_p="$1"; _prsv_pd="$2"; _prsv_k="$3"
  _prsv_v="$(yaml_plugin_get "$_prsv_p" "$_prsv_k" 2>/dev/null || true)"
  if [ -z "$_prsv_v" ] && [ -f "$_prsv_pd/plugin.yaml" ]; then
    _prsv_v="$(awk -v k="$_prsv_k" "$_PLUGIN_AWK_SCALAR_FN"'
      /^config_defaults:[ ]*(#.*)?$/ { in_c=1; next }
      in_c && /^[^ #]/ { exit }
      in_c && $0 ~ ("^[ ]*" k ":") {
        sub("^[ ]*" k ":[ ]*", "")
        print _rnex_clean_scalar($0)
        exit
      }
    ' "$_prsv_pd/plugin.yaml")"
  fi
  case "$_prsv_k" in
    *Dir|*_dir|dir) _prsv_v="$(normalize_rel_path "$_prsv_v")" ;;
  esac
  printf '%s' "$_prsv_v"
}

# Substitute configurable placeholders declared in plugin.yaml config_defaults
# and core workspace metadata ({reposDir}, {plugin_dir}) in template paths.
#
# @param $1 plugin_name Target plugin name.
# @param $2 plugin_dir  Resolved plugin directory.
# @param $3 input_str   Path or string containing {placeholder} tokens.
# @returns Resolved relative path string on stdout.
# @pure
plugin_resolve_placeholders() {
  _p="$1"; _pd="$2"; _str="$3"
  _res="$(printf '%s' "$_str" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' | tr -d "'\"")"

  if [ -f "$_pd/plugin.yaml" ]; then
    for _k in $(_plugin_config_default_keys "$_pd/plugin.yaml"); do
      _v="$(_plugin_resolve_scalar_value "$_p" "$_pd" "$_k")"
      if [ -n "$_v" ]; then
        _v_esc="$(_sed_escape_replacement "$_v")"
        _res="$(printf '%s' "$_res" | sed -e "s|{$_k}|$_v_esc|g")"
      fi
    done
  fi

  _rdir_v="$(normalize_rel_path "$(_plugin_repos_rel_dir)")"
  if [ -n "$_rdir_v" ]; then
    _rdir_esc="$(_sed_escape_replacement "$_rdir_v")"
    _res="$(printf '%s' "$_res" | sed -e "s|{reposDir}|$_rdir_esc|g")"
  fi
  _pdir_esc="$(_sed_escape_replacement ".rnex/plugins/$_p")"
  _res="$(printf '%s' "$_res" | sed -e "s|{plugin_dir}|$_pdir_esc|g")"

  _res="$(printf '%s' "$_res" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' | tr -d "'\"" | sed -e 's#^\./##')"

  printf '%s' "$_res"
}

# Instantiate a Markdown template or AI asset file by resolving all workspace,
# manifest, and plugin config placeholders into concrete values.
# Fast-paths to raw copy when the source file contains no {placeholder} tokens.
#
# @param $1 plugin_name Target plugin name.
# @param $2 plugin_dir  Resolved source plugin directory.
# @param $3 src_file    Source file path.
# @param $4 dest_file   Destination file path.
# @returns 0 on success.
# @sideEffects Writes instantiated file to $4.
plugin_instantiate_template() {
  _p="$1"; _pd="$2"; _src="$3"; _dest="$4"

  # Fast path: avoid spawning awk/sed when source file has no {placeholder} tokens
  if ! grep -qE '\{[a-zA-Z0-9_-]+\}' "$_src" 2>/dev/null; then
    _dest_dir="$(dirname -- "$_dest")"
    _tmp_inst="$(rnex_mktemp_in "$_dest_dir" ".rnex_tpl" 2>/dev/null || mktemp "${_dest}.tmp.XXXXXX" 2>/dev/null || mktemp)" || return 1
    _fp_rc=0
    if cp "$_src" "$_tmp_inst"; then
      if command -v rnex_atomic_write_file >/dev/null 2>&1; then
        rnex_atomic_write_file "$_dest" "$_tmp_inst" || _fp_rc=$?
      else
        mv -f "$_tmp_inst" "$_dest" || _fp_rc=$?
      fi
    else
      _fp_rc=1
    fi
    rm -f "$_tmp_inst" 2>/dev/null || true
    return $_fp_rc
  fi

  # Core workspace & plugin metadata placeholders (sed-escaped)
  _r_val="$(normalize_rel_path "$(_plugin_repos_rel_dir)")"
  _r_val="$(_sed_escape_replacement "$_r_val")"

  _sd_val="$(normalize_rel_path "$(plugin_get_skill_dir "$_p" 2>/dev/null || true)")"
  _sd_val="$(_sed_escape_replacement "$_sd_val")"

  _if_val=""
  [ -f "$_pd/plugin.yaml" ] && _if_val="$(normalize_rel_path "$(plugin_get_field "$_pd" "instruction_file" 2>/dev/null || true)")"
  _if_val="$(_sed_escape_replacement "$_if_val")"

  _pdir_val="$(_sed_escape_replacement ".rnex/plugins/$_p")"

  # {sources}: human-readable list of resolved intake sources (or "(none configured)")
  _s_val="$(plugin_sources_display "$_p" 2>/dev/null || true)"
  [ -n "$_s_val" ] || _s_val="(none configured)"
  _s_val="$(_sed_escape_replacement "$_s_val")"

  # {today}: current UTC date (ISO-8601, YYYY-MM-DD)
  _t_val="$(date -u +%Y-%m-%d 2>/dev/null || date +%Y-%m-%d 2>/dev/null || date +%F 2>/dev/null || echo "2026-10-15")"

  # Compile all placeholder substitutions into a single sed script for one-pass execution
  _dest_dir="$(dirname "$_dest")"
  _sed_scr="$(rnex_mktemp_in "${TMPDIR:-/tmp}" ".rnex_sed" 2>/dev/null || mktemp)" || return 1
  _tmp_inst="$(rnex_mktemp_in "$_dest_dir" ".rnex_tpl" 2>/dev/null || mktemp "${_dest}.tmp.XXXXXX" 2>/dev/null || mktemp)" || { rm -f "$_sed_scr"; return 1; }
  if [ -f "$_pd/plugin.yaml" ]; then
    for _k in $(_plugin_config_default_keys "$_pd/plugin.yaml"); do
      _v="$(_plugin_resolve_scalar_value "$_p" "$_pd" "$_k")"
      if [ -n "$_v" ]; then
        _v_esc="$(_sed_escape_replacement "$_v")"
        printf 's|{%s}|%s|g\n' "$_k" "$_v_esc" >> "$_sed_scr"
      fi
    done
  fi
  {
    printf 's|{reposDir}|%s|g\n' "$_r_val"
    printf 's|{skill_dir}|%s|g\n' "$_sd_val"
    printf 's|{instruction_file}|%s|g\n' "$_if_val"
    printf 's|{plugin_dir}|%s|g\n' "$_pdir_val"
    printf 's|{sources}|%s|g\n' "$_s_val"
    printf 's|{today}|%s|g\n' "$_t_val"
  } >> "$_sed_scr"

  _inst_rc=0
  if sed -f "$_sed_scr" "$_src" > "$_tmp_inst"; then
    if command -v rnex_atomic_write_file >/dev/null 2>&1; then
      rnex_atomic_write_file "$_dest" "$_tmp_inst" || _inst_rc=$?
    else
      mv -f "$_tmp_inst" "$_dest" || _inst_rc=$?
    fi
  else
    _inst_rc=1
  fi
  rm -f "$_sed_scr" "$_tmp_inst"
  return $_inst_rc
}

# Deterministically sync plugin asset directories and manifest files into destination.
# Compiles AI-facing Markdown files via plugin_instantiate_template so runtime agent
# artifacts under .rnex/plugins/<name>/ contain concrete workspace paths without placeholders.
#
# @param $1 src_dir     Resolved plugin source directory.
# @param $2 dest_dir    Target scoped directory (.rnex/plugins/<name>).
# @param $3 plugin_name Optional explicit plugin name (defaults to basename of dest_dir).
# @sideEffects Reconciles destination tree and projected files.
sync_plugin_bundle() {
  _spb_src="$1"; _spb_dest="$2"; _spb_pname="${3:-$(basename "$2")}"
  [ -n "$_spb_src" ] && [ -n "$_spb_dest" ] || return 0
  [ "$_spb_src" != "$_spb_dest" ] || return 0

  mkdir -p "$_spb_dest"
  for _sub in rules workflows instructions skills agents templates hooks commands lib bin; do
    if [ -d "$_spb_src/$_sub" ]; then
      rm -rf "${_spb_dest:?}/$_sub"
      mkdir -p "$_spb_dest/$_sub"
      if [ -n "$(find "$_spb_src/$_sub" ! -path "$_spb_src/$_sub" 2>/dev/null | head -n 1)" ]; then
        cp -R "$_spb_src/$_sub"/. "$_spb_dest/$_sub"/ || return 1
      fi
      if [ "$_sub" = "hooks" ] || [ "$_sub" = "commands" ] || [ "$_sub" = "bin" ]; then
        chmod +x "$_spb_dest/$_sub"/* 2>/dev/null || true
      elif [ "$_sub" = "rules" ] || [ "$_sub" = "workflows" ] || [ "$_sub" = "instructions" ] || [ "$_sub" = "skills" ] || [ "$_sub" = "agents" ]; then
        find "$_spb_src/$_sub" -type f -name '*.md' 2>/dev/null | while IFS= read -r _spb_md; do
          _spb_rel="${_spb_md#"$_spb_src"/}"
          plugin_instantiate_template "$_spb_pname" "$_spb_src" "$_spb_md" "$_spb_dest/$_spb_rel"
        done
      fi
    else
      rm -rf "${_spb_dest:?}/$_sub"
    fi
  done
  _spb_ai_fn="${RNEX_PLUGIN_AI_FILENAME:-ai-instructions.md}"
  for _meta in plugin.yaml plugin.sh instructions.md README.md "$_spb_ai_fn"; do
    if [ -f "$_spb_src/$_meta" ]; then
      case "$_meta" in
        instructions.md|"$_spb_ai_fn")
          plugin_instantiate_template "$_spb_pname" "$_spb_src" "$_spb_src/$_meta" "$_spb_dest/$_meta"
          ;;
        plugin.sh)
          cp "$_spb_src/$_meta" "$_spb_dest/$_meta"
          chmod +x "$_spb_dest/$_meta" 2>/dev/null || true
          ;;
        *)
          cp "$_spb_src/$_meta" "$_spb_dest/$_meta"
          ;;
      esac
    elif [ "$_meta" = "$_spb_ai_fn" ]; then
      # Prune stale projected ai-instructions.md if removed from source plugin
      rm -f "${_spb_dest:?}/$_meta" 2>/dev/null || true
    fi
  done
}

# Sync plugins into scoped directories: .rnex/plugins/<plugin-name>/
sync_plugins() {
  # 1. Prune plugins that are disabled or no longer enabled in config
  if [ -d "$NEXUS_DIR/.rnex/plugins" ]; then
    for _existing in "$NEXUS_DIR/.rnex/plugins"/*; do
      [ -d "$_existing" ] || continue
      _pname="$(basename "$_existing")"
      case "$_pname" in
        *[!a-zA-Z0-9._-]*|""|.|..) continue ;;
      esac
      if ! yaml_plugin_enabled "$_pname"; then
        if [ "${_RNEX_DISABLE_HOOK_RAN:-}" != "$_pname" ]; then
          RNEX_PLUGIN_NAME="$_pname" run_plugin_hook "$_pname" "before_plugin_disable"
        fi
        clean_plugin_user_skills "$_existing"
        rm -rf "${_existing:?}"
        log_ok "Removed disabled plugin scope: .rnex/plugins/$_pname"
      fi
    done
    rmdir "$NEXUS_DIR/.rnex/plugins" 2>/dev/null || true
  fi

  # Run cleanup hook for configured-but-disabled (including aliased) and unconfigured disabled plugins
  _sp_cleaned_keys=""
  if command -v yaml_list_plugins >/dev/null 2>&1; then
    _sp_y_tmp="$(rnex_mktemp_in "${TMPDIR:-/tmp}" ".rnex_spy" 2>/dev/null || mktemp)"
    yaml_list_plugins > "$_sp_y_tmp" 2>/dev/null || true
    while IFS= read -r _pname || [ -n "$_pname" ]; do
      case "$_pname" in
        *[!a-zA-Z0-9._-]*|""|.|..) continue ;;
      esac
      _sp_cleaned_keys="$_sp_cleaned_keys $_pname"
      if ! yaml_plugin_enabled "$_pname" 2>/dev/null; then
        [ "${_RNEX_DISABLE_HOOK_RAN:-}" = "$_pname" ] && continue
        _pdir="$(plugin_resolve_dir "$_pname" 2>/dev/null || true)"
        _p_out=""
        [ -n "$_pdir" ] && _p_out="$(plugin_get_field "$_pdir" "output_file" 2>/dev/null || true)"
        if [ -d "$NEXUS_DIR/.rnex/plugins/$_pname" ] || { [ -n "$_p_out" ] && [ -e "$NEXUS_DIR/$_p_out" ]; }; then
          RNEX_PLUGIN_NAME="$_pname" run_plugin_hook "$_pname" "before_plugin_disable"
        fi
      fi
    done < "$_sp_y_tmp"
    rm -f "$_sp_y_tmp"
  fi

  _sp_dirs_tmp="$(rnex_mktemp_in "${TMPDIR:-/tmp}" ".rnex_spd" 2>/dev/null || mktemp)"
  list_all_available_plugin_dirs > "$_sp_dirs_tmp" 2>/dev/null || true
  while IFS= read -r _pdir || [ -n "$_pdir" ]; do
    [ -n "$_pdir" ] && [ -d "$_pdir" ] || continue
    _pname="$(plugin_get_field "$_pdir" "name" 2>/dev/null || true)"
    [ -n "$_pname" ] || _pname="$(basename "$_pdir")"
    case "$_pname" in
      *[!a-zA-Z0-9._-]*|""|.|..) continue ;;
    esac
    case " $_sp_cleaned_keys " in
      *" $_pname "*) continue ;;
    esac
    _sp_cleaned_keys="$_sp_cleaned_keys $_pname"
    if ! yaml_plugin_enabled "$_pname" 2>/dev/null; then
      if [ "${_RNEX_DISABLE_HOOK_RAN:-}" = "$_pname" ]; then
        continue
      fi
      _p_out="$(plugin_get_field "$_pdir" "output_file" 2>/dev/null || true)"
      if [ -d "$NEXUS_DIR/.rnex/plugins/$_pname" ] || { [ -n "$_p_out" ] && [ -e "$NEXUS_DIR/$_p_out" ]; }; then
        RNEX_PLUGIN_NAME="$_pname" run_plugin_hook "$_pname" "before_plugin_disable"
      fi
    fi
  done < "$_sp_dirs_tmp"
  rm -f "$_sp_dirs_tmp"

  # 2. Sync enabled plugins in deterministic declared configuration order
  rnex_plugins_list_ordered_active | while read -r _pname || [ -n "$_pname" ]; do
    [ -n "$_pname" ] || continue

    # OWASP A03 / Path Traversal Guard: plugin name must strictly match allowlist
    case "$_pname" in
      *[!a-zA-Z0-9._-]*|""|.|..) continue ;;
    esac

    _pdir="$(plugin_resolve_dir "$_pname" 2>/dev/null || true)"
    [ -n "$_pdir" ] || continue

    sync_plugin_bundle "$_pdir" "$NEXUS_DIR/.rnex/plugins/$_pname" "$_pname"

    # Provision explicit directory sources declared under plugins.<name>.sources (e.g. ./docs)
    _plugin_sdirs="$(plugin_source_dirs "$_pname" 2>/dev/null || true)"
    if [ -n "$_plugin_sdirs" ]; then
      while IFS= read -r _sdir || [ -n "$_sdir" ]; do
        [ -n "$_sdir" ] || continue
        _full_sdir="$NEXUS_DIR/$_sdir"
        if ! validate_repo_target_path "$_full_sdir" "$NEXUS_DIR" 0; then
          log_warn "Skipping unsafe plugin source directory outside workspace: $_sdir"
          continue
        fi
        if [ ! -d "$_full_sdir" ]; then
          mkdir -p "$_full_sdir"
          [ -f "$_full_sdir/.gitkeep" ] || touch "$_full_sdir/.gitkeep"
          log_ok "Created intake source directory: $_sdir"
        fi
      done <<EOF_PLUGIN_SDIRS
$_plugin_sdirs
EOF_PLUGIN_SDIRS
    fi

    # Initialize templates declared in plugin
    plugin_list_templates "$_pdir" | while read -r _item; do
      [ -n "$_item" ] || continue
      _s="${_item%%:*}"
      _d="${_item#*:}"
      _s="$(printf '%s' "$_s" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' | tr -d "'\"")"
      _d="$(printf '%s' "$_d" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' | tr -d "'\"")"

      _d="$(plugin_resolve_placeholders "$_pname" "$_pdir" "$_d")"

      # Defensive guard: never create directories or files if placeholder expansion failed or quotes leaked
      case "$_d" in
        *"{"*"}"*|*\"*|*\'*)
          log_warn "Skipping invalid template destination with unresolved placeholders: $_d"
          continue
          ;;
      esac

      _src_path="$_pdir/$_s"
      _dest_path="$NEXUS_DIR/$_d"

      # OWASP A03 containment: keep template source inside plugin dir and destination inside workspace
      if ! validate_repo_target_path "$_src_path" "$_pdir"; then
        log_warn "Skipping unsafe template source outside plugin directory: $_s"
        continue
      fi
      if ! validate_repo_target_path "$_dest_path" "$NEXUS_DIR"; then
        log_warn "Skipping unsafe template destination outside workspace: $_d"
        continue
      fi

      if [ -f "$_src_path" ] && [ ! -f "$_dest_path" ]; then
        mkdir -p "$(dirname "$_dest_path")"
        plugin_instantiate_template "$_pname" "$_pdir" "$_src_path" "$_dest_path"
        if [ -x "$_src_path" ]; then
          chmod +x "$_dest_path" 2>/dev/null || true
        fi
        log_ok "Initialized template: $_d"
      fi
    done
  done
}

# Validate all plugin entries declared in rnex.yaml and .local.rnex.yaml.
# Enforces name allowlisting (OWASP A03) and verifies every configured plugin
# resolves to a valid directory, emitting non-suppressible stderr errors when
# stale or nonexistent plugins (e.g. removed names) remain in config.
#
# @returns 0 if all configured plugins resolve; 1 if any unknown plugin is declared.
# @sideEffects Emits diagnostic errors via log_err (stderr).
validate_configured_plugins() {
  _vcp_rc=0
  _vcp_list="$(yaml_list_plugins 2>/dev/null || true)"
  [ -n "$_vcp_list" ] || return 0

  while IFS= read -r _vcp_name || [ -n "$_vcp_name" ]; do
    [ -n "$_vcp_name" ] || continue

    case "$_vcp_name" in
      *[!a-zA-Z0-9._-]*|""|.|..)
        log_err "Invalid plugin name '$_vcp_name' declared in configuration (disallowed characters or path traversal rejected)."
        _vcp_rc=1
        continue
        ;;
    esac

    _vcp_dir="$(plugin_resolve_dir "$_vcp_name" 2>/dev/null || true)"
    if [ -z "$_vcp_dir" ]; then
      log_err "Unknown plugin '$_vcp_name' declared in configuration: plugin does not exist in built-in plugins or via a valid 'path:'. Remove or update 'plugins.$_vcp_name'."
      _vcp_rc=1
      continue
    fi

    # Invoke optional plugin-defined Fail-Fast config validator contract (hooks/validate_config.sh)
    # Under RNEX_IGNORE_HOOKS=1, skip validators for non-builtin (untrusted/external) plugins.
    if command -v yaml_plugin_enabled >/dev/null 2>&1 && yaml_plugin_enabled "$_vcp_name" 2>/dev/null; then
      if [ "${RNEX_IGNORE_HOOKS:-0}" = "1" ] && ! _plugin_is_builtin "$_vcp_name" "$_vcp_dir"; then
        continue
      fi
      _vcp_ws="${NEXUS_DIR:-${RNEX_ROOT:-.}}"
      _vcp_validator=""
      if [ -f "$_vcp_dir/hooks/validate_config.sh" ]; then
        _vcp_validator="$_vcp_dir/hooks/validate_config.sh"
      fi
      if [ -n "$_vcp_validator" ]; then
        if ! env \
          RNEX_ROOT="$_vcp_ws" \
          NEXUS_DIR="$_vcp_ws" \
          RNEX_PLUGIN_DIR="$_vcp_ws/.rnex/plugins/$_vcp_name" \
          RNEX_PLUGINS_DIR="${RNEX_PLUGINS_DIR:-}" \
          RNEX_LIB_DIR="${RNEX_LIB_DIR:-}" \
          RNEX_IGNORE_HOOKS="${RNEX_IGNORE_HOOKS:-0}" \
          WORKSPACE_YAML="${WORKSPACE_YAML:-}" \
          WORKSPACE_LOCAL_YAML="${WORKSPACE_LOCAL_YAML:-}" \
          sh "$_vcp_validator"; then
          _vcp_rc=1
        fi
      fi
    fi
  done <<EOF_VCP
$_vcp_list
EOF_VCP
  return "$_vcp_rc"
}

# ----------------------------------------------------------------------------
# Plugin source resolution (directories + POSIX glob patterns)
# ----------------------------------------------------------------------------

# True if the argument contains a glob metacharacter (*, ?, [)
_src_has_glob() {
  case "$1" in
    *'*'*|*'?'*|*'['*) return 0 ;;
  esac
  return 1
}

# Workspace-relative member repositories directory (default: repos)
_plugin_repos_rel_dir() {
  if command -v yaml_get_repos_dir >/dev/null 2>&1; then
    yaml_get_repos_dir
  elif [ -n "${REPOS_DIR_REL:-}" ]; then
    printf '%s' "$REPOS_DIR_REL"
  elif [ -n "${REPOS_DIR:-}" ]; then
    _prd="${REPOS_DIR#"${NEXUS_DIR:-.}"/}"
    while [ "${_prd#./}" != "$_prd" ]; do _prd="${_prd#./}"; done
    printf '%s' "${_prd%/}"
  else
    printf 'repos'
  fi
}

# Normalize a source entry: trim whitespace/CR, strip leading ./ and trailing /
_src_normalize_entry() {
  _sne="$(printf '%s' "$1" | tr -d '\r' | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')"
  while [ "${_sne#./}" != "$_sne" ]; do _sne="${_sne#./}"; done
  [ "$_sne" = "." ] || _sne="${_sne%/}"
  printf '%s' "$_sne"
}

# True if a normalized entry names a file rather than a directory
# (glob pattern, existing regular file, or path whose basename carries a file extension)
_src_is_file_like() {
  _src_has_glob "$1" && return 0
  [ -d "${NEXUS_DIR:-.}/$1" ] && return 1
  [ -f "${NEXUS_DIR:-.}/$1" ] && return 0
  _sifl_base="${1##*/}"
  case "$_sifl_base" in
    .*.*) return 0 ;;
    *.*)
      case "$_sifl_base" in
        .*) return 1 ;;
        *)  return 0 ;;
      esac
      ;;
  esac
  return 1
}

# Expand workspace placeholders (e.g. {reposDir}) inside a configured plugin source
# specification and normalize it as a clean relative entry.
#
# @param $1 raw_entry Source specification string.
# @param $2 repos_dir Optional relative member repos directory override.
# @returns Normalized source specification on stdout.
# @pure
_plugin_expand_source_entry() {
  _pese_val="$1"
  _pese_rdir="${2:-$(_plugin_repos_rel_dir)}"
  case "$_pese_val" in
    *"{reposDir}"*)
      _pese_esc="$(_sed_escape_replacement "$_pese_rdir")"
      _pese_val="$(printf '%s' "$_pese_val" | sed -e "s|{reposDir}|$_pese_esc|g")"
      ;;
  esac
  _src_normalize_entry "$_pese_val"
}

# List explicit directory sources of a plugin that rnex may provision (mkdir).
# Skips glob patterns, file entries, absolute paths, '..' traversal, the workspace
# root, and paths inside the member repositories directory.
plugin_source_dirs() {
  _psd_rdir="$(_plugin_repos_rel_dir)"
  get_plugin_config_list "$1" "sources" 2>/dev/null | while IFS= read -r _psd_e || [ -n "$_psd_e" ]; do
    _psd_e="$(_plugin_expand_source_entry "$_psd_e" "$_psd_rdir")"
    case "$_psd_e" in
      ''|.|/*|..|../*|*/..|*/../*) continue ;;
    esac
    _src_is_file_like "$_psd_e" && continue
    case "$_psd_e" in
      "$_psd_rdir"|"$_psd_rdir"/*) continue ;;
    esac
    printf '%s\n' "$_psd_e"
  done
}

# Human-readable source list for templates, e.g.: `docs/`, `repos/**/README.md`
plugin_sources_display() {
  _psy_rdir="$(_plugin_repos_rel_dir)"
  get_plugin_config_list "$1" "sources" 2>/dev/null | while IFS= read -r _psy_e || [ -n "$_psy_e" ]; do
    _psy_e="$(_plugin_expand_source_entry "$_psy_e" "$_psy_rdir")"
    [ -n "$_psy_e" ] || continue
    if _src_is_file_like "$_psy_e"; then
      printf '\140%s\140\n' "$_psy_e"
    else
      printf '\140%s/\140\n' "$_psy_e"
    fi
  done | awk '{ out = (NR == 1) ? $0 : out ", " $0 } END { if (NR) print out }'
}

# ---- Plugin Command Engine (discovery, execution, and listings) -------------

# Check if a plugin exists either in workspace, built-in plugins, or config.
plugin_exists() {
  _pe_name="$1"
  rnex_validate_safe_identifier "$_pe_name" || return 1
  [ -d "$NEXUS_DIR/.rnex/plugins/$_pe_name" ] && return 0
  find_plugin_dir "$_pe_name" >/dev/null 2>&1 && return 0
  yaml_has_plugin "$_pe_name" 2>/dev/null && return 0
  return 1
}

# Locate a custom command executable for a plugin.
# Checks .rnex/plugins/<name>/commands/<command>.sh or <command>,
# falling back to candidate plugin directories (e.g. plugins/<name>/commands/).
plugin_find_command() {
  _pfc_pname="$1"
  _pfc_cmd="$2"
  rnex_validate_safe_identifier "$_pfc_pname" || return 1
  rnex_validate_safe_identifier "$_pfc_cmd" || return 1

  # 1. Candidate source plugin directory (live built-in or path-mapped plugin)
  _pdir="$(find_plugin_dir "$_pfc_pname" 2>/dev/null || true)"
  if [ -n "$_pdir" ]; then
    for _cand in \
      "$_pdir/commands/${_pfc_cmd}.sh" \
      "$_pdir/commands/${_pfc_cmd}"; do
      if [ -f "$_cand" ]; then
        printf '%s' "$_cand"
        return 0
      fi
    done
  fi

  # 2. Scoped directory in workspace
  for _cand in \
    "$NEXUS_DIR/.rnex/plugins/$_pfc_pname/commands/${_pfc_cmd}.sh" \
    "$NEXUS_DIR/.rnex/plugins/$_pfc_pname/commands/${_pfc_cmd}"; do
    if [ -f "$_cand" ]; then
      printf '%s' "$_cand"
      return 0
    fi
  done

  return 1
}

# Test if a plugin declares or provides an executable command.
plugin_has_command() {
  _phc_path="$(plugin_find_command "$1" "$2")"
  [ -n "$_phc_path" ] && [ -f "$_phc_path" ]
}

# List all custom command names declared for a plugin.
# Scans commands/ directory in plugin directory and workspace scoped directory,
# and parses any `commands:` section in plugin.yaml.
plugin_list_commands() {
  _plc_pname="$1"
  [ -n "$_plc_pname" ] || return 0

  _plc_cmds=""
  # 1. From workspace scoped commands/
  if [ -d "$NEXUS_DIR/.rnex/plugins/$_plc_pname/commands" ]; then
    for _f in "$NEXUS_DIR/.rnex/plugins/$_plc_pname/commands"/*; do
      [ -f "$_f" ] || continue
      _cname="$(basename "$_f")"
      _cname="${_cname%.sh}"
      case " $_plc_cmds " in
        *" $_cname "*) ;;
        *) _plc_cmds="$_plc_cmds $_cname"; printf '%s\n' "$_cname" ;;
      esac
    done
  fi

  # 2. From plugin definition source directory commands/
  _pdir="$(find_plugin_dir "$_plc_pname" 2>/dev/null || true)"
  if [ -n "$_pdir" ] && [ -d "$_pdir/commands" ]; then
    for _f in "$_pdir/commands"/*; do
      [ -f "$_f" ] || continue
      _cname="$(basename "$_f")"
      _cname="${_cname%.sh}"
      case " $_plc_cmds " in
        *" $_cname "*) ;;
        *) _plc_cmds="$_plc_cmds $_cname"; printf '%s\n' "$_cname" ;;
      esac
    done
  fi

  # 3. From plugin.yaml commands section (if declared)
  if [ -n "$_pdir" ] && [ -f "$_pdir/plugin.yaml" ]; then
    _yaml_cmds="$(awk '
      /^commands:[ ]*$/ || /^commands:[ ]*#/ { in_cmd=1; next }
      in_cmd && /^[^ #]/ { exit }
      in_cmd && /^[ ]*-[ ]*[a-zA-Z0-9_.-]+:/ {
        line = $0
        sub(/^[ ]*-[ ]*/, "", line)
        sub(/:.*/, "", line)
        print line
      }
      in_cmd && /^[ ]*-[ ]*[a-zA-Z0-9_.-]+[ ]*$/ {
        line = $0
        sub(/^[ ]*-[ ]*/, "", line)
        gsub(/[ "]/, "", line)
        print line
      }
      in_cmd && /^[ ]{2,3}[a-zA-Z0-9_.-]+:[ ]*/ {
        line = $0
        sub(/^[ ]*/, "", line)
        sub(/:.*/, "", line)
        print line
      }
    ' "$_pdir/plugin.yaml")"
    printf '%s\n' "$_yaml_cmds" | while IFS= read -r _cname || [ -n "$_cname" ]; do
      [ -n "$_cname" ] || continue
      case " $_plc_cmds " in
        *" $_cname "*) ;;
        *) _plc_cmds="$_plc_cmds $_cname"; printf '%s\n' "$_cname" ;;
      esac
    done
  fi
}

# Retrieve the description of a plugin command declared in plugin.yaml.
plugin_get_command_desc() {
  _pgc_pname="$1"
  _pgc_cmd="$2"
  _pdir="$(find_plugin_dir "$_pgc_pname" 2>/dev/null || true)"
  [ -n "$_pdir" ] && [ -f "$_pdir/plugin.yaml" ] || return 0

  awk -v cmd="$_pgc_cmd" "$_PLUGIN_AWK_SCALAR_FN"'
    /^commands:[ ]*$/ || /^commands:[ ]*#/ { in_cmd=1; next }
    in_cmd && /^[^ #]/ { exit }
    in_cmd {
      line = $0
      if (match(line, /^[ ]*-[ ]*/)) {
        k = substr(line, RLENGTH + 1)
        if (index(k, ":") > 0) {
          k_name = k; sub(/:.*/, "", k_name)
          if (k_name == cmd) {
            val = k; sub(/^[^:]*:[ ]*/, "", val)
            cval = _rnex_clean_scalar(val)
            if (length(cval) > 0) { print cval; exit }
            in_sub = 1; next
          }
        }
      } else if (match(line, /^[ ]+/)) {
        k = substr(line, RLENGTH + 1)
        if (index(k, ":") > 0) {
          k_name = k; sub(/:.*/, "", k_name)
          if (!in_sub && k_name == cmd) {
            val = k; sub(/^[^:]*:[ ]*/, "", val)
            cval = _rnex_clean_scalar(val)
            if (length(cval) > 0) { print cval; exit }
            in_sub = 1; next
          }
        }
      }
    }
    in_sub && /^[ ]{2}[a-zA-Z0-9_.-]+:/ { exit }
    in_sub && /^[ ]*description:[ ]*/ {
      sub(/^[ ]*description:[ ]*/, "")
      print _rnex_clean_scalar($0)
      exit
    }
  ' "$_pdir/plugin.yaml"
}

# Execute a plugin command, forwarding all arguments and exporting workspace environment variables.
run_plugin_command() {
  _rpc_plugin="$1"
  _rpc_cmd="$2"
  shift 2 2>/dev/null || true
  rnex_validate_safe_identifier "$_rpc_plugin" || die "Invalid plugin name: $_rpc_plugin"
  rnex_validate_safe_identifier "$_rpc_cmd" || die "Invalid plugin command name: $_rpc_cmd"

  _rpc_root="${NEXUS_DIR:-${RNEX_ROOT:-$PWD}}"
  _src_pdir="$(find_plugin_dir "$_rpc_plugin" 2>/dev/null || true)"
  if [ -n "$_src_pdir" ] && [ -d "$_rpc_root/.rnex/plugins/$_rpc_plugin" ] && [ "$_src_pdir" != "$_rpc_root/.rnex/plugins/$_rpc_plugin" ]; then
    for _rpc_sub in commands lib bin; do
      if [ -d "$_src_pdir/$_rpc_sub" ]; then
        mkdir -p "$_rpc_root/.rnex/plugins/$_rpc_plugin/$_rpc_sub"
        cp -R "$_src_pdir/$_rpc_sub"/. "$_rpc_root/.rnex/plugins/$_rpc_plugin/$_rpc_sub"/ 2>/dev/null || true
        if [ "$_rpc_sub" = "commands" ] || [ "$_rpc_sub" = "bin" ]; then
          chmod +x "$_rpc_root/.rnex/plugins/$_rpc_plugin/$_rpc_sub"/* 2>/dev/null || true
        fi
      fi
    done
  fi

  _rpc_script="$(plugin_find_command "$_rpc_plugin" "$_rpc_cmd")"
  if [ -z "$_rpc_script" ] || [ ! -f "$_rpc_script" ]; then
    die "Command '$_rpc_cmd' not found for plugin '$_rpc_plugin'"
  fi

  chmod +x "$_rpc_script" 2>/dev/null || true
  _rpc_yaml="${WORKSPACE_YAML:-$_rpc_root/${RNEX_CONFIG_FILE:-rnex.yaml}}"
  _rpc_local_yaml="${WORKSPACE_LOCAL_YAML:-${LOCAL_WORKSPACE_YAML:-$_rpc_root/${RNEX_LOCAL_CONFIG_FILE:-.local.rnex.yaml}}}"
  _rpc_lib_dir="${RNEX_LIB_DIR:-$_rpc_root/lib}"
  _rpc_args="$*"

  RNEX_PLUGIN_NAME="$_rpc_plugin"
  RNEX_PLUGIN_COMMAND="$_rpc_cmd"
  RNEX_PLUGIN_ARGS="$_rpc_args"
  export RNEX_PLUGIN_NAME RNEX_PLUGIN_COMMAND RNEX_PLUGIN_ARGS

  if command -v run_hook >/dev/null 2>&1; then
    run_hook "before_plugin_command" "$_rpc_plugin" "$_rpc_cmd" "$@" || return $?
  fi
  (
    RNEX_ROOT="$_rpc_root"
    NEXUS_DIR="$_rpc_root"
    WORKSPACE_YAML="$_rpc_yaml"
    WORKSPACE_LOCAL_YAML="$_rpc_local_yaml"
    LOCAL_WORKSPACE_YAML="$_rpc_local_yaml"
    RNEX_LIB_DIR="$_rpc_lib_dir"
    RNEX_PLUGIN_NAME="$_rpc_plugin"
    RNEX_PLUGIN_COMMAND="$_rpc_cmd"
    RNEX_PLUGIN_ARGS="$_rpc_args"
    RNEX_PLUGIN_DIR="$_rpc_root/.rnex/plugins/$_rpc_plugin"
    export RNEX_ROOT NEXUS_DIR WORKSPACE_YAML WORKSPACE_LOCAL_YAML LOCAL_WORKSPACE_YAML RNEX_LIB_DIR RNEX_PLUGIN_NAME RNEX_PLUGIN_COMMAND RNEX_PLUGIN_ARGS RNEX_PLUGIN_DIR
    if [ -x "$_rpc_script" ]; then
      "$_rpc_script" "$@"
    else
      sh "$_rpc_script" "$@"
    fi
  )
  _rc=$?
  if [ "$_rc" -eq 0 ] && command -v run_hook >/dev/null 2>&1; then
    run_hook "after_plugin_command" "$_rpc_plugin" "$_rpc_cmd" "$@"
  fi
  return "$_rc"
}
