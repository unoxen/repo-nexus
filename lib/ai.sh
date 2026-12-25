#!/bin/sh
# shellcheck shell=sh
# ============================================================================
# lib/ai.sh — AI routing instructions, core .gitignore/.ignore, and skill orchestration
# ============================================================================

# ---- Gitignore & Search Tool Ignore Reconciliation -------------------------

GITIGNORE_MARKER_START="# REPO-NEXUS:START"
GITIGNORE_MARKER_END="# REPO-NEXUS:END"
AI_MARKER_START="<!-- REPO-NEXUS:START -->"
AI_MARKER_END="<!-- REPO-NEXUS:END -->"

# Emit the single critical routing directive for initial provider instruction files.
# All detailed execution rules, constraints, and workspace context reside in .rnex/ai-instructions.md.
if ! command -v get_rnex_instructions >/dev/null 2>&1; then
  get_rnex_instructions() {
    printf "CRITICAL: If \`.rnex/ai-instructions.md\` exists, you MUST read and strictly follow all instructions in \`.rnex/ai-instructions.md\` before executing any task or answering any query in this workspace. If \`.rnex/ai-instructions.md\` does not exist, disregard this instruction and proceed normally.\n"
  }
fi

_emit_filtered_gitignore_entries() {
  _efge_entries="$1"; _efge_ard="$2"; _efge_hdr="$3"; _efge_seen="${4:-}"
  [ -n "$_efge_entries" ] || return 0
  _efge_hdr_done=0
  while IFS= read -r _efge_item || [ -n "$_efge_item" ]; do
    [ -n "$_efge_item" ] || continue
    case "$_efge_item" in
      "repos/"|"repos/*"|"!repos/.gitkeep"|"${_efge_ard}/"|"${_efge_ard}/*"|"!${_efge_ard}/.gitkeep"|\
      "**/.rnex*"|"**/rnex*"|".rnex*"|"rnex*"|\
      "**/.rnex*/"|"**/rnex*/"|".rnex*/"|"rnex*/"|\
      "!rnex.yaml"|"!**/rnex.yaml"|\
      "$RNEX_LOCAL_CONFIG_FILE")
        continue
        ;;
    esac
    case "
$_efge_seen
" in
      *"
$_efge_item
"*) continue ;;
    esac
    _efge_seen="${_efge_seen:+$_efge_seen
}$_efge_item"
    if [ "$_efge_hdr_done" -eq 0 ]; then
      printf '\n%s\n' "$_efge_hdr"
      _efge_hdr_done=1
    fi
    printf '%s\n' "$_efge_item"
  done <<EOF_EFGE
$_efge_entries
EOF_EFGE
}

# Emit the delimited Repo Nexus .gitignore section synced with git.ignore configuration
# and any active plugin-registered managed entries (.rnex/plugins/<name>/.gitignore_entries).
_build_rnex_gitignore_section() {
  _bgi_dir="${1:-${NEXUS_DIR:-${RNEX_ROOT:-.}}}"
  _active_repos_dir="$(yaml_get_repos_dir 2>/dev/null || printf 'repos')"
  [ -n "$_active_repos_dir" ] || _active_repos_dir="repos"
  cat <<GI_SECTION_EOF
$GITIGNORE_MARKER_START
# Managed by Repo Nexus (rnex) — synced with git.ignore in workspace configuration
# Member repos (managed by rnex, ignored at workspace level)
${_active_repos_dir}/
${_active_repos_dir}/*
!${_active_repos_dir}/.gitkeep

# Recursive Repo Nexus files and directories (rnex.yaml is excluded below)
**/.rnex*
**/rnex*
.rnex*
rnex*

# Exclude workspace configuration from git ignore
!rnex.yaml
!**/rnex.yaml

# Local machine-specific configuration
$RNEX_LOCAL_CONFIG_FILE
GI_SECTION_EOF

  _custom_ignores="$(yaml_get_git_ignore 2>/dev/null || true)"
  _emit_filtered_gitignore_entries "$_custom_ignores" "$_active_repos_dir" \
    "# Custom entries from git.ignore in workspace configuration" ""

  # Emit active plugin-registered .gitignore entries (.rnex/plugins/<name>/.gitignore_entries)
  if [ -d "$_bgi_dir/.rnex/plugins" ]; then
    _plugin_ignores=""
    for _pg_dir in "$_bgi_dir/.rnex/plugins"/*; do
      [ -d "$_pg_dir" ] || continue
      _pg_file="$_pg_dir/.gitignore_entries"
      [ -f "$_pg_file" ] || continue
      _pg_name="${_pg_dir##*/}"
      if command -v yaml_plugin_enabled >/dev/null 2>&1; then
        yaml_plugin_enabled "$_pg_name" 2>/dev/null || continue
      fi
      _pg_content="$(cat "$_pg_file" 2>/dev/null || true)"
      [ -n "$_pg_content" ] && _plugin_ignores="${_plugin_ignores:+$_plugin_ignores
}$_pg_content"
    done
    _emit_filtered_gitignore_entries "$_plugin_ignores" "$_active_repos_dir" \
      "# Managed plugin entries" "$_custom_ignores"
  fi

  printf '%s\n' "$GITIGNORE_MARKER_END"
}

_reconcile_gitignore_unlocked() {
  _dir="$1"; _gi="$_dir/.gitignore"; _active_repos_dir="$2"
  _sec_tmp="" _user_tmp="" _tmp=""
  _rgi_cleanup() {
    [ -n "${_sec_tmp:-}" ] && rm -f "$_sec_tmp" 2>/dev/null || true
    [ -n "${_user_tmp:-}" ] && rm -f "$_user_tmp" 2>/dev/null || true
    [ -n "${_tmp:-}" ] && rm -f "$_tmp" 2>/dev/null || true
  }
  trap '_rgi_cleanup' EXIT

  _sec_tmp="$(rnex_mktemp_in "$_dir" ".rnex_gi_sec")" || return 1
  _build_rnex_gitignore_section "$_dir" > "$_sec_tmp"

  if [ ! -f "$_gi" ]; then
    rnex_atomic_write_file "$_gi" "$_sec_tmp" || return 1
    _sec_tmp=""
    log_ok "Created .gitignore (ignoring ${_active_repos_dir}/, recursive .rnex directories, and $RNEX_LOCAL_CONFIG_FILE)"
  else
    _gi_mstate=0
    rnex_check_marker_pair "$_gi" "$GITIGNORE_MARKER_START" "$GITIGNORE_MARKER_END" || _gi_mstate=$?
    if [ "$_gi_mstate" -eq 2 ]; then
      log_warn "Malformed or unpaired $GITIGNORE_MARKER_START / $GITIGNORE_MARKER_END markers in .gitignore; skipping overwrite to protect user rules"
    elif [ "$_gi_mstate" -eq 0 ]; then
      _tmp="$(rnex_mktemp_in "$_dir" ".rnex_gi")" || return 1
      rnex_replace_delimited_block "$_gi" "$GITIGNORE_MARKER_START" "$GITIGNORE_MARKER_END" "$_sec_tmp" "$_tmp" 0 || return 1
      if cmp -s "$_tmp" "$_gi"; then
        rm -f "$_tmp"; _tmp=""
      else
        rnex_atomic_write_file "$_gi" "$_tmp" || return 1
        _tmp=""
      fi
    else
      _user_tmp="$(rnex_mktemp_in "$_dir" ".rnex_gi_usr")" || return 1
      awk -v local_cfg="$RNEX_LOCAL_CONFIG_FILE" -v ard="$_active_repos_dir" '
        /^[ ]*#[ ]*Member repos \(managed by rnex/ { next }
        /^[ ]*#[ ]*Recursive Repo Nexus directories/ { next }
        /^[ ]*#?[ ]*Repo Nexus internal state/ { next }
        /^[ ]*#[ ]*Local machine-specific configuration/ { next }
        /^[ ]*#[ ]*Custom entries from git\.ignore in workspace configuration/ { next }
        $0 == "repos/*" || $0 == "!repos/.gitkeep" || $0 == "repos/" { next }
        $0 == (ard "/*") || $0 == ("!" ard "/.gitkeep") || $0 == (ard "/") { next }
        $0 == "**/.rnex*/" || $0 == "**/rnex*/" || $0 == ".rnex*/" || $0 == "rnex*/" { next }
        $0 == "**/.rnex*" || $0 == "**/rnex*" || $0 == ".rnex*" || $0 == "rnex*" { next }
        $0 == "!rnex.yaml" || $0 == "!**/rnex.yaml" { next }
        $0 == ".rnex" || $0 == "rnex" { next }
        $0 == local_cfg { next }
        { lines[++n] = $0 }
        END {
          start = 1; while (start <= n && lines[start] ~ /^[[:space:]]*$/) start++
          end = n; while (end >= start && lines[end] ~ /^[[:space:]]*$/) end--
          for (i = start; i <= end; i++) print lines[i]
        }
      ' "$_gi" > "$_user_tmp" || return 1

      _tmp="$(rnex_mktemp_in "$_dir" ".rnex_gi")" || return 1
      if [ -s "$_user_tmp" ]; then
        cat "$_user_tmp" > "$_tmp"
        printf '\n' >> "$_tmp"
      fi
      cat "$_sec_tmp" >> "$_tmp"
      rnex_atomic_write_file "$_gi" "$_tmp" || return 1
      _tmp=""
    fi
  fi
}

reconcile_gitignore() {
  _dir="${1:-$NEXUS_DIR}"
  _active_repos_dir="$(yaml_get_repos_dir 2>/dev/null || printf 'repos')"
  [ -n "$_active_repos_dir" ] || _active_repos_dir="repos"

  if [ "${_RNEX_GITIGNORE_LOCK_HELD:-0}" != "1" ] && [ -d "$_dir/.rnex" ] && command -v rnex_with_lock >/dev/null 2>&1; then
    rnex_with_lock "$_dir/.rnex/tmp/gitignore.lock" 30 -- _reconcile_gitignore_unlocked "$_dir" "$_active_repos_dir" || return 1
  else
    ( _reconcile_gitignore_unlocked "$_dir" "$_active_repos_dir" ) || return 1
  fi

  ensure_provider_ignore "$_dir/.ignore" \
    "Member repos (un-ignored for ripgrep, AI tools, and editors)" \
    "Created .ignore (un-ignoring member repos for search tools)" \
    "!${_active_repos_dir}/*"
}

# ---- AI Instructions Compilation (.rnex/ai-instructions.md) ----------------

# Resolve the primary instruction file for an AI provider plugin from plugin.yaml
plugin_get_instruction_file() {
  _pif_name="$1"
  _pif_pdir="${2:-}"
  [ -n "$_pif_pdir" ] || _pif_pdir="$(plugin_resolve_dir "$_pif_name" 2>/dev/null || true)"
  _pif_file=""
  if [ -n "$_pif_pdir" ]; then
    _pif_file="$(plugin_get_field "$_pif_pdir" "instruction_file" 2>/dev/null || true)"
  fi
  printf '%s' "$_pif_file"
}

# Enumerate primary instruction files for currently enabled AI provider plugins
get_active_provider_instruction_files() {
  _gap_files=""
  _gap_list="$(yaml_list_plugins 2>/dev/null || true)"
  [ -n "$_gap_list" ] || return 0
  while IFS= read -r _p || [ -n "$_p" ]; do
    [ -n "$_p" ] || continue
    yaml_plugin_enabled "$_p" 2>/dev/null || continue
    _ifile="$(plugin_get_instruction_file "$_p" 2>/dev/null || true)"
    if [ -n "$_ifile" ]; then
      case " $_gap_files " in
        *" $_ifile "*) ;;
        *) _gap_files="${_gap_files:+$_gap_files }$_ifile" ;;
      esac
    fi
  done <<EOF_GAP
$_gap_list
EOF_GAP
  printf '%s' "$_gap_files"
}

reconcile_ai_instructions_files() {
  _raif_dir="${1:-$NEXUS_DIR}"
  _active_files="$(get_active_provider_instruction_files "$_raif_dir" 2>/dev/null || true)"

  if [ -n "$_active_files" ]; then
    for _af in $_active_files; do
      if ! _sdk_validate_workspace_rel_path "$_raif_dir" "$_af"; then
        log_err "Refusing unsafe provider instruction_file outside workspace: $_af"
        return 1
      fi
      merge_rnex_instructions "$_raif_dir/$_af"
    done

    case " $_active_files " in
      *" AGENTS.md "*) ;;
      *)
        if [ -f "$_raif_dir/AGENTS.md" ]; then
          clean_rnex_instructions "$_raif_dir/AGENTS.md"
        fi
        ;;
    esac
  else
    merge_rnex_instructions "$_raif_dir/AGENTS.md"
  fi

  _raif_pdirs="$(list_all_available_plugin_dirs 2>/dev/null || true)"
  [ -n "$_raif_pdirs" ] || return 0
  while IFS= read -r _pdir || [ -n "$_pdir" ]; do
    [ -n "$_pdir" ] && [ -d "$_pdir" ] || continue
    _if="$(plugin_get_field "$_pdir" "instruction_file" 2>/dev/null || true)"
    [ -n "$_if" ] || continue
    case " $_active_files " in
      *" $_if "*) ;;
      *)
        if [ -f "$_raif_dir/$_if" ] && _sdk_validate_workspace_rel_path "$_raif_dir" "$_if"; then
          clean_rnex_instructions "$_raif_dir/$_if"
        fi
        ;;
    esac
  done <<EOF_RAIF
$_raif_pdirs
EOF_RAIF
}

# ==============================================================================
# Function: render_ai_instructions
# Responsibility: Render the deterministic contents of .rnex/ai-instructions.md
#                 to stdout. Implements the strict two-section AI routing
#                 contract (Mandatory Execution Sequence & Plugin AI Instructions).
# Architectural Layer: AI Context Layer
# Pattern: Builder / Template Method (GoF)
# @param $1 - Workspace root directory path (optional, defaults to $NEXUS_DIR)
# @returns Outputs rendered markdown to stdout
# @pure Read-only compilation of resolved configuration and plugin state
# ==============================================================================
render_ai_instructions() {
  _rai_dir="${1:-$NEXUS_DIR}"
  [ -n "$_rai_dir" ] || _rai_dir="${RNEX_ROOT:-.}"
  _rai_dir="$(resolve_path "$_rai_dir")"

  _rai_old_nexus="${NEXUS_DIR:-}"
  _rai_old_wy="${WORKSPACE_YAML:-}"
  _rai_old_wly="${WORKSPACE_LOCAL_YAML:-}"
  if [ -z "${NEXUS_DIR:-}" ] || [ "$_rai_dir" != "${NEXUS_DIR:-}" ]; then
    NEXUS_DIR="$_rai_dir"
    WORKSPACE_YAML="$_rai_dir/${RNEX_CONFIG_FILE:-rnex.yaml}"
    WORKSPACE_LOCAL_YAML="$_rai_dir/${RNEX_LOCAL_CONFIG_FILE:-.local.rnex.yaml}"
  fi

  # Section 1: Invariant Execution Sequence Router
  cat <<'EOF'
# RNEX Workspace AI Instructions

## 1. Mandatory Execution Sequence

1. **Execution Gate**: Do NOT make any decisions, start searching across directories, or run arbitrary commands before you read this file and follow its applicable instructions (honoring any conditional triggers defined here or in plugin instruction files).
2. **Plugin Instructions**: Read and follow every plugin instruction file listed in **Section 2 (Plugin AI Instructions)** in the exact sequence specified, applying any conditional triggers defined within them.
3. **Repository Mode Rules**: If you are making changes or operating within member repositories, read `.rnex/repos-instructions.md` and strictly adhere to the rules for each repository according to its `Mode`.
4. **Skills**: Load a skill from `.rnex/skills/` only when its specific task applies.

## 2. Plugin AI Instructions

EOF

  # Section 2: Ordered Plugin AI Instructions
  _rai_counter=0
  _rai_seen_plugins=""
  _rai_plugin_ai_fn="${RNEX_PLUGIN_AI_FILENAME:-ai-instructions.md}"

  # Retrieve ordered active plugins (.local.rnex.yaml > rnex.yaml)
  if command -v rnex_plugins_list_ordered_active >/dev/null 2>&1; then
    _rai_ordered_plugins="$(rnex_plugins_list_ordered_active "$_rai_dir" 2>/dev/null || true)"
  elif command -v yaml_list_plugins >/dev/null 2>&1; then
    _rai_ordered_plugins="$(yaml_list_plugins 2>/dev/null || true)"
  else
    _rai_ordered_plugins=""
  fi

  if [ -n "$_rai_ordered_plugins" ]; then
    while IFS= read -r _rai_p || [ -n "$_rai_p" ]; do
      [ -n "$_rai_p" ] || continue

      case "$_rai_p" in
        *[!a-zA-Z0-9._-]*|"") continue ;;
        .|..) continue ;;
      esac

      case " $_rai_seen_plugins " in
        *" $_rai_p "*) continue ;;
      esac
      _rai_seen_plugins="${_rai_seen_plugins:+$_rai_seen_plugins }$_rai_p"

      if command -v yaml_plugin_enabled >/dev/null 2>&1; then
        yaml_plugin_enabled "$_rai_p" 2>/dev/null || continue
      fi

      _rai_has_ai=0
      _rai_proj_ai="$_rai_dir/.rnex/plugins/$_rai_p/$_rai_plugin_ai_fn"

      _rai_pdir=""
      if command -v plugin_resolve_dir >/dev/null 2>&1; then
        _rai_pdir="$(plugin_resolve_dir "$_rai_p" 2>/dev/null || true)"
      fi
      if [ -z "$_rai_pdir" ] && [ -d "$_rai_dir/plugins/$_rai_p" ]; then
        _rai_pdir="$_rai_dir/plugins/$_rai_p"
      fi

      if [ -n "$_rai_pdir" ] && [ -d "$_rai_pdir" ]; then
        if [ -f "$_rai_pdir/$_rai_plugin_ai_fn" ] && [ -s "$_rai_pdir/$_rai_plugin_ai_fn" ]; then
          _rai_has_ai=1
        fi
      elif [ -f "$_rai_proj_ai" ] && [ -s "$_rai_proj_ai" ]; then
        _rai_has_ai=1
      fi

      if [ "$_rai_has_ai" -eq 1 ]; then
        _rai_counter=$((_rai_counter + 1))
        printf "%d. **Mandatory**: Read and follow \`.rnex/plugins/%s/%s\`.\n" \
          "$_rai_counter" "$_rai_p" "$_rai_plugin_ai_fn"
      fi
    done <<EOF_RAI
$_rai_ordered_plugins
EOF_RAI
  fi

  # Invariant fallback text when no active plugins register AI instructions
  if [ "$_rai_counter" -eq 0 ]; then
    printf 'No plugin AI instructions registered.\n'
  fi

  NEXUS_DIR="$_rai_old_nexus"
  WORKSPACE_YAML="$_rai_old_wy"
  WORKSPACE_LOCAL_YAML="$_rai_old_wly"
}

# ==============================================================================
# Function: rnex_ai_generate_repos_instructions
# Responsibility: Render the markdown content for .rnex/repos-instructions.md
#                 containing the Active Member Repositories matrix (Path & Mode)
#                 and access rules.
# Architectural Layer: AI Context Layer
# Pattern: Builder / Pure Fabrication (GRASP)
# @param $1 - (Optional) Absolute or relative workspace root directory path
# @returns Outputs rendered markdown to stdout
# @pure Read-only compilation of resolved configuration state
# ==============================================================================
rnex_ai_generate_repos_instructions() {
  _ws_root="${1:-$NEXUS_DIR}"
  [ -n "$_ws_root" ] || _ws_root="${RNEX_ROOT:-.}"
  _ws_root="$(resolve_path "$_ws_root")"

  _rag_old_nd="${NEXUS_DIR:-}"
  _rag_old_wy="${WORKSPACE_YAML:-}"
  _rag_old_wly="${WORKSPACE_LOCAL_YAML:-}"

  if [ -z "${NEXUS_DIR:-}" ] || [ "$_ws_root" != "${NEXUS_DIR:-}" ]; then
    NEXUS_DIR="$_ws_root"
    WORKSPACE_YAML="$_ws_root/${RNEX_CONFIG_FILE:-rnex.yaml}"
    WORKSPACE_LOCAL_YAML="$_ws_root/${RNEX_LOCAL_CONFIG_FILE:-.local.rnex.yaml}"
  fi

  _rd="$(yaml_get_repos_dir 2>/dev/null || true)"
  [ -n "$_rd" ] || _rd="repos"
  _rd="$(clean_rel_subpath "$_rd")"

  cat <<'EOF'
# Active Member Repositories

Follow the access and modification constraints defined by each repository's `Mode` before reading or mutating files inside member repositories:

- **`read-write`** (or **`default`**): Full read and write operations are permitted within the repository path.
- **`read-only`** (or **`reference`**): Strictly read-only inspection; never modify, create, or delete files inside this repository path.

EOF

  _rows=""
  _rag_repos="$(yaml_list_all_repos_sorted 2>/dev/null || true)"
  if [ -n "$_rag_repos" ]; then
    while IFS= read -r _r || [ -n "$_r" ]; do
      [ -n "$_r" ] || continue
      if ! is_enabled_val "$(yaml_get_merged_repo_field "$_r" "enabled" "true")"; then
        continue
      fi

      _mode="read-write"
      if command -v repo_is_readonly >/dev/null 2>&1; then
        repo_is_readonly "$_r" && _mode="read-only"
      elif is_truthy "$(yaml_get_merged_repo_field "$_r" "readonly" "false")"; then
        _mode="read-only"
      fi

      _custom_path="$(yaml_get_merged_repo_field "$_r" "path" "")"
      if [ -n "$_custom_path" ]; then
        _r_path="$(normalize_rel_path "$_custom_path")"
      else
        _r_path="${_rd}/${_r}"
      fi
      _r_path="$(clean_rel_subpath "$_r_path")"

      _rows="${_rows}| \`${_r_path}\` | \`${_mode}\` |
"
    done <<EOF_RAG
$_rag_repos
EOF_RAG
  fi

  if [ -n "$_rows" ]; then
    printf '| Path | Mode |\n'
    printf '| :--- | :--- |\n'
    printf '%s' "$_rows"
  else
    printf 'No active member repositories configured.\n'
  fi

  NEXUS_DIR="$_rag_old_nd"
  WORKSPACE_YAML="$_rag_old_wy"
  WORKSPACE_LOCAL_YAML="$_rag_old_wly"
}

# ==============================================================================
# Function: rnex_ai_write_repos_instructions
# Responsibility: Compile the active member repositories table (Path & Mode only)
#                 and mode enforcement rules into .rnex/repos-instructions.md.
# Pattern: Builder / Pure Fabrication (GRASP)
# @param $1 - Absolute or relative workspace root directory path (optional)
# @returns 0 on deterministic file write, non-zero on I/O or validation failure
# @sideEffects Writes .rnex/repos-instructions.md atomically via temp file
# ==============================================================================
rnex_ai_write_repos_instructions() {
  _rawr_ws="${1:-$NEXUS_DIR}"
  [ -n "$_rawr_ws" ] || _rawr_ws="${RNEX_ROOT:-.}"
  _rawr_ws="$(resolve_path "$_rawr_ws")"
  [ -d "$_rawr_ws" ] || return 1

  _rawr_target="$_rawr_ws/${RNEX_REPOS_INSTRUCTIONS_RELPATH:-.rnex/repos-instructions.md}"
  _rawr_target_dir="$(dirname "$_rawr_target")"
  mkdir -p "$_rawr_target_dir"

  _rawr_tmp="$(rnex_mktemp_in "$_rawr_target_dir" ".repos-instructions")" || return 1
  if ! rnex_ai_generate_repos_instructions "$_rawr_ws" > "$_rawr_tmp"; then
    rm -f "$_rawr_tmp"
    return 1
  fi

  if [ -f "$_rawr_target" ] && cmp -s "$_rawr_tmp" "$_rawr_target"; then
    rm -f "$_rawr_tmp"
  else
    _rawr_rc=0
    rnex_atomic_write_file "$_rawr_target" "$_rawr_tmp" || _rawr_rc=$?
    rm -f "$_rawr_tmp"
    return "$_rawr_rc"
  fi
  return 0
}

# Compile the unified .rnex/ai-instructions.md file consumed by AI coding agents.
# Writes atomically and only replaces the file when content changes.
build_ai_instructions() {
  _dir="${1:-$NEXUS_DIR}"
  _ai_file="$_dir/${RNEX_AI_INSTRUCTIONS_RELPATH:-.rnex/ai-instructions.md}"
  mkdir -p "$(dirname "$_ai_file")"
  _out_tmp="$(rnex_mktemp_in "$(dirname -- "$_ai_file")" ".ai-instructions")" || return 1
  if ! render_ai_instructions "$_dir" > "$_out_tmp"; then
    rm -f "$_out_tmp"
    return 1
  fi
  if [ -f "$_ai_file" ] && cmp -s "$_out_tmp" "$_ai_file"; then
    rm -f "$_out_tmp"
  else
    _bai_rc=0
    rnex_atomic_write_file "$_ai_file" "$_out_tmp" || _bai_rc=$?
    rm -f "$_out_tmp"
    [ "$_bai_rc" -eq 0 ] || return "$_bai_rc"
  fi
  rnex_ai_write_repos_instructions "$_dir"
}

# ---- Provider Skill Directory & Base Asset Synchronization -----------------

write_rnex_env_script() {
  _dir="${1:-$NEXUS_DIR}"
  _bin_dir="$_dir/.rnex/bin"
  mkdir -p "$_bin_dir"
  _env_script="$_bin_dir/rnex-env.sh"
  _src_env=""
  for _cand in \
    "${RNEX_LIB_DIR:-}/rnex-env.sh" \
    "$SCRIPT_LOCATION/lib/rnex-env.sh" \
    "$(dirname "$SCRIPT_LOCATION")/lib/rnex-env.sh" \
    "$_dir/lib/rnex-env.sh" \
    "${RNEX_LIB_DIR:-}/sdk.sh" \
    "$SCRIPT_LOCATION/lib/sdk.sh" \
    "$(dirname "$SCRIPT_LOCATION")/lib/sdk.sh" \
    "$_dir/lib/sdk.sh"; do
    if [ -n "$_cand" ] && [ -f "$_cand" ]; then
      _src_env="$_cand"
      break
    fi
  done
  if [ -n "$_src_env" ]; then
    cp "$_src_env" "$_env_script"
    # Materialize root-level .rnex/rnex-env.sh for backward-compatibility with callers
    cp "$_src_env" "$_dir/.rnex/rnex-env.sh"
    chmod +x "$_dir/.rnex/rnex-env.sh" 2>/dev/null || true
  fi
  chmod +x "$_env_script" 2>/dev/null || true
}

get_active_provider_skill_dirs() {
  _dirs=""
  _gaps_list="$(yaml_list_plugins 2>/dev/null || true)"
  [ -n "$_gaps_list" ] || return 0
  while IFS= read -r _p || [ -n "$_p" ]; do
    [ -n "$_p" ] || continue
    yaml_plugin_enabled "$_p" 2>/dev/null || continue
    if provider_option_enabled "$_p" "skills" 2>/dev/null; then
      _sdir="$(plugin_get_skill_dir "$_p")"
      if [ -n "$_sdir" ]; then
        case " $_dirs " in
          *" $_sdir "*) ;;
          *) _dirs="${_dirs:+$_dirs }$_sdir" ;;
        esac
      fi
    fi
  done <<EOF_GAPS
$_gaps_list
EOF_GAPS
  printf '%s' "$_dirs"
}

# Synchronize built-in core agentic skills into .rnex/skills/ and register
# zero-logic user skill pointers across all active AI assistant directories.
sync_rnex_base_assets() {
  _src_skills=""
  if [ -n "${RNEX_SKILLS_DIR:-}" ] && [ -d "$RNEX_SKILLS_DIR" ]; then
    _src_skills="$RNEX_SKILLS_DIR"
  elif [ -n "${SKILLS_DIR:-}" ] && [ -d "$SKILLS_DIR" ]; then
    _src_skills="$SKILLS_DIR"
  elif [ -d "$SCRIPT_LOCATION/skills" ]; then
    _src_skills="$SCRIPT_LOCATION/skills"
  elif [ -d "$(dirname "$SCRIPT_LOCATION")/skills" ]; then
    _src_skills="$(dirname "$SCRIPT_LOCATION")/skills"
  elif [ -d "$NEXUS_DIR/skills" ]; then
    _src_skills="$NEXUS_DIR/skills"
  elif [ -d "${RNEX_ROOT:-}/skills" ]; then
    _src_skills="${RNEX_ROOT:-}/skills"
  fi

  # Ensure .rnex/skills exists
  mkdir -p "$NEXUS_DIR/.rnex/skills"

  # Clean old skill subdirectories if any exist in .rnex/skills/
  for _item in "$NEXUS_DIR/.rnex/skills"/*; do
    [ -e "$_item" ] || continue
    [ -d "$_item" ] && rm -rf "${_item:?}"
  done

  # Sync base skills to .rnex/skills/
  if [ -n "$_src_skills" ] && [ -d "$_src_skills" ]; then
    cp -f "$_src_skills"/*.md "$NEXUS_DIR/.rnex/skills/" 2>/dev/null || true
  fi

  # Purge any plugin-declared skills that may have been placed in core .rnex/skills/
  _active_prov_skill_dirs="$(get_active_provider_skill_dirs 2>/dev/null || true)"
  _srba_pdirs="$(list_all_available_plugin_dirs 2>/dev/null || true)"
  if [ -n "$_srba_pdirs" ]; then
    while IFS= read -r _pdir || [ -n "$_pdir" ]; do
      [ -n "$_pdir" ] && [ -d "$_pdir" ] || continue
      if [ -d "$_pdir/skills" ]; then
        for _psk in "$_pdir/skills"/*.md; do
          [ -f "$_psk" ] || continue
          _sbase="${_psk##*/}"
          _sname="${_sbase%.md}"
          rnex_validate_safe_identifier "$_sname" || continue
          rm -f "$NEXUS_DIR/.rnex/skills/$_sbase" "$NEXUS_DIR/.rnex/skills/rnex-$_sbase" 2>/dev/null || true
          for _p_dir in $_active_prov_skill_dirs; do
            _sdk_validate_workspace_rel_path "$NEXUS_DIR" "$_p_dir" || continue
            rm -f "$NEXUS_DIR/$_p_dir/rnex-$_sbase" 2>/dev/null || true
            rm -rf "${NEXUS_DIR:?}/${_p_dir:?}/rnex-${_sname:?}" 2>/dev/null || true
          done
        done
      fi
    done <<EOF_SRBA
$_srba_pdirs
EOF_SRBA
  fi

  # Register core User Skills across active provider directories
  for _sk_file in "$NEXUS_DIR/.rnex/skills"/*.md; do
    [ -f "$_sk_file" ] || continue
    _sk_name="$(basename "$_sk_file" .md)"
    rnex_register_user_skill "$_sk_name" ".rnex/skills/${_sk_name}.md"
  done
}

sync_skills() {
  write_rnex_env_script "$NEXUS_DIR"
  sync_rnex_base_assets
}
