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

  mkdir -p -- "$_install_dir"
  _install_dir="$(cd -P -- "$_install_dir" 2>/dev/null && pwd -P)" || die "Cannot resolve install directory: $_install_dir"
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
    # Purge non-runtime directories (docs/, editors/) if left over from an older install
    rm -rf "${_install_dir:?}/docs" "${_install_dir:?}/editors"
    cp "$_source_cli" "$_install_dir/rnex"
    [ -f "$_src_root/package.json" ] && cp "$_src_root/package.json" "$_install_dir/package.json"
    for _asset in lib templates plugins skills; do
      if [ -d "$_src_root/$_asset" ]; then
        rm -rf "${_install_dir:?}/$_asset"
        cp -R "$_src_root/$_asset" "$_install_dir/$_asset"
      fi
    done
    rm -rf "${_install_dir:?}/plugins"/*/tests 2>/dev/null || true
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
    init [-y] [--repos-dir <dir>] [--hooks|--no-hooks] [--copilot] [--claude] [--gemini] [--codex] [--cursor] [--windsurf] [--vscode] [--llm-wiki] [dir]
                            Initialize a new Repo Nexus workspace (default: AGENTS.md)
    install [dir]           Install rnex & repo-nexus globally into ~/.local/bin (or custom dir)
    sync [-y] [--quiet]     Reconcile workspace, plugins, skills, repositories, and compile AI instructions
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
