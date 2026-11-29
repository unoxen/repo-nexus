---
title: Configuration & Schema
description: Comprehensive specification of the rnex.yaml and .local.rnex.yaml manifest files, precedence rules, schema options, and configuration reconciliation.
---

# Configuration & Schema

Repo Nexus declares workspace configuration across two YAML manifest files: the shared team manifest file (`rnex.yaml`) and the local workstation manifest file (`.local.rnex.yaml`), where **configuration** refers to the settings, schema, and values declared inside them.

## Two-Level Configuration Model

### 1. Team Configuration (`rnex.yaml`)
* **Checked into Git**: Shared workspace manifest file committed for all team members and CI pipelines.
* **Establishes Defaults**: Defines member repositories, baseline plugins, and default branch settings.

### 2. Workstation Overrides (`.local.rnex.yaml`)
* **Gitignored**: Local manifest file never committed to version control.
* **Developer Flexibility**: Enables individual engineers to disable repositories they don't work on, test experimental branches, mount workstation-local external plugins via `plugins.<name>.path`, or activate preferred editor plugins locally without polluting team configuration.

### Merging Precedence
Settings in the local manifest file `.local.rnex.yaml` take precedence over the shared manifest file `rnex.yaml`:
1. If a key is present in `.local.rnex.yaml`, its value overrides the value in `rnex.yaml`.
2. Repositories and plugins are merged by name: disabling a repository in `.local.rnex.yaml` (`enabled: false`) overrides `enabled: true` in `rnex.yaml`, and setting `plugins.<name>.path` in `.local.rnex.yaml` overrides `path` in `rnex.yaml`.

---

## Complete Annotated Manifest (`rnex.yaml`)

```yaml
# Workspace Metadata
version: "1"
name: "acme-platform"
description: "Multi-repo platform workspace and shared AI context"
reposDir: "repos"
codeWorkspace:
  enabled: true
  name: "acme"
  settings:
    search.exclude:
      "**/node_modules": true
      "**/.git": true
      "**/.rnex": true

# Git Integration (Ignore rules & Git hooks)
git:
  ignore:
    - "repos/"
    - "**/.rnex*"
    - "**/rnex*"
    - "!rnex.yaml"
    - "!**/rnex.yaml"
    - "*.log"
    - ".env.local"
  hooks:
    post-merge:
      - "rnex sync --quiet"
    post-checkout:
      - "rnex sync --quiet"
    pre-commit:
      - "rnex plugin llm-wiki lint --shallow"
    pre-push:
      - "rnex plugin llm-wiki lint"

# Lifecycle Hooks (Map of RNEX events to command lists; strictly opt-in)
rnexHooks:
  beforeInit: []
  afterInit:
    - "echo 'Workspace initialized'"
  beforeSync: []
  afterSync:
    - "rnex plugin llm-wiki ingest"
  beforeClone: []
  afterClone:
    - "rnex exec npm install"
  beforeRepoAdd: []
  afterRepoAdd: []
  beforeRepoRemove: []
  afterRepoRemove: []
  beforeRepoSet: []
  afterRepoSet: []
  beforePluginEnable: []
  afterPluginEnable: []
  beforePluginDisable: []
  afterPluginDisable: []
  beforePluginCommand: []
  afterPluginCommand: []
  beforeExec: []
  afterExec: []

# Member Repositories
repos:
  backend:
    url: "git@github.com:acme/backend-api.git"
    branch: "main"
    enabled: true
    readonly: false
    description: "Core Go/PostgreSQL API service"
  frontend:
    url: "https://github.com/acme/web-client.git"
    branch: "develop"
    enabled: true
    readonly: false
    description: "React/TypeScript web application"
  shared-contracts:
    url: "git@github.com:acme/contracts.git"
    branch: "v2"
    enabled: true
    readonly: true
    description: "Read-only OpenAPI & Protobuf schemas"

# Scoped Plugins & AI Providers
plugins:
  # Built-in AI provider plugins (hooks are strictly opt-in)
  claude:
    enabled: true
    skills: true
    hooks:
      SessionStart:
        - "rnex sync --quiet"
  cursor:
    enabled: true
    skills: true
    hooks:
      SessionStart:
        - "rnex sync --quiet"
  codex:
    enabled: true
    skills: true
    hooks:
      SessionStart:
        - "rnex sync --quiet"
  gemini:
    enabled: false
    skills: true
    hooks:
      SessionStart:
        - "rnex sync --quiet"
  windsurf:
    enabled: false
    skills: true
    hooks:
      SessionStart:
        - "rnex sync --quiet"
  copilot:
    enabled: false
    skills: true
    hooks:
      SessionStart:
        - "rnex sync --quiet"

  # External / Custom Plugin (loaded via explicit directory or manifest path)
  acme-workflow:
    enabled: true
    path: "./custom-plugins/acme-workflow"
    skills: true

  # Built-in LLM Knowledge Base plugin
  llm-wiki:
    enabled: true
    wikiDir: ".rnex/wiki"
    sources:
      - "docs"
      - "adr"
      - "repos/**/README.md"
```

---

## Field Specifications

### Root Options

| Field | Type | Default | Description |
|:---|:---|:---|:---|
| `version` | string | `"1"` | Schema version compatibility check. |
| `name` | string | basename | Workspace identifier. |
| `reposDir` | string | `"repos"` | Directory where member repositories are cloned (automatically managed in `.gitignore` and `.ignore`). |
| `codeWorkspace`| object | `{ enabled: false }` | VS Code / Cursor multi-root workspace configuration (`enabled`, optional `name`, optional `settings`). Legacy scalar `codeWorkspace: true\|false` is deprecated. |

### VS Code / Cursor Workspace (`codeWorkspace`)

Configure `.code-workspace` generation using the structured `codeWorkspace` object:

```yaml
codeWorkspace:
  enabled: true
  name: my-workspace          # Optional; omitted uses <workspaceDir>.code-workspace
  settings:                   # Optional; omitted uses built-in defaults, provided replaces entirely
    search.exclude:
      "**/node_modules": true
      "**/.git": true
      "**/.rnex": true
```

| Field | Type | Default | Description |
|:---|:---|:---|:---|
| `codeWorkspace.enabled` | boolean | `false` | Enables or disables `.code-workspace` generation during `rnex sync`. |
| `codeWorkspace.name` | string | `<workspaceDir>` | Optional workspace filename (`.code-workspace` is appended automatically if omitted). Must match `^[A-Za-z0-9][A-Za-z0-9._-]*$` without `..` or path separators. Changing `name` writes the new file; remove any previously named `.code-workspace` file manually if no longer needed. |
| `codeWorkspace.settings` | object | Default `search.exclude` | VS Code `"settings"` JSON object. When omitted from both manifest files, defaults to excluding `**/node_modules`, `**/.git`, and `**/.rnex`. |

**Two-Level Override & Replacement Rules:**
* `codeWorkspace.enabled` and `codeWorkspace.name` resolve independently (`.local.rnex.yaml` > `rnex.yaml`), so you can disable or rename locally without duplicating `settings`.
* `codeWorkspace.settings` uses **full replacement (no merging)**: defining `settings` in `.local.rnex.yaml` completely replaces `rnex.yaml` and defaults; defining `settings` in `rnex.yaml` completely replaces built-in defaults. Pass `settings: {}` to emit an empty `"settings": {}` object.
* **Legacy Deprecation:** Scalar `codeWorkspace: true` / `codeWorkspace: false` remains supported as a fallback for `codeWorkspace.enabled` and logs a deprecation notice during `rnex sync`. Migrate to `codeWorkspace: { enabled: true }` (or the multi-line object form above).

### Git Integration (`git`)

* `git.ignore`: List of directories or file patterns appended to `.gitignore`. Files and directories starting with `.rnex` or `rnex` (`**/.rnex*`, `**/rnex*`) are recursively ignored by default, while `rnex.yaml` (`!rnex.yaml`, `!**/rnex.yaml`) is excluded and tracked.
* `git.hooks`: Map of Git hook names (`post-merge`, `post-checkout`, `pre-commit`, `pre-push`) to lists of shell commands executed when the hook fires.

### Lifecycle Hooks (`rnexHooks`)

Map of workspace lifecycle event names (`beforeSync`, `afterSync`, `afterClone`, etc.) to lists of shell commands executed by the RNEX dispatcher (strictly opt-in, zero defaults).

### Member Repositories (`repos`)

Each key represents a repository name with:
* `url`: Git remote repository clone URL.
* `branch`: Default Git branch to checkout.
* `enabled`: Whether the repository is active and eligible for batch operations (`true` by default).
* `readonly`: When `true`, instructs AI agents and developers that the repository is reference-only.

### Scoped Plugins (`plugins.<name>`)

Plugins provide specialized AI assistant integration, agentic skills, and domain tooling. Configure built-in plugins directly or mount external custom plugins via `plugins.<name>.path`.

| Field | Type | Default | Description |
|:---|:---|:---|:---|
| `plugins.<name>.enabled` | boolean | `false` | Enables or disables the plugin for the workspace (`rnex sync` installs enabled plugins into `.rnex/plugins/<name>/`). |
| **`plugins.<name>.path`** | string | *(built-in)* | **External plugin location.** Relative (to workspace root) or absolute path to an external plugin directory (or its `plugin.yaml` manifest). Overrides built-in `plugins/<name>`. |
| `plugins.<name>.skills` | boolean | `true` | Controls whether AI provider plugins generate user skill/rule pointers (`rnex-*`) for active skills. |
| `plugins.<name>.hooks` | map | *(none)* | Strictly opt-in lifecycle hooks projected into provider manifests (`.claude/settings.json`, `.codex/hooks.json`, `.cursor/hooks.json`, `.gemini/settings.json`, `.github/hooks/rnex.json`, `.windsurf/hooks.json`). Canonical events like `SessionStart` are normalized automatically per provider schema. Cleanly removed when unconfigured. |
| `plugins.<name>.<option>` | any | `config_defaults` | Plugin-specific configuration options defined in the plugin's `plugin.yaml` (e.g., `wikiDir` and `sources` for `llm-wiki`). |

#### External Plugin Resolution (`plugins.<name>.path`)

To mount an external plugin that is not bundled with Repo Nexus, provide an explicit `path:` under the plugin's entry in the `rnex.yaml` or `.local.rnex.yaml` manifest files:

```yaml
# rnex.yaml (team-shared external plugin)
plugins:
  team-standards:
    enabled: true
    path: "./custom-plugins/team-standards"
```

```yaml
# .local.rnex.yaml (local developer workstation override)
plugins:
  # Mount personal workstation tools
  personal-agent:
    enabled: true
    path: "/Users/dev/dotfiles/rnex-plugins/personal-agent"

  # Override team plugin with a local working copy
  team-standards:
    path: "../repos/team-standards"
```

::: tip Path Normalization & Precedence
* **Precedence:** `.local.rnex.yaml` (`plugins.<name>.path`) > `rnex.yaml` (`plugins.<name>.path`) > Built-in `plugins/<name>/`.
* **Path Resolution:** Relative paths are resolved against the workspace root. Both directory paths (`./custom-plugins/team-standards`) and manifest file paths (`./custom-plugins/team-standards/plugin.yaml`) are supported.
* **Auto-Discovery:** When declared with `path:`, external plugins appear in `rnex plugin list` and `rnex plugin info <name>` showing their resolved filesystem location and their manifest's declared version.
:::
