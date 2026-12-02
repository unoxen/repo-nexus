---
title: "Example: Multi-Repo Microservices Setup | Meta Repo & Nexus Repository"
description: Concrete copy-pasteable meta repository (meta repo) and nexus repository (nexus repo) setup for multi-repo microservices architectures with Repo Nexus.
head:
  - - meta
    - name: keywords
      content: nexus repository, meta repository, nexus repo, meta repo, microservices, multi-repo architecture, rnex
---

# Multi-Repo Microservices Setup

## Manifest (`rnex.yaml`)

```yaml
version: "1"
name: "acme-microservices"
reposDir: "./repos"

git:
  ignore:
    - "repos/"
    - "**/.rnex*"
    - "**/rnex*"
    - "!rnex.yaml"
    - "!**/rnex.yaml"
    - "*.log"
  hooks:
    post-merge:
      - "rnex sync --quiet"
    post-checkout:
      - "rnex sync --quiet"

rnexHooks:
  afterClone:
    - "rnex exec make setup"
  afterSync:
    - "echo 'Workspace reconciled'"

repos:
  auth-service:
    url: "git@github.com:acme/auth-service.git"
    branch: "main"
    enabled: true
    readonly: false
  billing-service:
    url: "git@github.com:acme/billing-service.git"
    branch: "main"
    enabled: true
    readonly: false
  api-gateway:
    url: "git@github.com:acme/api-gateway.git"
    branch: "main"
    enabled: true
    readonly: false
  shared-contracts:
    url: "git@github.com:acme/shared-contracts.git"
    branch: "v2"
    enabled: true
    readonly: true

plugins:
  claude:
    skills: true
  cursor:
    skills: true
  vscode:
    enabled: true
    codeWorkspace:
      enabled: true
      name: "microservices"
      includeReadonlyRepos: true
```

## Setup Sequence

```bash
# 1. Initialize workspace with the VS Code multi-root workspace plugin
rnex init -y --vscode

# 2. Add member repositories
rnex repo add git@github.com:acme/auth-service.git --name auth-service
rnex repo add git@github.com:acme/billing-service.git --name billing-service
rnex repo add git@github.com:acme/api-gateway.git --name api-gateway
rnex repo add git@github.com:acme/shared-contracts.git --name shared-contracts --readonly

# 3. Clone all member repositories
rnex clone

# 4. Check workspace status
rnex status
```

## Daily Operations

```bash
# Pull changes across all active services
rnex exec git pull --ff-only

# Run integration tests across all microservices
rnex exec make test

# Inspect Git status across all repositories
rnex exec git status -s
```
