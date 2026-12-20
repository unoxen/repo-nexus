#!/bin/sh
# shellcheck shell=sh
# ============================================================================
# lib/commands/system.sh — System commands: install, version, help
# ============================================================================

# Install rnex and repo-nexus executables and asset libraries into user bin and share directories.
cmd_install() {
  _target_bin="${1:-${RNEX_BIN_DIR:-$HOME/.local/bin}}"
  case "$_target_bin" in
    ""|-*|*"
"*) die "Refusing unsafe target bin directory: $_target_bin" ;;
  esac
  _target_bin="$(resolve_path "$_target_bin")"
  mkdir -p -- "$_target_bin"
  _target_bin="$(cd -P -- "$_target_bin" 2>/dev/null && pwd -P)" || die "Cannot resolve target bin directory: $_target_bin"

  _src_root="$SCRIPT_LOCATION"
  [ -f "$_src_root/rnex" ] || _src_root="$(dirname -- "$SCRIPT_LOCATION")"
  _src_root="$(cd -P -- "$_src_root" 2>/dev/null && pwd -P)" || die "Could not resolve source root directory"
  _source_cli="$_src_root/rnex"
  [ -f "$_source_cli" ] && [ -f "$_src_root/lib/core.sh" ] || die "Could not locate source CLI executable and lib/ to install"

  if [ -n "${RNEX_INSTALL_DIR:-}" ]; then
    case "$RNEX_INSTALL_DIR" in
      -*|*"
"*) die "Refusing unsafe install directory: $RNEX_INSTALL_DIR" ;;
    esac
    _install_dir="$(resolve_path "$RNEX_INSTALL_DIR")"
  elif [ -n "${1:-}" ]; then
    case "$(basename -- "$_target_bin")" in
      bin) _install_dir="$(dirname -- "$_target_bin")/share/repo-nexus" ;;
      *)   _install_dir="$_target_bin/repo-nexus" ;;
    esac
  else
    _install_dir="$HOME/.local/share/repo-nexus"
  fi

  case "$_install_dir" in
    ""|"/"|"."|"$HOME"|"/usr"|"/usr/local"|"/opt"|"/opt/homebrew"|"/etc"|"/var"|"/tmp"|"/private/tmp"|"$HOME/.local"|"$HOME/.local/bin"|-*|*"
"*)
      die "Refusing unsafe install directory: $_install_dir"
      ;;
  esac

  _install_dir="$(strip_trailing_slashes "$_install_dir")"
  _inst_parent="$(dirname -- "$_install_dir")"
  mkdir -p -- "$_inst_parent"
  _inst_parent="$(cd -P -- "$_inst_parent" 2>/dev/null && pwd -P)" || die "Cannot resolve parent of install directory: $_install_dir"
  _install_dir="${_inst_parent}/$(basename -- "$_install_dir")"
  case "$_install_dir" in
    ""|"/"|"."|"$HOME"|"/usr"|"/usr/local"|"/opt"|"/opt/homebrew"|"/etc"|"/var"|"/tmp"|"/private/tmp"|"$HOME/.local"|"$HOME/.local/bin")
      die "Refusing unsafe canonical install directory: $_install_dir"
      ;;
  esac
  case "$_src_root" in
    "$_install_dir"/*)
      die "Refusing install directory that is an ancestor of source checkout: $_install_dir"
      ;;
  esac

  if [ "$_src_root" != "$_install_dir" ]; then
    if [ -L "$_install_dir" ]; then
      die "Refusing symlinked install directory: $_install_dir"
    fi
    if [ -d "$_install_dir" ]; then
      _inst_has_entries=0
      for _ie in "$_install_dir"/* "$_install_dir"/.[!.]* "$_install_dir"/..?*; do
        if [ -e "$_ie" ] || [ -L "$_ie" ]; then
          _inst_has_entries=1
          break
        fi
      done
      if [ "$_inst_has_entries" -eq 1 ] && [ ! -f "$_install_dir/rnex" ]; then
        die "Refusing to install into non-empty non-rnex directory: $_install_dir"
      fi
    fi

    # Stage complete runtime tree in a sibling directory, verify integrity, then swap atomically
    _stage_dir="$(mktemp -d "${_inst_parent}/.rnex-install.XXXXXX")" || die "Failed to create staging directory in $_inst_parent"
    _bak_dir=""
    if ! cp "$_source_cli" "$_stage_dir/rnex"; then
      rm -rf "${_stage_dir:?}"
      die "Failed to stage rnex binary"
    fi
    if [ -f "$_src_root/package.json" ]; then
      cp "$_src_root/package.json" "$_stage_dir/package.json" || { rm -rf "${_stage_dir:?}"; die "Failed to stage package.json"; }
    fi
    for _asset in lib templates plugins skills; do
      if [ -d "$_src_root/$_asset" ]; then
        cp -R "$_src_root/$_asset" "$_stage_dir/$_asset" || { rm -rf "${_stage_dir:?}"; die "Failed to stage $_asset"; }
      fi
    done
    rm -rf "${_stage_dir:?}/plugins"/*/tests 2>/dev/null || true
    chmod +x "$_stage_dir/rnex" || { rm -rf "${_stage_dir:?}"; die "Failed to mark staged rnex executable"; }

    if [ ! -f "$_stage_dir/rnex" ] || [ ! -f "$_stage_dir/lib/core.sh" ]; then
      rm -rf "${_stage_dir:?}"
      die "Staged installation verification failed (missing rnex or lib/core.sh)"
    fi

    if [ -d "$_install_dir" ]; then
      _bak_dir="${_inst_parent}/.rnex-backup.$$"
      rm -rf "${_bak_dir:?}" 2>/dev/null || true
      mv "$_install_dir" "$_bak_dir" || { rm -rf "${_stage_dir:?}"; die "Failed to prepare atomic swap for $_install_dir"; }
    fi
    if ! mv "$_stage_dir" "$_install_dir"; then
      if [ -n "$_bak_dir" ] && [ -d "$_bak_dir" ]; then
        mv "$_bak_dir" "$_install_dir" 2>/dev/null || true
      fi
      rm -rf "${_stage_dir:?}"
      die "Failed to swap staged installation into $_install_dir"
    fi
    [ -n "$_bak_dir" ] && [ -d "$_bak_dir" ] && rm -rf "${_bak_dir:?}" 2>/dev/null || true
  fi

  _installed_cli="$_install_dir/rnex"
  chmod +x "$_installed_cli"
  if [ "$_target_bin" != "$_install_dir" ]; then
    ln -sf "$_installed_cli" "$_target_bin/rnex"
  fi
  ln -sf "$_installed_cli" "$_target_bin/repo-nexus"

  log_ok "Installed 'rnex' and 'repo-nexus' into $_target_bin"
  case ":$PATH:" in
    *":$_target_bin:"*) ;;
    *)
      log_warn "$_target_bin is not in your PATH."
      log_dim "Add it to your shell configuration:"
      log_dim "  export PATH=\"$_target_bin:\$PATH\""
      ;;
  esac
}

# Output current Repo Nexus version from package.json.
cmd_version() {
  printf 'rnex %s\n' "$RNEX_VERSION"
}

# Display complete CLI usage, command catalog, options, and practical examples.
cmd_help() {
  _help_pflags=""
  if command -v list_all_available_plugin_dirs >/dev/null 2>&1; then
    _help_tmp="$(rnex_mktemp_in "${TMPDIR:-/tmp}" ".rnex_help" 2>/dev/null || mktemp)"
    list_all_available_plugin_dirs > "$_help_tmp" 2>/dev/null || true
    while IFS= read -r _hpdir || [ -n "$_hpdir" ]; do
      [ -n "$_hpdir" ] && [ -d "$_hpdir" ] || continue
      _hpname="$(plugin_get_field "$_hpdir" "name" 2>/dev/null || basename "$_hpdir")"
      [ -n "$_hpname" ] || continue
      case " $_help_pflags " in
        *" [--$_hpname] "*) continue ;;
      esac
      _help_pflags="${_help_pflags:+$_help_pflags }[--$_hpname]"
    done < "$_help_tmp"
    rm -f "$_help_tmp"
  fi
  cat <<EOF

  rnex — Repo Nexus CLI  (v$RNEX_VERSION)
  Virtual Meta Repository & Nexus Repository manager for multi-repo AI workspaces (no git submodules).

  USAGE
  rnex [options] <command> [arguments]

  OPTIONS
    -c, --config <file>     Path to $RNEX_CONFIG_FILE (executes in the directory where config lives)
    -H, --ignore-hooks      Skip lifecycle and Git hooks execution (prevents hook recursion)
    -h, --help              Show help information
    -v, --version           Show version

  WORKSPACE & SYSTEM SETUP
    init [-y] [--repos-dir <dir>] [--hooks|--no-hooks]${_help_pflags:+ $_help_pflags} [dir]
                            Initialize a new Repo Nexus workspace (default: AGENTS.md)
    install [dir]           Install rnex & repo-nexus globally into ~/.local/bin (or custom dir)
    sync [-y] [--quiet] [--prune|--no-prune] [--force]
                            Reconcile workspace, plugins, skills, repositories, and compile AI instructions
    status                  Inspect workspace health, active repos, loaded config, git hooks, and plugins (read-only)
    completion <shell>      Generate shell completion script (bash, zsh, fish)

  REPO MANAGEMENT (Single & Workspace-Wide)
    repo <subcommand>       Single-repository operations (add, remove, set, clone, status, exec, list)
      repo add <url> [--name <name>] [--branch <branch>] [--local] [--disabled] [--readonly]
      repo remove <name> [--purge] [-y|--yes]
      repo set <name> [--enable|--disable] [--readonly|--readwrite] [--global|--local]
      repo clone <name>
      repo status <name>
      repo exec <name> <command...>
      repo list
    clone                   Clone all missing enabled repositories declared in rnex.yaml
    exec <command...>       Execute a shell command across all active member repositories
    list                    List all member repositories with clone state & active branch

  PLUGIN MANAGEMENT
    plugin [list]           List available and enabled plugins
    plugin info <name>      Show details of a plugin
    plugin enable [--local] <name>   Enable/install plugin in workspace (scoped to .rnex/plugins/<name>/)
    plugin install [--local] <name>  Alias for plugin enable
    plugin update [name]    Update enabled plugin(s) from source
    plugin disable [--local] <name>  Disable plugin from workspace
    plugin <name> <cmd> [options]    Execute a command exposed by an enabled plugin

  EXAMPLES
    rnex init                                   # Initialize workspace in current folder
    rnex repo add git@github.com:org/api.git    # Register and clone backend repo
    rnex repo set api --disable                 # Disable api repo on local machine (.local.rnex.yaml)
    rnex repo set api --enable --readwrite      # Re-enable and grant readwrite locally
    rnex repo clone api                         # Clone single member repo
    rnex repo status api                        # Show details and git status for api repo
    rnex repo exec api git log -1               # Run command in repos/api
    rnex repo remove api                        # Remove api and delete repos/api directory
    rnex clone                                  # Clone all team repositories defined in rnex.yaml
    rnex exec git status -s                     # Check Git status across all repos
    rnex exec npm test                          # Run tests in all repos
    rnex list                                   # List all member repos and active branches
    rnex status                                 # Inspect workspace configuration and health
    rnex sync                                   # Reconcile all repos, plugins, skills, and AI instructions
    rnex plugin <name> <command>                # Execute a plugin-provided command
    rnex completion zsh                         # Generate Zsh completion script

EOF
}
