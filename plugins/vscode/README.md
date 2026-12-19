# VS Code Plugin (`vscode`)

Generates and reconciles a VS Code multi-root `<name>.code-workspace` file at the workspace root for enabled, physically present (cloned) member repositories.

## Configuration

Enable the plugin in `rnex.yaml` (and override machine-specific settings in `.local.rnex.yaml`):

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

## Options

| Key | Type | Default | Description |
| :--- | :--- | :--- | :--- |
| `plugins.vscode.enabled` | `boolean` | `false` | Enables or disables the `vscode` plugin lifecycle hooks and `.code-workspace` generation. |
| `plugins.vscode.folders` | `list` | *(omitted — auto-generated)* | Optional custom list of folder path strings or `{ path, name }` objects. When set, completely replaces the auto-generated folder list (atomic replacement across `.local.rnex.yaml` > `rnex.yaml`). |
| `plugins.vscode.codeWorkspace.name` | `string` | `"rnex"` | Base filename for `<name>.code-workspace` at the workspace root. |
| `plugins.vscode.codeWorkspace.includeReadonlyRepos` | `boolean` | `true` | Includes enabled, cloned read-only member repositories when `true`; excludes them when `false`. |
| `plugins.vscode.codeWorkspace.settings` | `object` | `search.exclude` defaults | VS Code `"settings"` object serialized into the `.code-workspace` JSON file (atomic replacement across `.local.rnex.yaml` > `rnex.yaml`). |
