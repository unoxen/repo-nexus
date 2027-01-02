---
title: Workspace Lifecycle
description: Detailed guide for initializing, reconciling, inspecting, and managing the Repo Nexus workspace lifecycle.
---

# Workspace Lifecycle

Repo Nexus provides a declarative, deterministic lifecycle for multi-repository workspaces. All workspace state flows from the `rnex.yaml` and `.local.rnex.yaml` manifest files, reconciled through `rnex sync`.

---

## 1. Initialization (`rnex init`)

Initializes a new Repo Nexus Virtual Meta-Repo workspace.

### Syntax
```sh
rnex init [options] [directory]
```

### Options
| Option | Shorthand | Type | Default | Description |
|:---|:---|:---|:---|:---|
| `directory` | | string | `$PWD` | Target directory to initialize. |
| `--yes` | `-y` | boolean | `false` | Non-interactive mode; accepts all defaults automatically. |
| `--hooks` | | boolean | `true` (if git) | Force-enable automated Git hooks setup during initialization. |
| `--no-hooks` | | boolean | `false` | Skip Git hooks configuration during initialization. |
| `--copilot` | | boolean | `false` | Enable GitHub Copilot plugin (`.github/copilot-instructions.md`, `.github/skills/`). |
| `--claude` | | boolean | `false` | Enable Claude Code plugin (`CLAUDE.md`, `.claude/skills/`). |
| `--cursor` | | boolean | `false` | Enable Cursor plugin (`.cursorrules`, `.cursor/rules/`). |
| `--codex` | | boolean | `false` | Enable OpenAI Codex plugin (`CODEX.md`, `.codex/skills/`). |
| `--gemini` | | boolean | `false` | Enable Google Gemini plugin (`GEMINI.md`, `.agents/skills/`). |
| `--grok` | | boolean | `false` | Enable xAI Grok plugin (`GROK.md`, `.grok/skills/`). |
| `--windsurf` | | boolean | `false` | Enable Windsurf plugin (`.windsurfrules`, `.windsurf/rules/`). |
| `--vscode` | | boolean | `false` | Enable VS Code plugin (generates `<name>.code-workspace` via `plugins.vscode.codeWorkspace`). |
| `--llm-wiki` | | boolean | `false` | Enable LLM Wiki plugin (`wiki/`, `docs/`). |
| `--plugin <name>` | | string | | Enable any specified plugin during initialization (repeatable). |

---

## 2. Synchronization & Reconciliation (`rnex sync`)

`rnex sync` is the single reconciliation command in Repo Nexus. It reconciles workspace configuration, skills, plugins, Git ignore rules, Git hook wrappers, and compiles `.rnex/ai-instructions.md`.

### Syntax
```sh
rnex sync [options]
```

### Options
| Option | Shorthand | Type | Default | Description |
|:---|:---|:---|:---|:---|
| `--yes` | `-y` | boolean | `false` | Automatically confirm non-destructive schema upgrades if prompted. |
| `--upgrade` | | boolean | `false` | Explicitly trigger non-destructive configuration and schema upgrade checks. |
| `--quiet` | `-q` | boolean | `false` | Quiet mode; suppresses non-error informational messages (ideal for hooks). |

### Reconciliation Pipeline
1. Validates workspace configuration schema against removed or deprecated keys and declared plugins.
2. Re-verifies `.gitignore` rules from `git.ignore` (ignoring recursive patterns `**/.rnex*`, `**/rnex*`, `<reposDir>/`, while preserving `!rnex.yaml`), and ensures `.ignore` contains `!<reposDir>/*`.
3. Compiles `.rnex/ai-instructions.md` (two-section router with Execution Gate and ordered plugin instructions) and `.rnex/repos-instructions.md` (active member repositories matrix with Path and Mode). Writes single strict directive to top-level provider files (`AGENTS.md`, `CLAUDE.md`, `CODEX.md`, etc.).
4. Syncs core agentic skills from `skills/` to `.rnex/skills/` and generates zero-logic User Skills (`rnex-*`) in active AI provider directories.
5. Re-syncs enabled plugin assets into `.rnex/plugins/` (member repositories remain completely clean with zero `.rnex/` folders).
6. Dispatches workspace lifecycle hooks (`beforeSync`, `afterSync`).
7. Reconciles Git hook dispatchers in `.git/hooks/` against declarative `git.hooks` commands.
8. Runs enabled plugin `afterSync` hooks (for example, regenerating `<name>.code-workspace` via `plugins.vscode`).
9. Updates the checksum stamp in `.rnex/sync_stamp`.

---

## 3. Diagnostics & Health (`rnex status`)

Inspects workspace health and diagnostic information. `rnex status` is **strictly read-only**.

### Syntax
```sh
rnex status
```

### Diagnostics Reported
* Status of meta-repo control files (`.gitignore`, `rnex.yaml`, `AGENTS.md`, `.rnex/ai-instructions.md`).
* Active AI provider instruction files and user skills.
* Enabled plugins, version, and scoped directories.
* Registered member repositories, active branch, read-only status, and clone health.
* Configuration drift warnings if the `rnex.yaml` manifest file has un-synchronized changes.

---

## 4. Multi-Repo Batch Execution (`rnex exec`)

Runs arbitrary shell commands sequentially across every active member repository in `<reposDir>/` (default `./repos/`).

```bash
rnex exec [command...]
```

* Executes in each repository root (`<reposDir>/<name>`).
* Preserves and bubbles the exact exit code of any failing command.
* Sets environment variables: `RNEX_REPO_NAME`, `RNEX_REPO_PATH`, `RNEX_REPO_BRANCH`.
