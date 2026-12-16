# Changelog

All notable changes to the **Repo Nexus (`rnex`)** VS Code extension are documented in this file.

## [0.0.1] - Unreleased

### Added

- Isolated VS Code extension scaffold (`editors/vscode/`), `esbuild` bundler pipeline, and `.vsix` packaging configuration.
- Fail-fast validated `ConfigService` covering all `rnex.*` extension settings with live configuration reload.
- Secure `CliProcessGateway` using `execFile` / `spawn` with `shell: false`, timeout enforcement, `AbortSignal` cancellation, and secret-redacting `OutputLogger`.
- Debounced, cancellation-safe `StatusService` state machine with Status Bar controller and Nexus Explorer sidebar views (**Member Repositories** and **Plugins & Context**).
- Full Command Palette suite (`rnex.init`, `rnex.clone`, `rnex.sync`, `rnex.status`, `rnex.repo.add`, `rnex.repo.clone`, `rnex.repo.toggleLocal`, `rnex.repo.openInTerminal`, `rnex.repo.revealInExplorer`, `rnex.exec`, `rnex.openManifest`, `rnex.openLocalManifest`, `rnex.openOutput`).
- Bundled JSON Schemas (`schemas/rnex.schema.json` and `schemas/local.rnex.schema.json`) wired via `yamlValidation`.
