# Changelog

All notable changes to Repo Nexus (`rnex`) are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Breaking Changes
- **Removed Top-Level `codeWorkspace` Manifest Key & `--code-workspace` CLI Flag**:
  - VS Code / Cursor `.code-workspace` generation has been extracted out of `rnex` core (`lib/ai.sh`, `lib/yaml.sh`, `lib/commands/init.sh`) into the built-in scoped `vscode` plugin (`plugins/vscode/`).
  - Legacy top-level `codeWorkspace` / `code_workspace` keys in `rnex.yaml` or `.local.rnex.yaml` now fail fast during `rnex sync`, `rnex status`, `rnex clone`, and `rnex repo clone` with a migration error.
  - The default generated workspace filename is now `rnex.code-workspace` (`plugins.vscode.codeWorkspace.name: "rnex"`), replacing the previous `<workspaceDir>.code-workspace` fallback.
  - **Migration (Before -> After):**
    ```yaml
    # BEFORE (no longer supported)
    codeWorkspace:
      enabled: true
      name: "my-workspace"
      settings:
        search.exclude:
          "**/node_modules": true
          "**/.git": true
          "**/.rnex": true
    ```
    ```yaml
    # AFTER (scoped vscode plugin)
    plugins:
      vscode:
        enabled: true
        codeWorkspace:
          enabled: true
          name: "my-workspace"        # Optional; defaults to "rnex" (rnex.code-workspace)
          includeReadonlyRepos: true  # Optional; set false to exclude readonly repos
          settings:
            search.exclude:
              "**/node_modules": true
              "**/.git": true
              "**/.rnex": true
    ```
    Replace `rnex init --code-workspace` with `rnex init --vscode` (or run `rnex plugin enable vscode` in an existing workspace).

### Added
- **Built-In Scoped `vscode` Plugin (`plugins/vscode/`)**:
  - Generates `<name>.code-workspace` (default: `rnex.code-workspace`) via `plugins.vscode.codeWorkspace` with atomic writes and deterministic JSON escaping.
  - Strictly includes only enabled member repositories (`enabled: true`), skipping disabled repositories (`enabled: false`), and supports excluding read-only repositories via `includeReadonlyRepos: false`.
  - Supports two-level `.local.rnex.yaml` overrides (`enabled`, `name`, `includeReadonlyRepos` independently; `settings` full-replacement semantics), fail-fast schema validation, and dynamic `.gitignore` ownership with automatic cleanup on rename or disable.

## [0.10.2] - 2026-11-17

### Added
- **LLM Wiki Forced Re-Ingestion (`rnex plugin llm-wiki ingest --force` / `-f`)**:
  - Added `--force` (`-f`) flag to `rnex plugin llm-wiki ingest` to rebuild existing catalog entries from their authoritative source files, re-route entries across B-Tree sub-shards when titles change, and skip unchanged entries without mutating `log.md`.
- **LLM Wiki Shallow Lint Mode (`rnex plugin llm-wiki lint --shallow`)**:
  - Added `--shallow` option to `rnex plugin llm-wiki lint` to validate only links and B-Tree shard structure without reading source document content.

### Changed
- **LLM Wiki Deep Content Validation by Default**:
  - `rnex plugin llm-wiki lint` now validates and auto-heals stale document headers and summaries against their authoritative workspace source files by default, ensuring zero stale wiki catalog entries remain.

### Removed
- **LLM Wiki Deprecated CLI Flags**:
  - Removed `--file` (`-f`) and `--source` (`-s`) from `rnex plugin llm-wiki ingest`; positional `<path>` automatically detects files, directories, and glob patterns, and `-f` is now the short alias for `--force`.
  - Removed unused `--strict` flag from `rnex plugin llm-wiki lint`.

## [0.8.34] - 2026-11-06

### Added
- **LLM Wiki B-Tree & Sorted TSV Property Graph Architecture**:
  - Implemented 2-level B-Tree sharded index (`_index/*.md`) and plain-text sorted TSV property graph (`_graph/nodes.tsv`, `edges_out.tsv`, `edges_in.tsv`) maintaining strict `LC_ALL=C` collation order.
  - Implemented \(O(\log N)\) binary search prefix query engine (`rnex plugin llm-wiki search <prefix>`) using BSD `look` with POSIX `awk` early-exit fallback.
  - Added ego-subgraph traversal CLI command (`rnex plugin llm-wiki graph <node_id> [--depth 1|2]`) displaying node metadata, 1-hop outbound dependencies, and 1-hop inbound backlinks.
  - Added deterministic full graph and index compilation command (`rnex plugin llm-wiki index --rebuild`) maintaining a bounded \(\le 80\) line ceiling on `wiki/index.md`.
  - Added automatic B-Tree shard splitting when domain partitions exceed `btree_shard_max_entries` (e.g. splitting `concepts.md` into `concepts-a-m.md` and `concepts-n-z.md`).

### Removed
- **Total Eradication of Legacy `hot.md`**:
  - Permanently removed `hot.md` orientation cache across templates, commands, lifecycle hooks, and AI instruction generators in favor of deterministic B-Tree routing and `tail -n 20 _log.md`.
  - Added automatic legacy `hot.md` cleanup with audit trail entries recorded in `wiki/_log.md` during `init`, `ingest`, `index`, and `lint` operations.

## [0.8.1] - 2026-10-25

### Added
- **Deterministic `git:` (`ignore` & `hooks`) Configuration Schema**:
  - Replaced legacy `git_hooks` with a unified `git:` configuration block.
  - Added declarative `git.ignore` list specifying custom ignore patterns reconciled into `.gitignore`.
  - Enforced safe, directory-only recursive ignore rules (`**/.rnex*/`, `**/rnex*/`, `repos/`) with trailing slashes, preventing accidental exclusion of the root `rnex` executable or `rnex.yaml`.
  - Added `git.hooks.<hook_name>` mapping Git events (`post-merge`, `post-checkout`, `pre-commit`, `pre-push`) to sequential command lists.
- **Formalized `rnex_hooks:` Lifecycle Engine**:
  - Added top-level `rnex_hooks:` mapping 18 workspace lifecycle events (`before_init`, `after_init`, `before_sync`, `after_sync`, `before_clone`, `after_clone`, `before_repo_add`, `after_repo_add`, `before_repo_remove`, `after_repo_remove`, `before_repo_set`, `after_repo_set`, `before_plugin_enable`, `after_plugin_enable`, `before_plugin_disable`, `after_plugin_disable`, `before_plugin_command`, `after_plugin_command`, `before_exec`, `after_exec`) to sequential command lists.
  - Added re-entrancy protection guard (`RNEX_HOOK_ACTIVE`) and exported hook execution environment variables.
- **Unified Single-Repository CLI Operations (`rnex repo`)**:
  - Namespaced all single-repository operations under `rnex repo`:
    - `rnex repo add <url> [--name <name>] [--branch <branch>] [--local] [--disabled] [--readonly]`
    - `rnex repo remove <name> [--purge] [-y|--yes]`
    - `rnex repo set <name> [--enable|--disable] [--readonly|--readwrite] [--global|--local]`
    - `rnex repo clone <name>`, `rnex repo status <name>`, `rnex repo exec <name> <cmd...>`, `rnex repo list`
- **Permanent AI Context Routing Across All 7 Providers**:
  - Ensured routing instruction blocks are permanently maintained in `AGENTS.md`, `CLAUDE.md`, `GEMINI.md`, `CODEX.md`, `.cursorrules`, `.windsurfrules`, and `.github/copilot-instructions.md` without stripping or deletion when plugins are disabled.
- **Extensible Plugin Command Engine**:
  - Added `rnex plugin <name> <command> [options...]` dispatcher (with shorthand fallback `rnex plugin <cmd>`).
  - Added command discovery and formatted tree branches in `rnex plugin list`.
  - Bound execution to `before_plugin_command` and `after_plugin_command` lifecycle hooks.
- **LLM Wiki Subcommands & Config Cleanup**:
  - Defaulted `wiki_dir` to `wiki` at workspace root and removed legacy `lint_trigger` and `notify_on_changes`.
  - Shipped `rnex plugin llm-wiki ingest [options]` and `rnex plugin llm-wiki lint [options]`.
- **Documentation Site Overhaul (GitHub Pages / VitePress)**:
  - Responsive full-width layout with `--vp-layout-max-width: 100%`.
  - Always-visible left sidebar across all documentation pages (including Welcome via `layout: doc`).
  - Added desktop hide/show sidebar toggle button (`SidebarToggle.vue`) in the top-right navbar persisting preference in `sessionStorage`.
  - Restructured site into 5 clean top-level sections with dropdown menus on all navbar items: **Introduction**, **Documentation**, **Reference**, **Plugins**, and **FAQ**.
  - Configured `vitepress-plugin-mermaid` to natively render the RNEX architecture flowchart.

### Removed
- **Obsolete Commands**: Permanently removed `rnex upgrade`, `rnex update`, `rnex rnex-dir`, `rnex hooks`, `rnex enable`, `rnex disable`, and `rnex readonly`.
- **Legacy Flags**: Removed `rnex status --fix` in favor of `rnex sync`.

---

## [0.8.0] - 2026-10-24

### Added
- OpenAI Codex AI provider plugin (`codex`) maintaining `CODEX.md` and `.codex/skills/`.
- Read-only member repository mode (`readonly: true`) for reference repositories.
- Lazy, on-demand member `.rnex/` directory model.

---

## [0.7.0] - 2026-10-15

### Added
- Decoupled two-tier skills architecture: core agentic skills in `toolkit/skills/` and domain plugin skills in `toolkit/plugins/<plugin>/skills/`.
- Dual-format User Skill generator emitting `SKILL.md` bundles for Claude, Copilot, Codex, Gemini, and flat rule files for Cursor and Windsurf.
- Multi-source intake configuration (`sources`) supporting directory paths and recursive globs for the LLM Wiki plugin.
- Event-driven auto-sync engine with checksum-based drift detection (`.rnex/sync_stamp`).

---

## [0.6.0] - 2026-10-11

### Added
- Initial VitePress documentation site for GitHub Pages deployment.
- Universal `AGENTS.md` standard with non-destructive delimited merging.
- Two-level configuration model (`rnex.yaml` team manifest and `.local.rnex.yaml` workstation overrides).

---

## [0.5.0] - 2026-10-08

### Added
- Modular library architecture in pure POSIX `/bin/sh` (`lib/core.sh`, `lib/workspace.sh`, `lib/yaml.sh`, `lib/repos.sh`, `lib/plugins.sh`, `lib/ai.sh`, `lib/hooks.sh`).
- Cross-repository batch execution engine (`rnex exec <command...>`).
- Declarative Git hook wrappers in `.git/hooks/*`.
