---
title: xAI Grok Plugin
description: Integrate xAI Grok CLI with Repo Nexus, generating zero-logic user skill pointers in .grok/skills/.
---

# xAI Grok Plugin

The **`grok`** plugin integrates xAI Grok CLI (`grok`) and Grok Build into a Repo Nexus Virtual Meta-Repo.

All AI assistants in Repo Nexus share `AGENTS.md` at the workspace root as the single universal source of truth for routing. When enabled, the `grok` plugin maintains routing instructions in `GROK.md` and generates zero-logic User Skill pointers into `.grok/skills/` (e.g. `rnex-clone-sync/SKILL.md`, `rnex-batch-exec/SKILL.md`, `rnex-<plugin>-<skill>/SKILL.md`).

Operational skills, rules, and subagents remain cleanly encapsulated within `.rnex/skills/` and active plugin directories (`.rnex/plugins/<plugin-name>/`).

---

## Capabilities

1. **Zero-Logic User Skills (`.grok/skills/rnex-*/SKILL.md`)**:
   - Generates native `SKILL.md` bundles prefixed with `rnex-` in `.grok/skills/` with YAML frontmatter for Grok CLI skill discovery.
   - Contains zero inline heuristics—redirects Grok directly to the underlying agentic skill protocols inside `.rnex/`.

2. **Native Instruction Support via `GROK.md` & `AGENTS.md`**:
   - xAI Grok CLI natively reads `GROK.md` alongside `AGENTS.md` as its project instruction file.
   - When enabled, the Grok plugin automatically synchronizes Repo Nexus routing instructions to `GROK.md` and `AGENTS.md` inside delimited `<!-- REPO-NEXUS:START -->` and `<!-- REPO-NEXUS:END -->` markers, strictly preserving any custom user instructions outside the markers.

3. **Subagent & Skill Execution**:
   - Core skills reside under `.rnex/skills/`.
   - Plugin skills reside under `.rnex/plugins/<plugin>/skills/`.
   - Subagents reside under `.rnex/agents/` and `.rnex/plugins/<plugin>/agents/` and are invoked as subagents without external mirroring.

4. **Lifecycle Hooks Integration (`.grok/hooks/rnex.json`)**:
   - Projects user-configured hooks from your `rnex.yaml` manifest file into `.grok/hooks/rnex.json` using Grok's native Envelope hook schema (e.g. `SessionStart`).
   - Hooks are strictly opt-in; omitting `hooks` ensures `.grok/hooks/rnex.json` remains clean or is removed when unconfigured.

---

## Enabling the Plugin

### Via CLI

```sh
# Enable across the workspace in rnex.yaml
rnex plugin enable grok

# Enable locally in .local.rnex.yaml for your workstation only
rnex plugin enable --local grok
```

Or initialize a new workspace with xAI Grok integration pre-configured:

```sh
rnex init --grok
```

---

## Configuration Options

Configure options under `plugins.grok` in your `rnex.yaml` or `.local.rnex.yaml` manifest files:

```yaml
plugins:
  grok:
    skills: true         # Generate user skills in .grok/skills/ (default: true)
    hooks:               # Strictly opt-in AI lifecycle hooks
      SessionStart:
        - "rnex sync --quiet"
    enabled: true        # Set to false to disable
```

| Option | Type | Default | Description |
|:---|:---|:---|:---|
| `skills` | boolean | `true` | Generate user skill pointers in `.grok/skills/rnex-*/SKILL.md`. |
| `hooks` | map | *(none)* | Strictly opt-in lifecycle hooks projected into `.grok/hooks/rnex.json` (e.g. `SessionStart: ["rnex sync --quiet"]`). Cleanly removed when unconfigured. |
| `enabled` | boolean | `true` | Enable or disable the plugin. Overridable in `.local.rnex.yaml`. |

---

## Generated Directory Structure

When `grok` is enabled alongside any functional plugin (`<plugin>`), it generates:

```text
my-workspace/
├── AGENTS.md                          # Universal workspace instructions & routing
├── GROK.md                            # Grok-specific instructions
├── .grok/
│   └── skills/                        # Zero-logic User Skill pointers
│       ├── rnex-clone-sync/
│       │   └── SKILL.md
│       ├── rnex-batch-exec/
│       │   └── SKILL.md
│       ├── rnex-workspace-status/
│       │   └── SKILL.md
│       └── rnex-<plugin>-<skill>/
│           └── SKILL.md
├── .rnex/
│   ├── skills/                        # Core workspace agentic skills
│   └── plugins/
│       └── <plugin>/                  # Scoped plugin skills and rules
└── rnex.yaml
```

---

## Disabling & Pruning

To disable the Grok plugin:

```sh
rnex plugin disable grok
```

Repo Nexus automatically performs surgical cleanup:
- Removes auto-generated user skills under `.grok/skills/rnex-*`.
- Removes managed hooks in `.grok/hooks/rnex.json`.
- Removes the managed Repo Nexus routing block from `GROK.md` (preserving any custom user instructions outside the `<!-- REPO-NEXUS:START -->` / `<!-- REPO-NEXUS:END -->` markers, or removing `GROK.md` if empty) and restores `AGENTS.md` when no other provider plugins remain enabled.
- Preserves developer-created custom skills and hooks under `.grok/`.
