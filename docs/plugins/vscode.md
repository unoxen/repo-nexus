---
title: VS Code Plugin
description: Generate and reconcile a VS Code multi-root .code-workspace file for enabled member repositories with optional read-only repository filtering and managed .gitignore ownership.
---

# VS Code Plugin

The **`vscode`** plugin generates and reconciles a VS Code multi-root `<name>.code-workspace` file at the workspace root for active member repositories in a Repo Nexus workspace.

All configuration lives exclusively under `plugins.vscode.codeWorkspace`, supporting two-level manifest merging (`.local.rnex.yaml` overriding `rnex.yaml`).

---

## Capabilities

1. **Multi-Root Workspace Generation (`<name>.code-workspace`)**:
   - Generates `rnex.code-workspace` at the workspace root by default (customizable via `plugins.vscode.codeWorkspace.name`).
   - Registers the workspace root (`.`) and enabled member repositories using their resolved relative paths under `reposDir` (or custom `repos.<name>.path`).
   - Writes valid RFC 8259 JSON atomically via staging files strictly encapsulated inside `.rnex/plugins/vscode/`.

2. **Enabled-Only & Read-Only Repository Filtering**:
   - Includes **only** enabled member repositories (`enabled: true`, honoring `.local.rnex.yaml` overrides). Disabled repositories are never added to `folders`.
   - Configurable `includeReadonlyRepos` toggle (`true` by default) controls whether enabled read-only member repositories are included in `folders`.

3. **Dynamic `.gitignore` Ownership & State Cleanup**:
   - Registers only the exact managed `<name>.code-workspace` filename inside the `# REPO-NEXUS:START ... # REPO-NEXUS:END` section of `.gitignore`.
   - Tracks the managed filename in `.rnex/plugins/vscode/.managed_workspace` so renaming `name`, setting `codeWorkspace.enabled: false`, or disabling the plugin cleanly removes stale workspace files and `.gitignore` entries.

4. **Fail-Fast Validation & Security**:
   - Validates `name` against a strict ASCII allowlist (`^[A-Za-z0-9][A-Za-z0-9._-]*$`, rejecting `/`, `\`, `..`, leading dots, whitespace, and control characters).
   - Rejects invalid boolean values and malformed YAML settings before writing any files.
   - Safely JSON-escapes repository names and paths containing spaces, quotes, or backslashes, and refuses to write through destination symlinks.

---

## Enabling the Plugin

### Via CLI

```sh
# Enable across the workspace in rnex.yaml
rnex plugin enable vscode

# Enable locally in .local.rnex.yaml for your workstation only
rnex plugin enable --local vscode
```

Or initialize a new workspace with the `vscode` plugin pre-configured:

```sh
rnex init --vscode
```

---

## Configuration Schema

Configure options under `plugins.vscode.codeWorkspace` in `rnex.yaml` or `.local.rnex.yaml`:

```yaml
plugins:
  vscode:
    enabled: true
    codeWorkspace:
      enabled: true
      name: "rnex"
      includeReadonlyRepos: true
      settings:
        search.exclude:
          "**/node_modules": true
          "**/.git": true
          "**/.rnex": true
```

| Key | Type | Default | Description |
| :--- | :--- | :--- | :--- |
| `plugins.vscode.enabled` | `boolean` | `false` (opt-in plugin) | Enables or disables the `vscode` plugin lifecycle hooks. |
| `plugins.vscode.codeWorkspace.enabled` | `boolean` | `true` (when plugin is enabled) | Controls whether `<name>.code-workspace` is generated and synced. |
| `plugins.vscode.codeWorkspace.name` | `string` | `"rnex"` | Base filename for `<name>.code-workspace` at the workspace root (`.code-workspace` suffix is optional and never duplicated). |
| `plugins.vscode.codeWorkspace.includeReadonlyRepos` | `boolean` | `true` | Controls whether enabled read-only member repositories are included in `folders`. Set to `false` to include only enabled writable repositories. |
| `plugins.vscode.codeWorkspace.settings` | `object` | `search.exclude` defaults | VS Code `"settings"` object serialized into the `.code-workspace` JSON file. When omitted, defaults to excluding `**/node_modules`, `**/.git`, and `**/.rnex`. |

---

## Repository Inclusion Behavior

Entries in the generated `"folders"` array strictly obey both repository `enabled` state and `includeReadonlyRepos`:

| Repo `enabled` | Repo Access Mode | `includeReadonlyRepos: true` | `includeReadonlyRepos: false` |
| :--- | :--- | :--- | :--- |
| `true` | Read-Write (default) | Included | Included |
| `true` | Read-Only (`readonly: true`) | Included | Excluded |
| `false` | Read-Write | Excluded | Excluded |
| `false` | Read-Only | Excluded | Excluded |

---

## Local Workstation Overrides (`.local.rnex.yaml`)

Each scalar key (`enabled`, `name`, `includeReadonlyRepos`) resolves independently (`.local.rnex.yaml` > `rnex.yaml` > default), so you can override machine-specific preferences without duplicating team `settings`:

```yaml
# .local.rnex.yaml
plugins:
  vscode:
    codeWorkspace:
      includeReadonlyRepos: false
```

For `codeWorkspace.settings`, overrides use **atomic block replacement** (no deep merging):
* Defining `settings` in `.local.rnex.yaml` replaces `rnex.yaml` and defaults completely.
* Pass `settings: {}` to emit an empty `"settings": {}` object.

---

## Disabling & Cleanup

To disable `.code-workspace` generation while keeping the plugin registered locally:

```yaml
# .local.rnex.yaml
plugins:
  vscode:
    codeWorkspace:
      enabled: false
```

Or disable the plugin entirely:

```sh
rnex plugin disable vscode
```

Repo Nexus removes the plugin-managed `<name>.code-workspace` file, removes its `.gitignore` entry, and prunes `.rnex/plugins/vscode/` while leaving member repositories untouched.
