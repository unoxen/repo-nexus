#!/bin/sh
# shellcheck shell=sh
# ============================================================================
# lib/commands/init.sh — Workspace initialization command
# ============================================================================

# Initialize a new Repo Nexus workspace in the specified directory (or current directory):
# Sets up rnex.yaml, .rnex/ harness, gitignore rules, routing instructions in AGENTS.md,
# and enabled plugins (via --<plugin> or --plugin <plugin>).
# Usage:
#   rnex init [-y|--yes] [--hooks|--no-hooks] [--<plugin>] [<directory>]
cmd_init() {
  _non_interactive=0
  _init_dir=""
  _cli_hooks=""
  _cli_no_hooks=0
  _cli_plugins=""
  _cli_repos_dir=""

  while [ $# -gt 0 ]; do
    case "$1" in
      -y|--yes) _non_interactive=1 ;;
      --hooks) _cli_hooks="true" ;;
      --no-hooks) _cli_no_hooks=1; _cli_hooks="false" ;;
      --repos-dir)
        [ $# -ge 2 ] && [ -n "${2:-}" ] || die "Option $1 requires a directory path"
        shift
        _cli_repos_dir="$1"
        ;;
      --repos-dir=*)
        _cli_repos_dir="${1#*=}"
        [ -n "$_cli_repos_dir" ] || die "Option --repos-dir requires a directory path"
        ;;
      --plugin|--enable-plugin)
        [ $# -ge 2 ] && [ -n "${2:-}" ] || die "Option $1 requires a plugin name"
        shift
        rnex_validate_safe_identifier "$1" || die "Invalid plugin name: $1"
        find_plugin_dir "$1" >/dev/null 2>&1 || die "Unknown plugin: $1"
        case " $_cli_plugins " in
          *" $1 "*) ;;
          *) _cli_plugins="${_cli_plugins:+$_cli_plugins }$1" ;;
        esac
        ;;
      --no-*)
        _pflag="${1#--no-}"
        if rnex_validate_safe_identifier "$_pflag" && find_plugin_dir "$_pflag" >/dev/null 2>&1; then
          _new_pl=""
          for _ep in $_cli_plugins; do
            [ "$_ep" = "$_pflag" ] || _new_pl="${_new_pl:+$_new_pl }$_ep"
          done
          _cli_plugins="$_new_pl"
        else
          die "Unknown option for init: $1"
        fi
        ;;
      --*)
        _pflag="${1#--}"
        if rnex_validate_safe_identifier "$_pflag" && find_plugin_dir "$_pflag" >/dev/null 2>&1; then
          case " $_cli_plugins " in
            *" $_pflag "*) ;;
            *) _cli_plugins="${_cli_plugins:+$_cli_plugins }$_pflag" ;;
          esac
        else
          die "Unknown option for init: $1"
        fi
        ;;
      -*)
        die "Unknown option for init: $1"
        ;;
      *)
        if [ -z "$_init_dir" ]; then
          _init_dir="$1"
        else
          die "Unexpected argument for init: $1"
        fi
        ;;
    esac
    shift
  done

  if [ -n "$CUSTOM_CONFIG" ]; then
    _target_yaml="$(resolve_path "$CUSTOM_CONFIG")"
    _init_dir="$(dirname "$_target_yaml")"
  else
    _init_dir="${_init_dir:-$PWD}"
    _init_dir="$(resolve_path "$_init_dir")"
    _target_yaml="$_init_dir/$RNEX_CONFIG_FILE"
  fi
  mkdir -p "$_init_dir"

  _is_git_ws=0
  if git -C "$_init_dir" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    _is_git_ws=1
  fi

  _init_git_hooks="false"
  if [ "$_is_git_ws" -eq 1 ]; then
    if [ "$_cli_no_hooks" -eq 1 ] || [ "$_cli_hooks" = "false" ]; then
      _init_git_hooks="false"
    elif [ "$_cli_hooks" = "true" ] || [ "$_non_interactive" -eq 1 ]; then
      _init_git_hooks="true"
    elif [ -t 0 ]; then
      printf '%bConfigure automated Git hooks (post-merge auto-sync & plugin triggers)? [Y/n]: %b' "$_BOLD" "$_NC"
      read -r _h_ans
      case "$_h_ans" in
        n*|N*) _init_git_hooks="false" ;;
        *) _init_git_hooks="true" ;;
      esac
    else
      _init_git_hooks="true"
    fi
  fi

  # ---- 1. Create config file if none exists ---------------------------------
  _config_created=0
  if [ -f "$_target_yaml" ]; then
    log_warn "Workspace configuration already exists at $_init_dir ($RNEX_CONFIG_FILE exists)"
    log_dim "To reconcile repos and plugins, run:"
    log_dim "  rnex sync"
  else
    _init_repos_dir="$(clean_rel_subpath "${_cli_repos_dir:-repos}")"
    [ -n "$_init_repos_dir" ] || _init_repos_dir="repos"
    case "/$_init_repos_dir/" in
      */../*) die "Invalid --repos-dir '$_init_repos_dir' (path traversal rejected)" ;;
    esac
    case "$_init_repos_dir" in
      /*|.|*\"*|*\'*|*"
"*)
        die "Invalid --repos-dir '$_init_repos_dir' (must be a safe workspace-relative path)"
        ;;
    esac

    _init_plugins_file="$(rnex_mktemp_in "$_init_dir" ".rnex_init_plugins")" || die "Failed to create temp file"
    _init_repos_file="$(rnex_mktemp_in "$_init_dir" ".rnex_init_repos")" || { rm -f "$_init_plugins_file"; die "Failed to create temp file"; }
    : > "$_init_plugins_file"
    : > "$_init_repos_file"

    for _p in $_cli_plugins; do
      _pdir="$(plugin_resolve_dir "$_p" 2>/dev/null || true)"
      _cfg_lines=""
      if [ -n "$_pdir" ] && [ -f "$_pdir/plugin.yaml" ]; then
        _cfg_lines="$(plugin_config_default_lines "$_pdir/plugin.yaml" "$_init_repos_dir")"
      fi
      if [ -n "$_cfg_lines" ]; then
        printf '  %s:\n%s\n' "$_p" "$_cfg_lines" >> "$_init_plugins_file"
      else
        printf '  %s: {}\n' "$_p" >> "$_init_plugins_file"
      fi
    done

    if [ -d "$_init_dir/$_init_repos_dir" ]; then
      for _d in "$_init_dir/$_init_repos_dir"/*; do
        [ -d "$_d" ] || continue
        _r="$(basename -- "$_d")"
        case "$_r" in
          .*) continue ;;
        esac
        if validate_repo_name "$_r"; then
          printf '  %s:\n' "$_r" >> "$_init_repos_file"
        fi
      done
    fi

    if [ "$_init_git_hooks" = "false" ]; then
      _hooks_block='    post-merge: []
    post-checkout: []
    post-commit: []
    pre-commit: []
    pre-push: []'
    else
      _hooks_block='    post-merge:
      - "rnex sync --quiet"
    post-checkout:
      - "rnex sync --quiet"
    post-commit: []
    pre-commit: []
    pre-push: []'
    fi

    {
      cat <<YAML_EOF
# Repo Nexus workspace configuration
# See templates/rnex.example.yaml for a comprehensive example with all options.

# Directory for member repository clones
reposDir: "$_init_repos_dir"

# Git Integration (Ignore rules & Git hooks)
git:
  ignore:
    - "$_init_repos_dir/"
    - "**/.rnex*"
    - "**/rnex*"
    - "!rnex.yaml"
    - "!**/rnex.yaml"
  hooks:
$_hooks_block

# Lifecycle Hooks
rnexHooks:
  beforeSync: []
  afterSync: []
  beforeClone: []
  afterClone: []

# Workspace plugins
plugins:
YAML_EOF
      cat "$_init_plugins_file"
      printf '\n# Member repositories managed by Repo Nexus\nrepos:\n'
      cat "$_init_repos_file"
    } > "$_target_yaml"
    rm -f "$_init_plugins_file" "$_init_repos_file"
    _config_created=1
    log_ok "Created $RNEX_CONFIG_FILE"
  fi

  # Set active workspace context for initialization
  NEXUS_DIR="$_init_dir"
  WORKSPACE_YAML="$_target_yaml"
  WORKSPACE_LOCAL_YAML="$_init_dir/$RNEX_LOCAL_CONFIG_FILE"

  # ---- 2. Merge routing instructions into AI instructions files ------------
  reconcile_ai_instructions_files "$_init_dir"

  # ---- 3. Create repos directory with .gitkeep -----------------------------
  _active_rd="$(yaml_get_repos_dir 2>/dev/null || printf '%s' "${_init_repos_dir:-repos}")"
  [ -n "$_active_rd" ] || _active_rd="${_init_repos_dir:-repos}"
  _repos_dir="$_init_dir/$_active_rd"
  mkdir -p "$_repos_dir"
  [ -f "$_repos_dir/.gitkeep" ] || touch "$_repos_dir/.gitkeep"

  # ---- 4. Create internal .rnex directory and sync base assets -------------
  mkdir -p "$_init_dir/.rnex"
  mkdir -p "$_init_dir/.rnex/plugins"
  sync_plugins
  sync_skills
  build_ai_instructions "$_init_dir"

  # ---- 5. Ensure repos/ and local configs are gitignored ---------
  reconcile_gitignore "$_init_dir"

  # ---- 6. Setup automated Git hooks if inside a Git repository ------------
  if [ "$_is_git_ws" -eq 1 ]; then
    install_git_hooks "$_init_dir"
  fi

  _write_auto_sync_script "$_init_dir"
  update_sync_stamp "$_init_dir"

  if [ "$_config_created" -eq 1 ]; then
    printf '\n'
    log_ok "Initialized Repo Nexus workspace at ${_BOLD}$_init_dir${_NC}"
    _created_items="$RNEX_CONFIG_FILE, .rnex/, and ${_active_rd}/"
    log_dim "Created $_created_items"
    printf '\n'
    log_info "Next steps:"
    log_dim "1. Add repositories with: rnex repo add <git-url> [--name <name>]"
    log_dim "2. Clone team repositories: rnex clone"
    log_dim "3. Run commands across all repos: rnex exec <command>"
  fi
}
