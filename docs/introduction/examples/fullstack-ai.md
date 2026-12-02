---
title: "Example: Full-Stack AI Context Mirroring | Meta Repo & Nexus Repository"
description: Concrete copy-pasteable meta repository (meta repo) and nexus repository (nexus repo) setup for multi-provider AI context synchronization across frontend and backend repos.
head:
  - - meta
    - name: keywords
      content: nexus repository, meta repository, nexus repo, meta repo, ai context mirroring, fullstack multi-repo, rnex
---

# Full-Stack AI Context Mirroring

## Manifest (`rnex.yaml`)

```yaml
version: "1"
name: "fullstack-ai"
reposDir: "./repos"

git:
  ignore:
    - "repos/"
    - "**/.rnex*"
    - "**/rnex*"
    - "!rnex.yaml"
    - "!**/rnex.yaml"
  hooks:
    post-merge:
      - "rnex sync --quiet"

rnexHooks:
  afterSync:
    - "echo 'AI context reconciled across all providers'"

repos:
  frontend:
    url: "git@github.com:acme/web-app.git"
    branch: "main"
    enabled: true
    readonly: false
  backend:
    url: "git@github.com:acme/api-core.git"
    branch: "main"
    enabled: true
    readonly: false

plugins:
  claude:
    skills: true
  cursor:
    skills: true
  codex:
    skills: true
  vscode:
    enabled: true
    codeWorkspace:
      enabled: true
      name: "fullstack"
      includeReadonlyRepos: true
```

## Setup Sequence

```bash
# 1. Initialize workspace with Claude, Cursor, Codex, and VS Code support
rnex init -y --claude --cursor --codex --vscode

# 2. Add frontend and backend services
rnex repo add git@github.com:acme/web-app.git --name frontend
rnex repo add git@github.com:acme/api-core.git --name backend

# 3. Clone repositories
rnex clone

# 4. Synchronize AI routing blocks and proxy skills
rnex sync
```

## Verification

```bash
# Inspect generated routing rules and proxy skills
head -n 25 AGENTS.md
head -n 25 CLAUDE.md
head -n 25 CODEX.md

# Verify provider user skills
ls -la .claude/skills/
ls -la .cursor/rules/
ls -la .codex/skills/
```
