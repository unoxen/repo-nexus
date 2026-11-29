---
title: Git Hooks & Ignore Rules
description: Complete reference for git.hooks and git.ignore configuration, wrapper architecture, and .gitignore reconciliation.
---

# Git Hooks & Ignore Rules

Repo Nexus manages Git integration through the declarative `git:` block in the `rnex.yaml` and `.local.rnex.yaml` manifest files.

---

## Configuration Schema

```yaml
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
```

---

## Git Ignore Management (`git.ignore`)

During `rnex init` and `rnex sync`, Repo Nexus deterministically reconciles a dedicated `# REPO-NEXUS:START` ... `# REPO-NEXUS:END` section inside `.gitignore` while preserving any user-authored rules outside the markers:

1. **Deterministic Recursive Patterns**:
   Generated runtime assets, caches, logs, and internal state are ignored recursively across all directories:
   * `**/.rnex*`
   * `**/rnex*`
   * `<reposDir>/` (default `repos/`)
   * `!rnex.yaml` and `!**/rnex.yaml` (explicitly un-ignored)

   ::: tip Preserve Workspace Manifest via Negation
   By omitting trailing slashes, all files and directories starting with `rnex` or `.rnex` (such as `.rnex/`, `.rnex_history`, `rnex.log`, and the local `rnex` binary) are ignored by default. The workspace manifest file `rnex.yaml` (and nested `**/rnex.yaml`) is explicitly preserved and tracked via Git negation rules (`!rnex.yaml`, `!**/rnex.yaml`).
   :::

2. **Synchronized Custom Patterns**:
   All patterns defined in `git.ignore` (in both the `rnex.yaml` and `.local.rnex.yaml` manifest files) are synchronized into the `# REPO-NEXUS:START` ... `# REPO-NEXUS:END` block in `.gitignore`. Adding, modifying, or removing entries in `git.ignore` updates the managed block on the next `rnex sync`.

3. **Search Tool Un-Ignore (`.ignore`)**:
   Repo Nexus maintains `.ignore` (and `.cursorignore`, `.geminiignore`) with `!<reposDir>/*` so search tools (ripgrep) and AI indexers can navigate member code without Git tracking.

---

## Git Hooks Architecture (`git.hooks`)

### Hook Wrappers (`.git/hooks/*`)
When `git.hooks` is configured, `rnex sync` installs lightweight executable POSIX shell wrappers in `.git/hooks/` (e.g. `.git/hooks/post-merge`, `.git/hooks/pre-commit`).

Each wrapper:
1. Sources `rnex` configuration and libraries.
2. Reads the command list from `git.hooks.<hook-name>` (prioritizing `.local.rnex.yaml` over `rnex.yaml`).
3. Executes each command sequentially, failing fast if any command returns a non-zero exit code.
4. Chains to existing pre-existing Git hooks or `scripts/githooks/` if present.

### Two-Level Precedence
* **Team Defaults**: Configured in the shared manifest file `rnex.yaml`.
* **Workstation Overrides**: Defined in the local manifest file `.local.rnex.yaml`. If `.local.rnex.yaml` contains `git.hooks.<hook-name>`, its command list takes precedence on that machine.
