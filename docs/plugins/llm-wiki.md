---
title: LLM Wiki & Agent Knowledge Plugin
description: Implement the 4 cardinal principles for coding agents and autonomous zero-dependency flat B-Tree LLM Wiki architecture in Repo Nexus.
---

# LLM Wiki & Agent Knowledge Plugin

The **`llm-wiki`** plugin packages agent behavioral principles, multi-repo context engineering standards, and the autonomous **LLM Wiki** knowledge architecture (based on the Karpathy LLM Wiki pattern) for AI coding assistants.

It requires **zero external vector databases, embedding pipelines, or heavy MCP infrastructure** — knowledge is indexed directly in place into a flat B-Tree sharded index (`<wikiDir>/*.md`, configured via `plugins.llm-wiki.wikiDir`), organized by a bounded root router (`<wikiDir>/<indexFile>`, configured via `plugins.llm-wiki.indexFile`), and recorded in a chronological audit log (`<wikiDir>/<logFile>`, configured via `plugins.llm-wiki.logFile`) that AI agents navigate natively.

![LLM Wiki](/llm-wiki.jpeg)

---

## What It Provides

### 1. The 4 Cardinal Principles for Coding Agents (`rules/behavioral.md`)
- **Think Before Coding**: State explicit assumptions, formulate the problem clearly, and evaluate trade-offs before touching code.
- **Simplicity First**: Minimal abstractions, readable implementations, and zero boilerplate bloat. Avoid premature optimization or speculative generalization.
- **Surgical Changes**: Minimize blast radius. Modify only what is strictly necessary, preserve existing comments/docstrings, and produce clean, reviewable diffs.
- **Goal-Driven Execution**: Define upfront verification criteria, write/run automated tests, and review diffs rigorously before completing tasks.

### 2. Multi-Repo Context Engineering & Autonomy (`rules/behavioral.md`)
- Guidelines tailored specifically for multi-repo virtual workspaces:
  - Always read the workspace manifest files (`.local.rnex.yaml` and `rnex.yaml`) first.
  - Respect member repository autonomy (`<reposDir>/<name>/`, configured via `reposDir`).
  - Trigger wiki lookup before searching for nexus or member repository information (rather than on every request): B-Tree Root Router (`<wikiDir>/<indexFile>`) $\to$ Domain Shard (`<wikiDir>/<shard>.md`) $\to$ In-Place Source Document, falling back to standard codebase search and file-reading tools if the wiki lacks coverage.
  - Perform Git commits directly inside individual member repositories.

### 3. Flat Zero-Prefix B-Tree Wiki Architecture
A self-healing, agent-maintained knowledge base structured directly under `<wikiDir>/` (configured via `plugins.llm-wiki.wikiDir`):

- **Authoritative Source Materials**:
  - Unmodified source documents configured via `plugins.llm-wiki.sources` are inspected and indexed directly in place.
  - Zero duplicate file copies and zero symbolic links.
  - Intake sources are fully configurable via `plugins.llm-wiki.sources`.
- **`<wikiDir>/<indexFile>` B-Tree Root Router**:
  - Compact, strictly bounded routing table (maximum allowed lines configured via `plugins.llm-wiki.btreeRootMaxLines`, zero YAML frontmatter) organizing domain shards with key ranges and entry counts.
- **`<wikiDir>/repo-nexus*.md` & `<wikiDir>/repos-*.md` Flat Leaf Shards**:
  - Lexicographically sorted domain leaf pages (`repo-nexus.md`, `repos-<member-repo>.md`, `repos-<member-repo>-<subscope>.md`). Automatically split into alphabetical sub-shards (e.g. `repo-nexus-a-m.md`, `repo-nexus-n-z.md`) when exceeding `plugins.llm-wiki.btreeShardMaxEntries`.
- **`<wikiDir>/<logFile>` Operational Audit Trail**:
  - Shared append-only log recording granular document lifecycle events (`created`, `updated`, `deleted`) and operational summaries when sources are ingested or repaired. Automatically trimmed to `plugins.llm-wiki.logMaxRecords` (default: 1000) by cutting oldest entries first. Inspected with `tail -n 20 <wikiDir>/<logFile>`.

### 4. Standardized Agent Workflows
- **`ingest.md` (Ingestion Protocol)**:
  - Scans workspace documentation configured under `plugins.llm-wiki.sources` and indexes missing sources in place without touching already-indexed entries.
  - Rebalances flat B-Tree leaf shards directly in `<wikiDir>/`, compiles `<wikiDir>/<indexFile>`, and updates `<wikiDir>/<logFile>` when new sources are added.
- **`lint.md` (Integrity Audit Protocol)**:
  - Standalone structural and reference audit without running ingestion or mutating source files.
  - Auto-heals directory structures, links orphan shards, prunes dead references, and re-sorts catalog entries in `LC_ALL=C` order.
  - Enforces zero symbolic links across the `<wikiDir>/` directory.
  - Enforces the maximum allowed lines in `<wikiDir>/<indexFile>`.
  - Conditional audit logging: mutates `<logFile>` only when repairs are made; zero changes on clean runs.

---

## Enabling the Plugin

### Via CLI

```sh
# Enable across the workspace in rnex.yaml
rnex plugin enable llm-wiki

# Enable locally in .local.rnex.yaml for your workstation only
rnex plugin enable --local llm-wiki
```

---

## Configuration Options

Configure options under `plugins.llm-wiki` in the `rnex.yaml` or `.local.rnex.yaml` manifest files:

```yaml
plugins:
  llm-wiki:
    # Directory paths and control files relative to workspace root (defaults shown)
    wikiDir: ".rnex/wiki"       # Directory for curated flat markdown shards (default: .rnex/wiki)
    indexFile: "index.md"       # B-Tree Root Router filename (default: index.md)
    logFile: "log.md"           # Chronological audit log filename (default: log.md)
    logMaxRecords: 1000             # Maximum records in log.md before oldest are pruned (default: 1000)
    btreeRootMaxLines: 80           # Maximum allowed lines in root index.md router (default: 80)
    btreeShardMaxEntries: 100       # Threshold before splitting a B-Tree shard (default: 100)
    recordSummaryMaxLength: 100     # Maximum character length of each wiki record summary (default: 100)
    relativeLinks: "rewrite"        # Link strategy: "rewrite" (default) or "strip"/"delete"
    sources:                        # Intake documents: directories and/or glob patterns
      - docs                        #   directory: all files
      - "repos/**/README.md"        #   recursive glob (quote it); disabled repos are excluded
                                    # A sources list in .local.rnex.yaml replaces this list entirely.
    exclude: []                     # Optional files, directories, and/or glob patterns excluded from sources (default: [])

    # Enable or disable
    enabled: true
```

| Option | Type | Default | Description |
|:---|:---|:---|:---|
| `wikiDir` | string | `".rnex/wiki"` | Directory containing flat markdown shards and router files. |
| `indexFile` | string | `index.md` | B-Tree Root Router filename within `wikiDir`. |
| `logFile` | string | `log.md` | Chronological audit log filename within `wikiDir`. |
| `logMaxRecords` | integer | `1000` | Maximum records in `log.md` before oldest entries are pruned (FIFO rolling window). |
| `btreeRootMaxLines` | integer | `80` | Ceiling on lines allowed in `index.md`. |
| `btreeShardMaxEntries` | integer | `100` | Maximum records allowed per leaf shard (default: 100). All wiki files (excluding `index.md` and `log.md`) strictly enforce this limit; shards exceeding this threshold are automatically and recursively subdivided to arbitrary depths (by letters `a-m`/`n-z`, by first 2 letters `pa-pm`/`pn-pz`, by first 3 letters `paa-pam`/`pan-paz`, etc.). |
| `recordSummaryMaxLength` | integer | `100` | Maximum character length of the summary/content portion (after ` — `) for each wiki record. For Markdown files, reads all headers ordered by level (`#`, then `##`, then `###` and lower) up to this limit. For non-Markdown files matched by `sources`, reads `#` comments up to this limit. Files without readable headers or `#` comments emit only the title link without a summary. |
| `relativeLinks` | string | `"rewrite"` | Handling strategy for relative links in ingested markdown summaries: `"rewrite"` (resolves relative links against source directory to valid paths from wiki, stripping broken links) or `"strip"` / `"delete"` (removes relative link markup, preserving anchor text). External links are always preserved. |
| `sources` | list | `[README.md, docs, "{reposDir}/**/README.md"]` | Intake files, directories, and/or glob patterns relative to workspace root. Overridable in `.local.rnex.yaml`. |
| `exclude` | list | `[]` | Files, directories, and/or glob patterns excluded from `sources` (e.g., `["**/.DS_Store", "docs/.vitepress"]`). Nothing is excluded by default. Overridable in `.local.rnex.yaml`. |
| `enabled` | boolean | `true` | Enable or disable the plugin. Overridable in `.local.rnex.yaml`. |

---

### Intake Sources (`sources`) & Exclusions (`exclude`)

The `sources` and `exclude` settings define where the LLM Wiki discovers and filters files for in-place indexing:

- **Directory Paths (e.g. `docs`, `notes`)**: Repo Nexus recursively scans the directory for all regular files. To exclude subdirectories or build artifacts (such as `docs/.vitepress` or `.DS_Store`), list them in `exclude`.
- **Recursive Globs (e.g. `"repos/**/README.md"`, `"**/.DS_Store"`)**: Pure POSIX `/bin/sh` pattern resolution matches files at arbitrary directory depths. Always quote globs containing `*` in YAML.
- **Exclusion Filtering (`exclude`)**: Accepts the exact same syntax as `sources` (file paths, directory paths, and glob/globstar patterns). Defaults to `[]` (nothing excluded by default).
- **Active Repository Filtering**: Any resolved path located within `<reposDir>/<name>/` (default `repos/<name>/`) is checked against member repository status. If a repository is disabled (`enabled: false`) in `rnex.yaml` or `.local.rnex.yaml`, its files are automatically excluded.
- **Two-Level Configuration Precedence**: If `sources` or `exclude` is declared in the local manifest file `.local.rnex.yaml`, it completely overrides the corresponding list defined in `rnex.yaml`.

---

## Plugin CLI Commands

The `llm-wiki` plugin exposes a streamlined, focused 2-command CLI surface:

### `rnex plugin llm-wiki ingest`

Ingests and indexes authoritative workspace documents and member repository documentation directly in place into flat B-Tree shards in `.rnex/wiki/*.md` (or custom `wikiDir`) and rebalances `index.md`.

Ingestion operates on a **missing-sources-only** basis by default: it inspects already-indexed workspace paths within the wiki shards and skips them, only compiling newly added or unindexed sources. Pass `--force` (`-f`) to re-index already-cataloged documents after modifying headers or summaries.

```sh
# Ingest missing workspace sources and enabled member repos
rnex plugin llm-wiki ingest

# Ingest a specific markdown source file or directory directly in place
rnex plugin llm-wiki ingest docs/architecture.md
rnex plugin llm-wiki ingest docs/

# Force re-index existing wiki entries for a file, directory, or all configured sources
rnex plugin llm-wiki ingest --force docs/architecture.md
rnex plugin llm-wiki ingest -f

# Run quietly
rnex plugin llm-wiki ingest --quiet
```

| Argument / Option | Type | Default | Description |
|:---|:---|:---|:---|
| `<source_path>` | string | *(all configured sources)* | Ingest a single specified markdown file, directory, or glob pattern directly. |
| `--force, -f` | boolean | `false` | Replace existing wiki entries and links for the passed path or configured sources. |
| `--rewrite-links` | boolean | `true` | Rewrite relative links in source summaries to valid paths from wiki. |
| `--strip-links, --delete-links` | boolean | `false` | Strip relative link formatting in source summaries to plain text. |
| `--quiet, -q` | boolean | `false` | Suppress non-essential informational output. |
| `-h, --help` | boolean | `false` | Display command usage and options. |

### Automated Ingestion via Workspace Lifecycle Hooks (Strictly Opt-In)

Repo Nexus enforces a strict **zero-hidden-hooks** architecture: `rnex sync` reconciles workspace state and projects user skills into configured AI assistants, but **never** runs automatic or implicit document ingestion without explicit user declaration.

To execute wiki ingestion automatically at the end of each `rnex sync`, declare the lifecycle hook under `rnexHooks.afterSync` in the `rnex.yaml` or `.local.rnex.yaml` manifest files:

```yaml
# ==============================================================================
# RNEX Lifecycle Hooks (Strictly Opt-In — Zero Defaults)
# ==============================================================================
rnexHooks:
  afterSync:
    - "rnex plugin llm-wiki ingest"

# ==============================================================================
# Workspace Plugins
# ==============================================================================
plugins:
  llm-wiki:
    sources:
      - docs
      - "repos/**/README.md"
```

### `rnex plugin llm-wiki lint`

Standalone content, structural, reference, and sorting audit for the wiki. By default, performs a **deep audit** that validates and auto-heals stale document headers and summaries against their authoritative source files, subdivides oversized shards exceeding `btreeShardMaxEntries` (max 100 records per leaf shard; splits infinitely by letters, first 2 letters, first 3 letters, etc. without error), verifies link targets, checks sorting order (`LC_ALL=C`), asserts zero symbolic links, and verifies the $\le 80$ line ceiling on `index.md`. Pass `--shallow` to validate only links and structure without reading source document content:

```sh
# Deep audit & auto-heal (validates headers, summaries, links, and B-Tree shards)
rnex plugin llm-wiki lint

# Shallow mode: validate only links and structure without reading document content
rnex plugin llm-wiki lint --shallow

# Run quietly
rnex plugin llm-wiki lint --quiet
```

| Option | Type | Default | Description |
|:---|:---|:---|:---|
| `--shallow` | boolean | `false` | Validate only links and B-Tree structure without reading source document content. |
| `--quiet, -q` | boolean | `false` | Suppress non-essential informational output. |
| `-h, --help` | boolean | `false` | Display command usage and options. |

---

## Retrieval Protocol: How AI Agents Query the Wiki

AI coding agents do **not** read the wiki unconditionally on every request. Instead, `.rnex/plugins/llm-wiki/ai-instructions.md` defines a **pre-search lookup trigger**: before searching for any information related to the nexus repo or member repos (such as text/pattern search, file discovery, symbol lookup, or exploratory file reads), the agent reads the wiki starting from `<wikiDir>/<indexFile>` using a deterministic 3-step retrieval protocol without needing vector embeddings or external MCP services:

1. **Step 1 — Root Read**: Read `<wikiDir>/<indexFile>` ($\le$ `btreeRootMaxLines` lines) to locate the target shard file (`repo-nexus*.md` or `repos-<member>*.md`).
2. **Step 2 — Leaf Shard Read**: Follow relevant links to the target shard directly in `<wikiDir>/` to find the exact source file path and summary.
3. **Step 3 — In-Place Access & Fallback**: Read the authoritative source file directly where it resides in the workspace. If the wiki does not cover the topic or lacks the required detail, proceed with standard codebase search and file-reading tools (`grep`, `ripgrep`, file discovery, or symbol lookup).

---

## Automated Git Hooks Integration

Integrate wiki integrity checks into your Git workflow using declarative `git.hooks` configuration in your `rnex.yaml` manifest file:

```yaml
git:
  hooks:
    pre-commit:
      - "rnex plugin llm-wiki lint --shallow"
    post-merge:
      - "rnex sync --quiet"
```

---

## Generated Directory Structure

When `llm-wiki` is enabled, it maintains:

```text
my-workspace/
├── <source_dir>/                    # Configured intake source directory (via plugins.llm-wiki.sources)
│   └── architecture.md
├── <reposDir>/                      # Member repositories (configured via reposDir, inspected in-place)
│   └── <member-repo>/
│       └── README.md
├── <wikiDir>/                       # Configured wiki directory (via plugins.llm-wiki.wikiDir, default: .rnex/wiki)
│   ├── <indexFile>                  # B-Tree Root Router (default: index.md)
│   ├── <logFile>                    # Chronological audit history (default: log.md)
│   ├── repo-nexus.md                # Nexus repo shard (or repo-nexus-a-m.md, etc.)
│   └── repos-<member-repo>.md       # Member repo shard (e.g. repos-backend-apps.md)
├── .rnex/
│   └── plugins/
│       └── llm-wiki/
│           ├── ai-instructions.md
│           ├── instructions/
│           │   └── rnex-wiki-architecture.md
│           ├── rules/
│           │   └── behavioral.md
│           ├── skills/
│           │   ├── ingest.md
│           │   └── lint.md
│           ├── bin/
│           │   ├── ingest.sh
│           │   └── lint.sh
│           └── lib/
│               ├── config.sh
│               ├── utils.sh
│               ├── source_helpers.sh
│               ├── btree_helpers.sh
│               └── lint_helpers.sh
└── rnex.yaml
```

---

## User Skills & Provider Integration

The `llm-wiki` plugin encapsulates its agentic skills in `.rnex/plugins/llm-wiki/skills/`:
- `ingest.md`
- `lint.md`

During `rnex sync`, its `after_sync.sh` lifecycle hook automatically registers zero-logic User Skill pointers (`rnex-llm-wiki-ingest` and `rnex-llm-wiki-lint`) across the configured `<skill_dir>` of all enabled AI provider plugins.

When running `rnex plugin disable llm-wiki`, its lifecycle hook automatically unregisters the User Skills from all active provider skill directories, while keeping user data in `plugins.llm-wiki.wikiDir` and `plugins.llm-wiki.sources` intact.

---

## Disabling the Plugin

```sh
rnex plugin disable llm-wiki
```

When disabled:
- Scoped assets under `.rnex/plugins/llm-wiki/` are cleanly removed.
- **Your data in the configured `plugins.llm-wiki.wikiDir` and `plugins.llm-wiki.sources` paths is preserved 100% intact.** Repo Nexus never deletes user-generated knowledge bases upon plugin disablement.
