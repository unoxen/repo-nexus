---
title: VS Code Plugin
description: Generate and reconcile a VS Code multi-root .code-workspace file for enabled member repositories with optional read-only repository filtering and managed .gitignore ownership.
---

# VS Code Plugin

The **`vscode`** plugin generates and reconciles a VS Code multi-root `<name>.code-workspace` file at the workspace root for enabled, cloned member repositories in a Repo Nexus workspace.

All configuration lives under `plugins.vscode` (`folders` and `codeWorkspace`), supporting two-level manifest merging (`.local.rnex.yaml` overriding `rnex.yaml`).

---

## Capabilities

1. **Multi-Root Workspace Generation (`<name>.code-workspace`)**:
   - Generates `rnex.code-workspace` at the workspace root by default (customizable via `plugins.vscode.codeWorkspace.name`).
   - Registers the workspace root (`.`) and enabled, physically present member repositories using their resolved relative paths under `reposDir` (or custom `repos.<name>.path`).
   - Writes valid RFC 8259 JSON atomically via staging files strictly encapsulated inside `.rnex/plugins/vscode/`.

2. **Enabled-Only, On-Disk & Read-Only Repository Filtering**:
   - Includes **only** member repositories that are both enabled (`enabled: true`, honoring `.local.rnex.yaml` overrides) **and physically present on disk**. Disabled or uncloned/missing repositories are treated as absent and cleanly omitted from `folders`.
   - Configurable `includeReadonlyRepos` toggle (`true` by default) controls whether enabled, cloned read-only member repositories are included in `folders`.

3. **Dynamic `.gitignore` Ownership & State Cleanup**:
   - Registers only the exact managed `<name>.code-workspace` filename inside the `# REPO-NEXUS:START ... # REPO-NEXUS:END` section of `.gitignore`.
   - Tracks the managed filename in `.rnex/plugins/vscode/.managed_workspace` so renaming `name` or disabling the `vscode` plugin cleanly removes stale workspace files and `.gitignore` entries.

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
| `plugins.vscode.enabled` | `boolean` | `false` (opt-in plugin) | Enables or disables the `vscode` plugin lifecycle hooks and `.code-workspace` generation. |
| `plugins.vscode.folders` | `list` | *(omitted — auto-generated)* | Optional list of folder path strings or `{ path, name }` objects. When declared, completely replaces the default workspace root and enabled repository folders (atomic replacement across `.local.rnex.yaml` > `rnex.yaml`). |
| `plugins.vscode.codeWorkspace.name` | `string` | `"rnex"` | Base filename for `<name>.code-workspace` at the workspace root (`.code-workspace` suffix is optional and never duplicated). |
| `plugins.vscode.codeWorkspace.includeReadonlyRepos` | `boolean` | `true` | Controls whether enabled, cloned read-only member repositories are included in `folders`. Set to `false` to include only enabled writable repositories. |
| `plugins.vscode.codeWorkspace.settings` | `object` | `search.exclude` defaults | VS Code `"settings"` object serialized into the `.code-workspace` JSON file. When omitted, defaults to excluding `**/node_modules`, `**/.git`, and `**/.rnex`. |

---

## Repository Inclusion Behavior

Entries in the generated `"folders"` array strictly obey repository `enabled` state, physical directory existence on disk, and `includeReadonlyRepos`:

| Repo `enabled` | On Disk | Repo Access Mode | `includeReadonlyRepos: true` | `includeReadonlyRepos: false` |
| :--- | :--- | :--- | :--- | :--- |
| `true` | Exists | Read-Write (default) | Included | Included |
| `true` | Exists | Read-Only (`readonly: true`) | Included | Excluded |
| `true` | Missing / Uncloned | Any | Excluded | Excluded |
| `false` | Any | Any | Excluded | Excluded |

---

## Custom Folders Override (`plugins.vscode.folders`)

By default, `rnex` populates `"folders"` with the workspace root (`.`) and all enabled, physically present member repositories. To take full control over the folder list, declare `plugins.vscode.folders` in `rnex.yaml` or `.local.rnex.yaml`:

```yaml
plugins:
  vscode:
    enabled: true
    # Concise path list
    folders:
      - "."
      - "repos/backend"
      - "docs"

    # Or structured entries with custom display names
    # folders:
    #   - path: "."
    #     name: "Workspace Root"
    #   - path: "repos/backend"
    #     name: "Backend API"
```

* **Complete Replacement:** When `plugins.vscode.folders` is set, it completely replaces the default auto-generated folder list (including the workspace root and member repositories). Omitting `folders` preserves the default behavior.
* **Mixed Entries:** Concise path strings emit `{ "path": "..." }`, while structured entries emit `{ "name": "...", "path": "..." }` (or `{ "path": "..." }` if `name` is omitted). Both forms can be mixed in the same list.
* **Atomic Precedence (`.local.rnex.yaml` > `rnex.yaml`):** Defining `plugins.vscode.folders` in `.local.rnex.yaml` replaces `rnex.yaml` atomically with no partial merging.
* **Empty List (`folders: []`):** Emits `"folders": []` with a non-fatal warning while preserving `"settings"`.
* **Validation & Warnings:** Object entries missing `path` (or with an empty `path`) fail fast before any files are written. Configured paths that do not exist on disk emit a non-fatal warning and are still included in the generated `.code-workspace` file.

---

## Local Workstation Overrides (`.local.rnex.yaml`)

Each scalar key (`name`, `includeReadonlyRepos`) resolves independently (`.local.rnex.yaml` > `rnex.yaml` > default), so you can override machine-specific preferences without duplicating team `settings`:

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

To disable `.code-workspace` generation on your local workstation only:

```yaml
# .local.rnex.yaml
plugins:
  vscode:
    enabled: false
```

Or run the CLI command (`--local` for `.local.rnex.yaml`, or omit `--local` to disable across the team):

```sh
rnex plugin disable --local vscode
# or
rnex plugin disable vscode
```

Repo Nexus removes the plugin-managed `<name>.code-workspace` file, removes its `.gitignore` entry, and prunes `.rnex/plugins/vscode/` while leaving member repositories untouched.
