# Repo Nexus (`rnex`) for Visual Studio Code

Visual Studio Code integration for [Repo Nexus (`rnex`)](https://github.com/unoxen/repo-nexus) — a lightweight, zero-dependency Virtual Meta Repository and Nexus Repository manager for multi-repo workspaces and shared AI context.

## Plugin vs. Extension

Repo Nexus provides two complementary VS Code components:

| Component | Location | Responsibility |
| :--- | :--- | :--- |
| **Built-in `vscode` Plugin** | `plugins/vscode/` | Pure POSIX CLI plugin that generates and syncs `.code-workspace` multi-root workspace files from `rnex.yaml` / `.local.rnex.yaml`. |
| **VS Code Extension** | `editors/vscode/` | Native IDE extension providing Status Bar health, Nexus Explorer sidebar, Command Palette orchestration, Manifest IntelliSense, and User Settings. |

---

## Installation

### 1. VS Code Marketplace & Open VSX Registry (Recommended)

Works in VS Code, Cursor, Windsurf, and VSCodium. Install via the Extensions view (`unoxen.repo-nexus-vscode`) or CLI:

```sh
code --install-extension unoxen.repo-nexus-vscode
```

### 2. Pre-Built `.vsix` Artifact (GitHub Releases)

Download `repo-nexus-vscode-<version>.vsix` from [GitHub Releases](https://github.com/unoxen/repo-nexus/releases) for air-gapped or enterprise environments:

```sh
code --install-extension repo-nexus-vscode-<version>.vsix
```

### 3. Build & Install from Source (Contributors)

```sh
cd editors/vscode
npm ci
npm run compile
npm run package
code --install-extension repo-nexus-vscode-*.vsix
```

---

## Requirements & First-Run Detection

- Visual Studio Code `1.90.0` or newer.
- [Repo Nexus (`rnex`) CLI](https://unoxen.github.io/repo-nexus/) installed on `PATH` (or configured via `rnex.cliPath`).

The extension activates automatically only when your workspace contains `rnex.yaml`, `.rnex.yaml`, or `.local.rnex.yaml`, or when you invoke any `rnex.*` command. If `rnex` is missing, the Status Bar displays `rnex: CLI missing` and offers one-click setup actions (**Install via npm**, **Copy curl Installer**, or **Set Custom CLI Path**).

---

## Capabilities

### Graceful Status Bar
- **Hidden** in non-Nexus workspaces.
- **Healthy**: `rnex: 4/4 synced` — opens the Quick Status Menu.
- **Attention Needed**: `rnex: 3/4 (1 uncloned, 1 dirty)` — highlights pending actions.
- **Syncing / Refreshing**: animated progress indicator.
- **CLI Missing / Error**: actionable recovery quick-pick and sanitized logs.

### Nexus Explorer (Activity Bar)
- **Member Repositories**: lists merged repos from `rnex.yaml` + `.local.rnex.yaml` with `cloned`, `uncloned`, `dirty`, `disabled (local)`, `readonly`, and branch badges, plus inline actions (**Open in Terminal**, **Reveal in Explorer**, **Toggle Local Enabled**, **Clone Repo**).
- **Plugins & Context**: displays scoped plugins (`.rnex/plugins/`) and quick links to `.rnex/ai-instructions.md`, `.rnex/repos-instructions.md`, `rnex.yaml`, and `.local.rnex.yaml`.

### Command Palette Suite
- `Repo Nexus: Initialize Workspace` (`rnex.init`)
- `Repo Nexus: Clone All Member Repositories` (`rnex.clone`)
- `Repo Nexus: Sync Workspace & AI Context` (`rnex.sync`)
- `Repo Nexus: Refresh & Show Status` (`rnex.status`)
- `Repo Nexus: Add Member Repository` (`rnex.repo.add`)
- `Repo Nexus: Toggle Repository (Local Override)` (`rnex.repo.toggleLocal`)
- `Repo Nexus: Run Batch Command Across Repos` (`rnex.exec`)
- `Repo Nexus: Open Shared Manifest (rnex.yaml)` (`rnex.openManifest`)
- `Repo Nexus: Open Local Manifest (.local.rnex.yaml)` (`rnex.openLocalManifest`)
- `Repo Nexus: Show Output Logs` (`rnex.openOutput`)

### Manifest Schema Validation & IntelliSense
Bundles Draft-07 JSON Schemas (`schemas/rnex.schema.json` and `schemas/local.rnex.schema.json`) via `yamlValidation` for autocomplete, hover docs, and validation when paired with the Red Hat YAML extension.

---

## Extension Settings

| Setting | Type | Default | Description |
| :--- | :--- | :--- | :--- |
| `rnex.cliPath` | `string` | `"rnex"` | Path to the `rnex` executable (validated against path traversal and shell metacharacters). |
| `rnex.status.enabled` | `boolean` | `true` | Show the Repo Nexus status indicator in the Status Bar. |
| `rnex.status.pollIntervalSeconds` | `integer` | `60` | Background status refresh interval in seconds (`0` disables polling; relies on file watchers only). |
| `rnex.status.showCounts` | `boolean` | `true` | Display active/total and dirty repository counts in the Status Bar. |
| `rnex.exec.timeoutSeconds` | `integer` | `120` | Maximum execution timeout in seconds for `rnex exec` and `rnex clone` operations. |
| `rnex.exec.revealOutputOnRun` | `enum` | `"onError"` | Output channel reveal policy: `"always"`, `"onError"`, `"never"`. |
| `rnex.workspace.autoSyncOnManifestSave` | `boolean` | `false` | Automatically run `rnex sync` when `rnex.yaml` or `.local.rnex.yaml` is saved. |
| `rnex.logging.level` | `enum` | `"info"` | Diagnostic log verbosity: `"error"`, `"warn"`, `"info"`, `"debug"`. |

---

## Documentation & Links

- [Documentation](https://unoxen.github.io/repo-nexus/)
- [Source Repository](https://github.com/unoxen/repo-nexus/tree/main/editors/vscode)
- [Issue Tracker](https://github.com/unoxen/repo-nexus/issues)

## License

Licensed under the [Apache License, Version 2.0](https://github.com/unoxen/repo-nexus/blob/main/LICENSE).
