# Contributing to Repo Nexus (`rnex`)

Thank you for your interest in contributing to **Repo Nexus**! We welcome contributions that maintain the simplicity, performance, and purity of our zero-dependency Virtual Meta-Repo architecture.

---

## 1. Architecture & Coding Standards

### Pure POSIX Shell Compliance
- All executable code in `./rnex`, `lib/*.sh`, `lib/*/*.sh`, `lib/commands/*.sh`, `scripts/`, `tests/`, and plugin hooks must be strictly **POSIX `/bin/sh` compliant**.
- **Zero Runtime Dependencies**: Never introduce dependencies on external interpreters (Python, Node.js, Ruby, Go) or non-standard binaries. Rely only on standard POSIX system utilities (`awk`, `sed`, `grep`, `cat`, `mkdir`, `cp`, `rm`, `cksum`, `git`).
- Avoid bashisms (such as `[[ ... ]]`, `function foo()`, arrays `arr=(...)`, `<<<`, `source`, `export VAR=val` on non-POSIX shells, or `${var//pattern/replace}`).
- Scripts must explicitly include the POSIX shebang and shellcheck header:
  ```sh
  #!/bin/sh
  # shellcheck shell=sh
  ```

### ShellCheck Linting
All shell scripts must pass [ShellCheck](https://www.shellcheck.net/) with **zero warnings** (install locally with `brew install shellcheck` on macOS or `apt-get install shellcheck` on Debian/Ubuntu):
- **SC2016 (Quoting in single quotes)**: Ensure variables intended for literal output in scripts/heredocs are intentionally quoted, or use double quotes when expansion is expected.
- **SC2129 (Multiple redirections)**: Group consecutive redirections into a single block:
  ```sh
  # Correct (SC2129 compliant):
  {
    printf 'Header\n'
    cat "$body_file"
    printf 'Footer\n'
  } > "$output_file"
  ```
- **SC2115 (Guarded deletion)**: Always guard variable expansions in recursive removals (`rm -rf "${var:?}/subdir"`).
- Run ShellCheck and unit test isolation verification before submitting your pull request:
  ```sh
  shellcheck -s sh rnex lib/*.sh lib/*/*.sh lib/commands/*.sh scripts/*.sh scripts/githooks/* tests/*.sh tests/unit/*.sh tests/smoke/*.sh plugins/*/*.sh plugins/*/*/*.sh
  sh scripts/check-test-isolation.sh --strict
  ```

### Strict Encapsulation & Agnostic Core
- **Encapsulation**: All internal state, compiled context, sync stamps, and installed hooks must reside exclusively in `.rnex/` at the workspace root. Member repositories remain 100% clean and untouched with zero `.rnex/` directories. Never create or leave internal files in the workspace root or member repo source trees.
- **Agnostic Core**: The core `./rnex` binary and core libraries in `lib/` must remain **100% plugin-agnostic**. Never hardcode plugin names, provider-specific prompts, or domain-specific logic into `./rnex`. All domain extensions belong inside `plugins/<name>/`.

---

## 2. Local Development & Testing Setup

### Maintainer Git Hooks
When developing Repo Nexus locally, enable the maintainer Git hooks located in `scripts/githooks/`:
```sh
git config core.hooksPath scripts/githooks
# or via npm:
npm run setup:hooks
```
These maintainer hooks automatically:
- Verify staged commits and ShellCheck compliance.
- Detect version bumps in `package.json` upon commit and generate the matching annotated Git tag (`vX.Y.Z`) automatically via `scripts/githooks/post-commit`.

### Running the Test Suite
Before opening a pull request, run the full automated CLI test suite:
```sh
./tests/test_cli.sh
```
The test suite executes self-contained per-module unit tests (`tests/unit/*.sh` and `plugins/*/tests/test_plugin.sh`) plus the end-to-end integration smoke suite (`tests/smoke/test_smoke.sh`).

You can run individual modular unit suites, plugin suites, or the smoke suite:
```sh
# Run core unit test suites only:
./tests/test_cli.sh core

# Run all plugin unit test suites only:
./tests/test_cli.sh plugins

# Run the E2E smoke suite only:
./tests/test_cli.sh smoke

# Run a specific module by id (see --list-modules):
./tests/test_cli.sh --module yaml
./tests/test_cli.sh --module plugin-claude
./tests/test_cli.sh --module plugin-llm-wiki

# Run a plugin test suite completely standalone:
sh plugins/claude/tests/test_plugin.sh
```

### Adding Tests for New Features & Plugins
- **Core CLI & Engine**: Add self-contained module unit tests to `tests/unit/<module>.sh` (stubbing external `lib/` dependencies so module tests stay isolated) and reserve end-to-end CLI flow assertions for `tests/smoke/test_smoke.sh`.
- **Plugins**: Maintain independent self-contained unit tests inside `plugins/<name>/tests/test_plugin.sh` without importing `lib/` or other plugins.
- **Verification**: Run `./scripts/check-test-isolation.sh --strict` and `./tests/test_cli.sh` to ensure all checks pass cleanly.

### Building Documentation
When building or previewing the VitePress docs from a clean checkout, install Node dev dependencies first:
```sh
npm ci
npm run docs:build
```

---

## 3. Authoring Plugins (`plugins/<name>/` or External Plugins)

Plugins provide specialized agent guidelines, workflows, skills, subagents, and scaffolding templates.

Plugins can be authored directly within Repo Nexus as built-in plugins (`plugins/<name>/`) or maintained externally via per-plugin `path` configurations (`plugins.<name>.path`) in `rnex.yaml` or `.local.rnex.yaml`. For built-in plugins, `version:` in `plugin.yaml` is automatically synchronized with `RNEX_VERSION` in `package.json` by the maintainer pre-commit hook (`scripts/sync-plugin-versions.sh`).

### Directory Structure & Contract
```text
<plugin-dir>/ (e.g. plugins/<name>/ or <external-path>/)
├── plugin.yaml                  # Required: Plugin manifest & configuration schema
├── ai-instructions.md           # Optional: Mandatory AI instructions registered in Section 2
├── README.md                    # Optional: Plugin documentation & recipes
├── instructions/                # Optional: Context documents synced to .rnex/plugins/<name>/instructions/
├── commands/                    # Optional: CLI subcommand scripts (*.sh)
├── hooks/                       # Optional: Lifecycle & Git event hooks
│   ├── before_<cmd>.sh          # Executed before mutating command <cmd>
│   ├── after_<cmd>.sh           # Executed after mutating command <cmd>
│   └── before_plugin_disable.sh # Executed before plugin deactivation
├── rules/                       # Optional: Coding rules (*.md)
├── skills/                      # Optional: Plugin-owned agentic skills (*.md)
├── agents/                      # Optional: Autonomous subagent declarations (*.agent.md)
├── templates/                   # Optional: Functional templates copied during rnex sync
└── tests/                       # Recommended: Independent plugin automated test suite
    └── test_plugin.sh           # Standalone test runner for this plugin
```

### Plugin Manifest (`plugin.yaml`)
```yaml
name: my-plugin
version: 1.0.0
description: Organization guidelines, workflows, and automated hooks
skill_dir: .my-provider/skills
config_defaults:
  custom_option: default_value
  skills: true
config_descriptions:
  custom_option: Description of custom_option
  skills: Generate zero-logic user skill pointers
commands:
  my-cmd: Description of custom plugin command
instructions:
  - instructions/my-guide.md
templates:
  - templates/config.sample:.config-file
```

### Lifecycle Hooks Contract
Plugins can define executable POSIX `/bin/sh` scripts under `hooks/` to intercept mutating CLI commands:
- **Available Commands**: `init`, `install`, `sync`, `repo`, `clone`, `exec`, `plugin`.
- Read-only commands (`status`, `list`, `completion`) bypass lifecycle hooks.
- **Hook Environment Variables**:
  - `RNEX_ROOT`: Absolute path to the workspace root.
  - `RNEX_CONFIG_MERGED`: Path to the merged `rnex.yaml` manifest file.
  - `RNEX_PLUGIN_DIR`: Path to the active plugin directory (`.rnex/plugins/<name>/`).
  - `RNEX_CMD`: Name of the command being executed.
  - `RNEX_ARGS`: Arguments passed to the command.
  - `RNEX_QUIET`: Set to `1` if `--quiet` / `-q` is active, otherwise `0`.

### AI Instructions Contract (`ai-instructions.md`)
When a plugin provides `ai-instructions.md` in its root directory, `rnex sync` automatically registers a mandatory instruction in Section 2 of `.rnex/ai-instructions.md`:
```markdown
N. **Mandatory**: Read and follow `.rnex/plugins/<name>/ai-instructions.md`.
```
The registration order strictly follows the plugin's position in the merged workspace configuration (`rnex.yaml` declaration order, followed by any `.local.rnex.yaml` additions, with disabled plugins filtered out). Stale projections are automatically pruned when the source file is removed.

---

## 4. Authoring Skills (Two-Tier Skills Architecture)

Repo Nexus enforces strict separation of skill ownership across two tiers:

### 1. Core Workspace Agentic Skills (`skills/`)
Core skills provide fundamental meta-repo workflows and workspace automation:
- Placed directly in `skills/<skill-name>.md` (e.g. `clone-sync.md`, `batch-exec.md`, `workspace-status.md`).
- During `rnex sync`, core skills are copied to `.rnex/skills/<skill-name>.md`.
- Never place plugin-specific skills in `skills/` or `.rnex/skills/`.

### 2. Plugin-Owned Agentic Skills (`plugins/<plugin>/skills/`)
Functional plugins encapsulate their own agentic skills:
- Placed in `plugins/<plugin>/skills/<skill-name>.md` (e.g. `ingest.md`, `lint.md`).
- During `rnex sync`, copied exclusively to `.rnex/plugins/<plugin>/skills/<skill-name>.md`.

### 3. User Skill Generator & Plugin Contract API
- **Zero-Logic User Skills**: Generated on the fly in active AI provider directories (`.cursor/rules/`, `.claude/skills/`, `.agents/skills/`, `.codex/skills/`, `.github/skills/`, `.windsurf/rules/`) with mandatory `rnex-` prefix (`rnex-<skill-name>.md` or `rnex-<skill-name>/SKILL.md`). They contain zero operational instructions—only a direct reference link to the underlying agentic skill inside `.rnex/`.
- **Plugin Contract Helper Functions**:
  - `rnex_register_user_skill <skill_name> <target_path_in_rnex> [plugin_name]`: Called in `after_sync.sh` to generate the User Skill pointer across active provider skill directories.
  - `rnex_unregister_user_skill <skill_name> [plugin_name]`: Called in `before_plugin_disable.sh` to remove the User Skill pointer before plugin deactivation.

---

## 5. Commit Conventions & Release Process

### Conventional Commits
Commit messages must follow the [Conventional Commits](https://www.conventionalcommits.org/) specification:
- `feat:` New features or commands
- `fix:` Bug fixes
- `fix(tests):` Test suite fixes and adjustments
- `fix(lint):` Code style and ShellCheck lint fixes
- `feat(githooks):` Maintainer Git hooks enhancements
- `refactor:` Code refactoring without behavior changes
- `docs:` Documentation additions or updates
- `test:` Test additions or restructuring

### Versioning & Release Process
1. **Single Source of Truth**: `package.json` (`version` field) is the single version source of truth for the entire project.
2. When releasing a new version or changing CLI behavior:
   - Increment `version` in `package.json`.
   - Update `CHANGELOG.md` following [Keep a Changelog](https://keepachangelog.com/) standards.
   - Update `README.md` and `docs/reference/cli.md` if command syntax, flags, or configuration options changed.
   - Committing the bumped `package.json` with the maintainer hooks enabled will automatically create the corresponding Git tag `vX.Y.Z`.
