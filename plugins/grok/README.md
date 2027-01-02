# xAI Grok Plugin for Repo Nexus

A built-in Repo Nexus plugin providing instructions, skill mirroring, and lifecycle hooks integration for xAI Grok CLI / Grok Build.

## Capabilities

1. **Instructions Integration**: Generates and maintains `GROK.md` with Repo Nexus routing instructions while preserving custom instructions outside delimiters.
2. **User Skills Generation**: Standardized Repo Nexus core skills and active plugins' skills are mirrored as zero-logic User Skill pointers (`rnex-<name>/SKILL.md`) in `.grok/skills/`.
3. **Lifecycle Hooks Integration**: Projects user-configured hooks from `rnex.yaml` into `.grok/hooks/rnex.json` using native Envelope hooks schema (e.g. `SessionStart`). Strictly opt-in.

## Usage

Enable the plugin across the workspace:
```bash
rnex plugin enable grok
```

Or configure options in `rnex.yaml` or `.local.rnex.yaml`:
```yaml
plugins:
  grok:
    skills: true
    hooks:
      SessionStart:
        - "rnex sync --quiet"
```

## Options

| Option | Type | Default | Description |
|--------|------|---------|-------------|
| `skills` | boolean | `true` | Generate user skills in `.grok/skills/` |
| `hooks` | map | (none) | Configure AI provider lifecycle hooks projected into `.grok/hooks/rnex.json` (e.g. `SessionStart: ["rnex sync --quiet"]`). Strictly opt-in. |
| `enabled` | boolean | `true` | Set to `false` in `.local.rnex.yaml` to override team config |
