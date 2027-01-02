---
name: add-plugin
description: >-
  Add a new built-in Repo Nexus (`rnex`) plugin (AI provider or functional plugin)
  with tests, documentation, template entries, and end-to-end verification using
  the repository's reusable `run_workflow` script.
---

# Add a Built-in Repo Nexus Plugin

Use this skill whenever adding a new built-in plugin under `plugins/<name>/` in Repo Nexus.
It orchestrates parallel plugin authoring, documentation/template updates, E2E verification,
code review, and conditional fixes via `run_workflow`.

## Workflow Script

- Script path: [add_plugin_workflow.py](./scripts/add_plugin_workflow.py)
- Absolute path in this repo: `<workspace>/.agents/skills/add-plugin/scripts/add_plugin_workflow.py`

## How to Run

Call `run_workflow` with `ScriptPath` set to the absolute path of
`.agents/skills/add-plugin/scripts/add_plugin_workflow.py` and pass `Args` describing the plugin.

### Example 1: Declarative AI Provider Plugin

AI provider plugins use Repo Nexus's single manifest-driven provider interface
(`lib/sdk/provider.sh`) with zero custom hook scripts or core `lib/` edits:

```json
{
  "name": "grok",
  "display_name": "xAI Grok",
  "description": "xAI Grok integration (maintains GROK.md instructions and generates user skills in .grok/skills/)",
  "category": "ai-provider",
  "instruction_file": "GROK.md",
  "skill_dir": ".grok/skills",
  "hooks_file": ".grok/hooks/rnex.json",
  "hooks_mode": "standalone",
  "hooks_style": "envelope"
}
```

### Example 2: Functional / Domain Plugin

```json
{
  "name": "my-tool",
  "display_name": "My Tool",
  "description": "Integrates My Tool workflows and CLI commands into Repo Nexus workspaces",
  "category": "functional",
  "config_defaults": {
    "outputFile": "my-tool.json"
  },
  "config_descriptions": {
    "outputFile": "<path> (generated configuration file path)"
  },
  "spec": "Provide plugin.sh with on_sync/on_plugin_disable hooks, a commands/check.sh subcommand, and self-contained unit tests."
}
```

## Parameters (`Args`)

| Key | Type | Required | Default | Description |
| :--- | :--- | :--- | :--- | :--- |
| `name` | string | Yes | — | Plugin ID (`^[a-z0-9][a-z0-9._-]*$`). |
| `display_name` | string | Yes | — | Human-readable plugin name (e.g. `xAI Grok`). |
| `description` | string | Yes | — | One-line `plugin.yaml` description. |
| `category` | string | No | `"ai-provider"` | `"ai-provider"` or `"functional"`. |
| `instruction_file` | string | If `ai-provider` | — | Workspace-relative routing file (e.g. `GROK.md`). Never `AGENTS.md`. |
| `skill_dir` | string | If `ai-provider` | — | Provider user skill/rule directory (e.g. `.grok/skills`). |
| `hooks_file` | string | No | — | Provider hooks JSON target (e.g. `.grok/hooks/rnex.json`). |
| `hooks_mode` | string | No | `"standalone"` | `"standalone"` or `"merge_settings"`. |
| `hooks_style` | string | No | `"envelope"` | `"envelope"`, `"flat"`, or `"dual_command"`. |
| `hooks_version` | int/string | No | — | Optional `"version"` field in standalone hooks JSON (e.g. `1`). |
| `hooks_events` | string | No | PascalCase map | Space-separated `src:dst` event normalization pairs. |
| `ignore_file` | string | No | — | Optional provider un-ignore file (e.g. `.geminiignore`). |
| `ignore_comment` | string | No | — | Comment header for `ignore_file`. |
| `ignore_message` | string | No | — | Creation log message for `ignore_file`. |
| `frontmatter_instruction_file` | string | No | — | Optional secondary frontmatter-guided rule file (like Cursor's `.cursor/rules/rnex-context.mdc`). |
| `spec` | string | No | — | Detailed specification for `functional` plugins. |
| `config_defaults` | object | No | `{}` | Extra `config_defaults` entries for `plugin.yaml`. |
| `config_descriptions` | object | No | `{}` | Extra `config_descriptions` entries for `plugin.yaml`. |
| `extra_notes` | string | No | `""` | Provider-specific nuances or extra instructions. |
| `update_docs` | boolean | No | `true` | Create `docs/plugins/<name>.md` and update VitePress/docs/templates. |
| `run_full_tests` | boolean | No | `true` | Run `./tests/test_cli.sh` and `npm run docs:build`. |
| `overwrite` | boolean | No | `false` | Allow running when `plugins/<name>/` already exists. |

## Key Invariants Enforced by the Workflow

- **Version parity**: Automatically reads `version` from `package.json` at runtime.
- **Plugin-agnostic core**: Never modifies `rnex` or `lib/`.
- **Safe `instruction_file`**: Rejects `AGENTS.md` (disabling a plugin with `instruction_file: AGENTS.md` would strip the core fallback file).
- **POSIX & isolation**: Enforces pure POSIX `/bin/sh` (`#!/bin/sh`, `# shellcheck shell=sh`), LF line endings, and `scripts/check-test-isolation.sh --strict`.
