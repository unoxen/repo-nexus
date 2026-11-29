---
title: GitHub Copilot Plugin
description: GitHub Copilot workspace routing instructions and user skill integration for Repo Nexus.
---

# GitHub Copilot Plugin (`copilot`)

The `copilot` plugin integrates GitHub Copilot with Repo Nexus by projecting workspace routing instructions into `.github/copilot-instructions.md` and user skills into `.github/skills/`.

## Architecture & Integration

GitHub Copilot operates natively within VS Code, Visual Studio, JetBrains, and GitHub.com:
- **Universal Routing (`AGENTS.md`)**: GitHub Copilot natively reads `AGENTS.md` at the workspace root.
- **Custom Instructions (`.github/copilot-instructions.md`)**: When enabled, Repo Nexus injects its non-destructive routing block inside `<!-- REPO-NEXUS:START -->` and `<!-- REPO-NEXUS:END -->`. Custom developer rules outside these markers are strictly preserved.
- **User Skills (`.github/skills/`)**: When `skills: true`, Repo Nexus generates native `SKILL.md` directory bundles (`.github/skills/rnex-<name>/SKILL.md`) with YAML frontmatter, making them automatically discoverable in VS Code and Copilot Chat skill-pickers while redirecting to the underlying agentic skills under `.rnex/skills/` and active plugins.
- **Lifecycle Hooks (`.github/hooks/rnex.json`)**: When `hooks:` is declared, Repo Nexus projects hooks into `.github/hooks/rnex.json` (e.g. mapping `SessionStart` to `sessionStart`). Hooks are strictly opt-in and cleaned up automatically when omitted.

## Configuration

Enable in your `rnex.yaml` manifest file:

```yaml
plugins:
  copilot:
    enabled: true
    skills: true         # Generate user skills in .github/skills/
    hooks:               # Strictly opt-in lifecycle hooks
      SessionStart:
        - "rnex sync --quiet"
```

| Option | Type | Default | Description |
|:---|:---|:---|:---|
| `skills` | boolean | `true` | Generate user skills in `.github/skills/`. |
| `hooks` | map | *(none)* | Strictly opt-in lifecycle hooks projected into `.github/hooks/rnex.json` (e.g. `SessionStart: ["rnex sync --quiet"]`). Cleanly removed when unconfigured. |
| `enabled` | boolean | `true` | Enable or disable the plugin. Overridable in `.local.rnex.yaml`. |

To disable locally without altering team configuration, add to your `.local.rnex.yaml` local manifest file:

```yaml
plugins:
  copilot:
    enabled: false
```

## CLI Management

```bash
# Enable Copilot plugin across workspace
rnex plugin enable copilot

# Inspect Copilot plugin status
rnex plugin info copilot

# Disable Copilot plugin
rnex plugin disable copilot
```
