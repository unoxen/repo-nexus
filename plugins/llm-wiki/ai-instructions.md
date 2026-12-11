# LLM Wiki AI Instructions

### LLM Wiki Lookup

Before searching for any information related to the nexus repo or member repos (e.g., text/pattern search, file discovery, symbol lookup, or exploratory file reads), read the wiki starting from `{wikiDir}/{indexFile}` and follow relevant links.

If the wiki does not cover the topic or lacks the required detail, proceed with standard codebase search and file-reading tools.

## Maintenance & Operations

- **Zero Ad-Hoc Edits**: Never edit `{wikiDir}/` shards manually or create ad-hoc files inside `{wikiDir}/`.
- **Ingestion**: Run `rnex plugin llm-wiki ingest` (or shorthand `rnex plugin ingest`) to index missing sources from {sources} into `{wikiDir}/`.
- **Linting & Auto-Healing**: Run `rnex plugin llm-wiki lint` (or shorthand `rnex plugin lint`) to validate shard bounds (root router limit: {btreeRootMaxLines} lines; shard entry limit: {btreeShardMaxEntries} entries), cross-references, and alphabetical sorting inside `{wikiDir}/`.
- **Audit Log**: Maintenance records are tracked in `{wikiDir}/{logFile}` (bounded to {logMaxRecords} records).
- **Agent Skills**: Load `.rnex/plugins/llm-wiki/skills/ingest.md` or `.rnex/plugins/llm-wiki/skills/lint.md` only when performing corresponding wiki tasks.
