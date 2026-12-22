#!/bin/sh
# shellcheck shell=sh
# shellcheck disable=SC2016
# ============================================================================
# File: plugins/llm-wiki/tests/test_plugin.sh
# Architectural Layer: Quality Assurance / Integration Test Automation
# Design Pattern: Test Suite (Template Method)
# Responsibilities:
#   - Validates LLM Wiki plugin manifest, version parity, and strict 2-command CLI.
#   - Asserts zero symbolic links (find wiki -type l) and Windows safety.
#   - Asserts zero redundant wiki/concepts and wiki/repos directories (in-place indexing).
#   - Asserts 100% configured sources coverage directly into flat leaf shards (wiki/*.md).
#   - Asserts complete removal of legacy graph TSVs (nodes.tsv, edges_out.tsv, edges_in.tsv).
#   - Asserts bounded root router (wiki/index.md <= 80 lines) and automatic shard splitting.
#   - Verifies auto-healing legacy purge and strict linting.
#   - Asserts sub-scope shard creation and recursive globstar (**) in-place source ingestion.
# ============================================================================
set -e

[ -n "$DIR" ] && [ -f "$DIR/rnex" ] || DIR="$(cd "$(dirname "$0")/../../.." 2>/dev/null && pwd)"
[ -f "$DIR/rnex" ] || DIR="$(cd "$(dirname "$0")/../../../.." 2>/dev/null && pwd)"
# shellcheck source=tests/test_helper.sh
. "$DIR/tests/test_helper.sh"

TEST_LLM_WIKI_WS="$TEST_TMP/llm-wiki-plugin-ws"
mkdir -p "$TEST_LLM_WIKI_WS"
setup_plugin_test_workspace llm-wiki "$TEST_LLM_WIKI_WS"
cd "$TEST_LLM_WIKI_WS"

_kl_pdir="$TEST_LLM_WIKI_WS/plugins/llm-wiki"

# --------------------------------------------------------------------------
# Test 1: Manifest integrity, version parity, and strict 2-command declaration
# --------------------------------------------------------------------------
run_test "LLM Wiki: manifest integrity, version parity, and 2-command surface"
_cli_ver="$("$TEST_LLM_WIKI_WS/rnex" --version | awk '{print $2}')"
_m_ver="$(awk '/^version:[ ]*/ { sub(/^version:[ ]*/, ""); sub(/[ ]*#.*/, ""); print; exit }' "$_kl_pdir/plugin.yaml")"
[ "$_m_ver" = "$_cli_ver" ] || { fail "Plugin version ($_m_ver) does not match CLI version ($_cli_ver)"; exit 1; }

_yaml_file="$_kl_pdir/plugin.yaml"
# Assert templates are not declared in plugin.yaml
! grep -q 'templates' "$_yaml_file" || { fail "templates should not be in plugin.yaml"; exit 1; }

# Assert flat B-Tree configuration defaults
grep -q 'btreeShardMaxEntries:' "$_yaml_file" || { fail "btreeShardMaxEntries missing in plugin.yaml"; exit 1; }
grep -q 'btreeRootMaxLines:' "$_yaml_file" || { fail "btreeRootMaxLines missing in plugin.yaml"; exit 1; }
grep -q 'recordSummaryMaxLength: 100' "$_yaml_file" || { fail "recordSummaryMaxLength default missing in plugin.yaml"; exit 1; }
grep -q 'exclude: \[\]' "$_yaml_file" || { fail "exclude: [] default missing in plugin.yaml"; exit 1; }
grep -q 'wikiDir: "\.rnex/wiki"' "$_yaml_file" || { fail "wikiDir default missing in plugin.yaml"; exit 1; }
grep -q 'indexFile: "index.md"' "$_yaml_file" || { fail "indexFile default missing in plugin.yaml"; exit 1; }
grep -q 'logFile: "log.md"' "$_yaml_file" || { fail "logFile default missing in plugin.yaml"; exit 1; }

# Assert legacy graph and directory keys are completely purged
! grep -q 'graph_default_depth:' "$_yaml_file" || { fail "graph_default_depth must NOT be in plugin.yaml"; exit 1; }
! grep -q 'graph_dir:' "$_yaml_file" || { fail "graph_dir must NOT be in plugin.yaml"; exit 1; }
! grep -q 'index_dir:' "$_yaml_file" || { fail "index_dir must NOT be in plugin.yaml"; exit 1; }
! grep -q '_index' "$_yaml_file" || { fail "_index must NOT be in plugin.yaml"; exit 1; }
! grep -q '_graph' "$_yaml_file" || { fail "_graph must NOT be in plugin.yaml"; exit 1; }
! grep -q '_log' "$_yaml_file" || { fail "_log must NOT be in plugin.yaml"; exit 1; }

# Assert ONLY ingest and lint are registered under commands:
grep -q '^[ ]*ingest:' "$_yaml_file" || { fail "ingest command missing in plugin.yaml"; exit 1; }
grep -q '^[ ]*lint:' "$_yaml_file" || { fail "lint command missing in plugin.yaml"; exit 1; }
! grep -q '^[ ]*init:' "$_yaml_file" || { fail "init command must NOT be in plugin.yaml commands"; exit 1; }
! grep -q '^[ ]*index:' "$_yaml_file" || { fail "index command must NOT be in plugin.yaml commands"; exit 1; }
! grep -q '^[ ]*graph:' "$_yaml_file" || { fail "graph command must NOT be in plugin.yaml commands"; exit 1; }
! grep -q '^[ ]*search:' "$_yaml_file" || { fail "search command must NOT be in plugin.yaml commands"; exit 1; }

# Assert deprecated public scripts are deleted from bin/, commands/, and lib/
[ ! -e "$_kl_pdir/bin/init.sh" ] || { fail "bin/init.sh still exists"; exit 1; }
[ ! -e "$_kl_pdir/bin/index.sh" ] || { fail "bin/index.sh still exists"; exit 1; }
[ ! -e "$_kl_pdir/bin/search.sh" ] || { fail "bin/search.sh still exists"; exit 1; }
[ ! -e "$_kl_pdir/bin/graph.sh" ] || { fail "bin/graph.sh still exists"; exit 1; }
[ ! -e "$_kl_pdir/commands/init.sh" ] || { fail "commands/init.sh still exists"; exit 1; }
[ ! -e "$_kl_pdir/commands/index.sh" ] || { fail "commands/index.sh still exists"; exit 1; }
[ ! -e "$_kl_pdir/commands/search.sh" ] || { fail "commands/search.sh still exists"; exit 1; }
[ ! -e "$_kl_pdir/commands/graph.sh" ] || { fail "commands/graph.sh still exists"; exit 1; }
[ ! -e "$_kl_pdir/lib/graph_helpers.sh" ] || { fail "lib/graph_helpers.sh still exists"; exit 1; }
[ ! -e "$_kl_pdir/lib/agent_query_helpers.sh" ] || { fail "lib/agent_query_helpers.sh still exists"; exit 1; }

# Assert obsolete options absent
! grep -q "lint_trigger" "$_yaml_file" || { fail "lint_trigger still present in plugin.yaml"; exit 1; }
! grep -q "notify_on_changes" "$_yaml_file" || { fail "notify_on_changes still present in plugin.yaml"; exit 1; }
! grep -q "ingest_member_readmes" "$_yaml_file" || { fail "ingest_member_readmes still present in plugin.yaml"; exit 1; }
! grep -q "hot_file" "$_yaml_file" || { fail "hot_file still present in plugin.yaml"; exit 1; }

# Assert ai-instructions.md exists in plugin root and plugin does not reference specific AI providers
[ -f "$_kl_pdir/ai-instructions.md" ] || { fail "ai-instructions.md missing in llm-wiki root"; exit 1; }
[ -s "$_kl_pdir/ai-instructions.md" ] || { fail "ai-instructions.md is empty in llm-wiki root"; exit 1; }
if grep -En '\.(claude|codex|cursor|gemini|windsurf)/' "$_kl_pdir/README.md" "$_kl_pdir/ai-instructions.md" "$_kl_pdir/rules/behavioral.md" "$_kl_pdir/skills/"*.md 2>/dev/null; then
  fail "llm-wiki plugin docs/skills must not hardcode AI provider directories"; exit 1
fi

# Verify valid YAML parsing if ruby is available
if command -v ruby >/dev/null 2>&1; then
  ruby -ryaml -e 'YAML.load_file(ARGV[0])' "$_yaml_file" || { fail "llm-wiki plugin.yaml is not valid YAML"; exit 1; }
fi
pass

# --------------------------------------------------------------------------
# Test 2: Strict 2-Command Public CLI Surface
# --------------------------------------------------------------------------
run_test "LLM Wiki: strict 2-command public CLI (ingest & lint succeed, init/index/search/graph rejected)"
"$TEST_LLM_WIKI_WS/rnex" init -y --llm-wiki "$TEST_LLM_WIKI_WS" >/dev/null

# 1. Public user command 1: ingest must succeed (exit 0)
(cd "$TEST_LLM_WIKI_WS" && ./rnex plugin llm-wiki ingest >/dev/null) || {
  fail "rnex plugin llm-wiki ingest failed with non-zero exit code"; exit 1;
}

# 2. Public user command 2: lint must succeed (exit 0)
(cd "$TEST_LLM_WIKI_WS" && ./rnex plugin llm-wiki lint >/dev/null) || {
  fail "rnex plugin llm-wiki lint failed with non-zero exit code"; exit 1;
}

# 3. Deprecated subcommands must fail with non-zero exit code
_rc_init=0
(cd "$TEST_LLM_WIKI_WS" && ./rnex plugin llm-wiki init >/dev/null 2>&1) || _rc_init=1
[ "$_rc_init" -eq 1 ] || { fail "rnex plugin llm-wiki init should exit non-zero"; exit 1; }

_rc_index=0
(cd "$TEST_LLM_WIKI_WS" && ./rnex plugin llm-wiki index >/dev/null 2>&1) || _rc_index=1
[ "$_rc_index" -eq 1 ] || { fail "rnex plugin llm-wiki index should exit non-zero"; exit 1; }

_rc_search=0
(cd "$TEST_LLM_WIKI_WS" && ./rnex plugin llm-wiki search "auth" >/dev/null 2>&1) || _rc_search=1
[ "$_rc_search" -eq 1 ] || { fail "rnex plugin llm-wiki search should exit non-zero"; exit 1; }

_rc_graph=0
(cd "$TEST_LLM_WIKI_WS" && ./rnex plugin llm-wiki graph "auth" >/dev/null 2>&1) || _rc_graph=1
[ "$_rc_graph" -eq 1 ] || { fail "rnex plugin llm-wiki graph should exit non-zero"; exit 1; }
pass

# --------------------------------------------------------------------------
# Test 3: Zero-Symlinks & Windows Compatibility Test
# --------------------------------------------------------------------------
run_test "LLM Wiki: zero symlinks in .rnex/wiki/ and zero symbolic links in plugin implementation"
# Assert no symlinks anywhere in .rnex/wiki/
_symlinks="$(find "$TEST_LLM_WIKI_WS/.rnex/wiki" -type l 2>/dev/null || true)"
[ -z "$_symlinks" ] || { fail "Forbidden symlinks found in wiki: $_symlinks"; exit 1; }
[ ! -d "$TEST_LLM_WIKI_WS/wiki" ] || { fail "Legacy ./wiki directory must not be created"; exit 1; }

# Assert no symlink creation in any operational plugin shell script (verify >0 files scanned)
_ln_pat="ln ""-s"
_sh_count="$(find "$DIR/plugins/llm-wiki" -type f -name "*.sh" ! -path "*/tests/*" | wc -l | tr -d ' ')"
[ "$_sh_count" -gt 0 ] || { fail "Test 3 scanned 0 shell scripts in plugins/llm-wiki"; exit 1; }
_ln_matches="$(find "$DIR/plugins/llm-wiki" -type f -name "*.sh" ! -path "*/tests/*" -exec grep -Hn "$_ln_pat" {} + 2>/dev/null || true)"
if [ -n "$_ln_matches" ]; then
  fail "Found forbidden symlink command in plugin implementation: $_ln_matches"; exit 1;
fi
pass

# --------------------------------------------------------------------------
# Test 4: 100% Configured sources Coverage Directly in Flat Leaf Shards
# --------------------------------------------------------------------------
run_test "LLM Wiki: 100% configured sources coverage directly in flat .rnex/wiki/ shards"
TEST_COV_WS="$TEST_TMP/llm-wiki-coverage-ws"
mkdir -p "$TEST_COV_WS"
setup_plugin_test_workspace llm-wiki "$TEST_COV_WS"
cd "$TEST_COV_WS"

mkdir -p "$TEST_COV_WS/docs" "$TEST_COV_WS/repos/service-a/docs"
printf '# Nexus Architecture\nRoot workspace design.\n' > "$TEST_COV_WS/docs/architecture.md"
printf '# Root Readme\nRoot overview.\n' > "$TEST_COV_WS/README.md"
printf '# Root Agents\nUniversal AI agent instructions.\n' > "$TEST_COV_WS/AGENTS.md"

printf '# Service A\nService A overview.\n' > "$TEST_COV_WS/repos/service-a/README.md"
printf '# Service A API\nService A REST endpoints.\n' > "$TEST_COV_WS/repos/service-a/docs/api.md"

cat <<'EOF_COV_YAML' > "$TEST_COV_WS/rnex.yaml"
plugins:
  llm-wiki:
    sources:
      - README.md
      - AGENTS.md
      - docs
      - repos/service-a/README.md
      - repos/service-a/docs/api.md
repos:
  service-a:
EOF_COV_YAML

"$TEST_COV_WS/rnex" init -y --llm-wiki "$TEST_COV_WS" >/dev/null
(cd "$TEST_COV_WS" && ./rnex plugin llm-wiki ingest >/dev/null)

# Verify flat B-Tree shards were created directly under .rnex/wiki/
[ -f "$TEST_COV_WS/.rnex/wiki/repo-nexus.md" ] || { fail ".rnex/wiki/repo-nexus.md missing"; exit 1; }
[ -f "$TEST_COV_WS/.rnex/wiki/repo-nexus-docs.md" ] || { fail ".rnex/wiki/repo-nexus-docs.md missing"; exit 1; }
[ -f "$TEST_COV_WS/.rnex/wiki/repos-service-a.md" ] || { fail ".rnex/wiki/repos-service-a.md missing"; exit 1; }
[ -f "$TEST_COV_WS/.rnex/wiki/repos-service-a-docs.md" ] || { fail ".rnex/wiki/repos-service-a-docs.md missing"; exit 1; }
[ -f "$TEST_COV_WS/.rnex/wiki/index.md" ] || { fail ".rnex/wiki/index.md missing"; exit 1; }
[ -f "$TEST_COV_WS/.rnex/wiki/log.md" ] || { fail ".rnex/wiki/log.md missing"; exit 1; }

# Verify indexed content in flat leaf shards
grep -qi 'readme' "$TEST_COV_WS/.rnex/wiki/repo-nexus.md" || { fail "README missing in repo-nexus.md"; exit 1; }
grep -qi 'agents' "$TEST_COV_WS/.rnex/wiki/repo-nexus.md" || { fail "AGENTS missing in repo-nexus.md"; exit 1; }
grep -qi 'architecture' "$TEST_COV_WS/.rnex/wiki/repo-nexus-docs.md" || { fail "architecture missing in repo-nexus-docs.md"; exit 1; }
grep -qi 'readme' "$TEST_COV_WS/.rnex/wiki/repos-service-a.md" || { fail "service-a README missing in repos-service-a.md"; exit 1; }
grep -qi 'api' "$TEST_COV_WS/.rnex/wiki/repos-service-a-docs.md" || { fail "service-a api missing in repos-service-a-docs.md"; exit 1; }

# Negative assertions: zero legacy ./wiki, zero graph, zero _index wrapper
[ ! -d "$TEST_COV_WS/wiki" ] || { fail "legacy ./wiki exists"; exit 1; }
[ ! -d "$TEST_COV_WS/.rnex/wiki/_graph" ] || { fail "wiki/_graph exists"; exit 1; }
[ ! -d "$TEST_COV_WS/.rnex/wiki/_index" ] || { fail "wiki/_index exists"; exit 1; }
[ ! -e "$TEST_COV_WS/.rnex/wiki/_index.md" ] || { fail "wiki/_index.md exists"; exit 1; }
[ ! -e "$TEST_COV_WS/.rnex/wiki/_log.md" ] || { fail "wiki/_log.md exists"; exit 1; }
[ ! -e "$TEST_COV_WS/.rnex/wiki/hot.md" ] || { fail "wiki/hot.md exists"; exit 1; }
pass

# --------------------------------------------------------------------------
# Test 5: Flat B-Tree Index Validation, Entry Formatting, and Zero TSV Tables
# --------------------------------------------------------------------------
run_test "LLM Wiki: flat B-Tree entry formatting, root router links, and zero TSV tables"
# Verify root index.md table entries link to flat shards
grep -q 'repo-nexus\.md' "$TEST_COV_WS/.rnex/wiki/index.md" || { fail "repo-nexus.md missing from wiki/index.md table"; exit 1; }
grep -q 'repos-service-a\.md' "$TEST_COV_WS/.rnex/wiki/index.md" || { fail "repos-service-a.md missing from wiki/index.md table"; exit 1; }
grep -q 'repos-service-a-docs\.md' "$TEST_COV_WS/.rnex/wiki/index.md" || { fail "repos-service-a-docs.md missing from wiki/index.md table"; exit 1; }

# Verify entry line format: - **[<title>](<rel_link>)** (`<rel_path>`) — <summary>
grep -q '^- \*\*\[.*\](.*)\*\* (`README\.md`) — ' "$TEST_COV_WS/.rnex/wiki/repo-nexus.md" || {
  fail "repo-nexus.md entry formatting invalid: $(cat "$TEST_COV_WS/.rnex/wiki/repo-nexus.md")"; exit 1;
}

# Verify audit log contains ingest entry for actual updates
[ -s "$TEST_COV_WS/.rnex/wiki/log.md" ] || { fail "wiki/log.md is empty"; exit 1; }
grep -q '`ingest`' "$TEST_COV_WS/.rnex/wiki/log.md" || { fail "wiki/log.md missing ingest entry"; exit 1; }

# Record log checksum before idempotent ingest and lint
_log_cksum_before="$(cksum "$TEST_COV_WS/.rnex/wiki/log.md")"

# Re-run ingest with zero missing sources — must NOT update log.md
(cd "$TEST_COV_WS" && ./rnex plugin llm-wiki ingest >/dev/null)
_log_cksum_after_ingest="$(cksum "$TEST_COV_WS/.rnex/wiki/log.md")"
[ "$_log_cksum_before" = "$_log_cksum_after_ingest" ] || {
  fail "ingest modified log.md when zero new sources were ingested"; exit 1;
}

# Run lint — read-only verification must NOT update log.md
(cd "$TEST_COV_WS" && ./rnex plugin llm-wiki lint >/dev/null)
_log_cksum_after_lint="$(cksum "$TEST_COV_WS/.rnex/wiki/log.md")"
[ "$_log_cksum_before" = "$_log_cksum_after_lint" ] || {
  fail "lint modified log.md when no wiki updates occurred"; exit 1;
}

# Assert ZERO TSV property graph files exist anywhere in wiki/
_tsv_files="$(find "$TEST_COV_WS/.rnex/wiki" -name "*.tsv" 2>/dev/null || true)"
[ -z "$_tsv_files" ] || { fail "Found TSV graph files in wiki: $_tsv_files"; exit 1; }
pass

# --------------------------------------------------------------------------
# Test 6: Zero wiki/concepts & wiki/repos Directories; repo-nexus Shard Naming
# --------------------------------------------------------------------------
run_test "LLM Wiki: zero wiki/concepts & wiki/repos; primary shard is repo-nexus; index.md <= 80 lines"
[ ! -d "$TEST_COV_WS/.rnex/wiki/concepts" ] || { fail "Redundant wiki/concepts directory exists"; exit 1; }
[ ! -d "$TEST_COV_WS/.rnex/wiki/repos" ] || { fail "Redundant wiki/repos directory exists"; exit 1; }
[ ! -f "$TEST_COV_WS/.rnex/wiki/concepts.md" ] || { fail "Legacy concepts.md shard exists"; exit 1; }
[ ! -f "$TEST_COV_WS/.rnex/wiki/_index/concepts.md" ] || { fail "Legacy _index/concepts.md shard exists"; exit 1; }
[ -f "$TEST_COV_WS/.rnex/wiki/repo-nexus.md" ] || { fail "wiki/repo-nexus.md shard missing"; exit 1; }

# Verify wiki/index.md is <= 80 lines
_root_lines="$(LC_ALL=C awk 'END { print NR+0 }' "$TEST_COV_WS/.rnex/wiki/index.md")"
[ "$_root_lines" -le 80 ] || { fail "wiki/index.md exceeded 80 lines: $_root_lines"; exit 1; }

# Negative assertions: legacy files and folders must NOT exist
[ ! -e "$TEST_COV_WS/.rnex/wiki/_index.md" ] || { fail "legacy wiki/_index.md exists"; exit 1; }
[ ! -e "$TEST_COV_WS/.rnex/wiki/_log.md" ] || { fail "legacy wiki/_log.md exists"; exit 1; }
[ ! -e "$TEST_COV_WS/.rnex/wiki/hot.md" ] || { fail "legacy wiki/hot.md exists"; exit 1; }
[ ! -d "$TEST_COV_WS/.rnex/wiki/overview" ] || { fail "legacy wiki/overview/ exists"; exit 1; }
[ ! -d "$TEST_COV_WS/.rnex/wiki/entities" ] || { fail "legacy wiki/entities/ exists"; exit 1; }
[ ! -d "$TEST_COV_WS/.rnex/wiki/sources" ] || { fail "legacy wiki/sources/ exists"; exit 1; }
[ ! -d "$TEST_COV_WS/.rnex/wiki/_graph" ] || { fail "legacy wiki/_graph/ exists"; exit 1; }
[ ! -d "$TEST_COV_WS/.rnex/wiki/_index" ] || { fail "legacy wiki/_index/ exists"; exit 1; }

# Root router has Repo Nexus section and Member Repository section
grep -q 'Repo Nexus' "$TEST_COV_WS/.rnex/wiki/index.md" || { fail "Repo Nexus section missing in index.md"; exit 1; }
grep -q 'Member Repository' "$TEST_COV_WS/.rnex/wiki/index.md" || { fail "Member Repository section missing in index.md"; exit 1; }
pass

# --------------------------------------------------------------------------
# Test 7: B-Tree Sharding and Automatic Sub-Shard Splitting on Threshold
# --------------------------------------------------------------------------
run_test "LLM Wiki: B-Tree sharding, automatic shard splitting (a-m / n-z), and root line bounds"
TEST_BTREE_WS="$TEST_TMP/llm-wiki-btree-ws"
mkdir -p "$TEST_BTREE_WS"
setup_plugin_test_workspace llm-wiki "$TEST_BTREE_WS"
cd "$TEST_BTREE_WS"
"$TEST_BTREE_WS/rnex" init -y --llm-wiki "$TEST_BTREE_WS" >/dev/null

cat <<'EOF_BTREE_CFG' > "$TEST_BTREE_WS/rnex.yaml"
plugins:
  llm-wiki:
    wikiDir: wiki
    btreeShardMaxEntries: 5
    sources: [docs]
repos:
EOF_BTREE_CFG

# Create 8 documentation notes under docs/ to exceed the split threshold of 5 (4 in a-m, 4 in n-z)
mkdir -p "$TEST_BTREE_WS/docs"
for _cname in "auth-tokens" "caching" "encryption" "jwt" "networking" "queues" "routing" "security"; do
  cat <<EOF_C > "$TEST_BTREE_WS/docs/${_cname}.md"
# ${_cname}
Detailed explanation of ${_cname} architecture.
EOF_C
done

# Run ingest to compile and split B-Tree shards, then lint to verify integrity
(cd "$TEST_BTREE_WS" && ./rnex plugin llm-wiki ingest >/dev/null)
(cd "$TEST_BTREE_WS" && ./rnex plugin llm-wiki lint >/dev/null)

# Verify repo-nexus-docs shard split into a-m and n-z sub-shards directly in wiki/
[ -f "$TEST_BTREE_WS/wiki/repo-nexus-docs-a-m.md" ] || { fail "repo-nexus-docs-a-m.md missing after split"; exit 1; }
[ -f "$TEST_BTREE_WS/wiki/repo-nexus-docs-n-z.md" ] || { fail "repo-nexus-docs-n-z.md missing after split"; exit 1; }
[ ! -d "$TEST_BTREE_WS/wiki/_index" ] || { fail "wiki/_index directory should not exist"; exit 1; }

# Verify sorted contents in each shard
grep -q "auth-tokens" "$TEST_BTREE_WS/wiki/repo-nexus-docs-a-m.md" || { fail "auth-tokens missing from repo-nexus-docs-a-m.md"; exit 1; }
grep -q "jwt" "$TEST_BTREE_WS/wiki/repo-nexus-docs-a-m.md" || { fail "jwt missing from repo-nexus-docs-a-m.md"; exit 1; }
grep -q "networking" "$TEST_BTREE_WS/wiki/repo-nexus-docs-n-z.md" || { fail "networking missing from repo-nexus-docs-n-z.md"; exit 1; }
grep -q "queues" "$TEST_BTREE_WS/wiki/repo-nexus-docs-n-z.md" || { fail "queues missing from repo-nexus-docs-n-z.md"; exit 1; }

# Verify B-Tree Root routing table reflects sub-shards and is bounded (<= 80 lines)
_bt_root_lines="$(LC_ALL=C awk 'END { print NR+0 }' "$TEST_BTREE_WS/wiki/index.md")"
[ "$_bt_root_lines" -le 80 ] || { fail "Root index.md exceeded 80 lines: $_bt_root_lines"; exit 1; }
grep -q 'repo-nexus-docs-a-m' "$TEST_BTREE_WS/wiki/index.md" || { fail "repo-nexus-docs-a-m missing from root router table"; exit 1; }
grep -q 'repo-nexus-docs-n-z' "$TEST_BTREE_WS/wiki/index.md" || { fail "repo-nexus-docs-n-z missing from root router table"; exit 1; }
pass

# --------------------------------------------------------------------------
# Test 8: Positional File/Directory Ingestion, Error Validation, and Batch Fallback
# --------------------------------------------------------------------------
run_test "LLM Wiki: positional file/directory ingestion, removed --file/--source rejection, and batch fallback"
TEST_SF_WS="$TEST_TMP/llm-wiki-singlefile-ws"
mkdir -p "$TEST_SF_WS"
setup_plugin_test_workspace llm-wiki "$TEST_SF_WS"
cd "$TEST_SF_WS"
"$TEST_SF_WS/rnex" init -y --llm-wiki "$TEST_SF_WS" >/dev/null

mkdir -p "$TEST_SF_WS/raw/sub"
cat <<'EOF_CFG_SF' > "$TEST_SF_WS/rnex.yaml"
plugins:
  llm-wiki:
    wikiDir: wiki
    sources: [raw]
repos:
EOF_CFG_SF
(cd "$TEST_SF_WS" && ./rnex sync -y >/dev/null)

printf '# Document A\nSingle file A architecture.\n' > "$TEST_SF_WS/raw/doc-a.md"
printf '# Document B\nDirectory file B architecture.\n' > "$TEST_SF_WS/raw/sub/doc-b.md"
printf '# Document C\nSingle file C architecture.\n' > "$TEST_SF_WS/raw/doc-c.md"

# Test Case 1: Positional single file ingestion
(cd "$TEST_SF_WS" && ./rnex plugin llm-wiki ingest raw/doc-a.md >/dev/null)
[ -f "$TEST_SF_WS/wiki/repo-nexus-raw.md" ] || { fail "repo-nexus-raw.md missing after single file ingest"; exit 1; }
grep -q 'doc-a' "$TEST_SF_WS/wiki/repo-nexus-raw.md" || { fail "doc-a missing in repo-nexus-raw.md after single file ingest"; exit 1; }

# Test Case 2: Positional directory ingestion (auto-detected without flags)
(cd "$TEST_SF_WS" && ./rnex plugin llm-wiki ingest raw/sub >/dev/null)
grep -q 'doc-b' "$TEST_SF_WS/wiki/repo-nexus-raw.md" || { fail "doc-b missing in repo-nexus-raw.md after directory ingest"; exit 1; }

# Test Case 3: Removed --file / --source flags are rejected with non-zero exit code
_file_flag_err=0
(cd "$TEST_SF_WS" && ./rnex plugin llm-wiki ingest --file raw/doc-c.md >/dev/null 2>&1) || _file_flag_err=1
[ "$_file_flag_err" -eq 1 ] || { fail "Removed --file flag should be rejected with non-zero exit code"; exit 1; }
_src_flag_err=0
(cd "$TEST_SF_WS" && ./rnex plugin llm-wiki ingest --source raw/doc-c.md >/dev/null 2>&1) || _src_flag_err=1
[ "$_src_flag_err" -eq 1 ] || { fail "Removed --source flag should be rejected with non-zero exit code"; exit 1; }

# Test Case 4: Missing file error and exit code non-zero
_missing_err=0
(cd "$TEST_SF_WS" && ./rnex plugin llm-wiki ingest raw/nonexistent.md >/dev/null 2>&1) || _missing_err=1
[ "$_missing_err" -eq 1 ] || { fail "ingest of nonexistent file expected non-zero exit code"; exit 1; }

# Test Case 5: Batch fallback when no file argument is passed
(cd "$TEST_SF_WS" && ./rnex plugin llm-wiki ingest >/dev/null)
grep -q 'doc-c' "$TEST_SF_WS/wiki/repo-nexus-raw.md" || { fail "doc-c missing from repo-nexus-raw.md after batch ingest"; exit 1; }
[ ! -e "$TEST_SF_WS/wiki/hot.md" ] || { fail "hot.md found in single-file test workspace"; exit 1; }
[ -z "$(find "$TEST_SF_WS/wiki" -type l 2>/dev/null || true)" ] || { fail "symlinks found in single-file workspace"; exit 1; }
[ ! -d "$TEST_SF_WS/wiki/_graph" ] || { fail "wiki/_graph found in single-file workspace"; exit 1; }
pass

# --------------------------------------------------------------------------
# Test 9: Standalone linting detects missing files, broken links, orphan shards, and sort violations
# --------------------------------------------------------------------------
run_test "LLM Wiki: standalone linting detects missing files, broken links, orphan shards, and sort violations"
TEST_LINT_WS="$TEST_TMP/llm-wiki-lint-det-ws"
mkdir -p "$TEST_LINT_WS"
setup_plugin_test_workspace llm-wiki "$TEST_LINT_WS"
cd "$TEST_LINT_WS"
"$TEST_LINT_WS/rnex" init -y --llm-wiki "$TEST_LINT_WS" >/dev/null

mkdir -p "$TEST_LINT_WS/docs"
printf '# Doc One\nContent one.\n' > "$TEST_LINT_WS/docs/one.md"
printf '# Doc Two\nContent two.\n' > "$TEST_LINT_WS/docs/two.md"

cat <<'EOF_LINT_CFG' > "$TEST_LINT_WS/rnex.yaml"
plugins:
  llm-wiki:
    sources: [docs]
repos:
EOF_LINT_CFG

(cd "$TEST_LINT_WS" && ./rnex plugin llm-wiki ingest >/dev/null)

# 1. Clean lint passes and does NOT mutate log.md
_log_init_sum="$(cksum < "$TEST_LINT_WS/.rnex/wiki/log.md")"
(cd "$TEST_LINT_WS" && ./rnex plugin llm-wiki lint >/dev/null) || {
  fail "Initial clean lint failed"; exit 1;
}
_log_after_clean="$(cksum < "$TEST_LINT_WS/.rnex/wiki/log.md")"
[ "$_log_init_sum" = "$_log_after_clean" ] || { fail "Clean lint unexpectedly mutated log.md"; exit 1; }

# 2. Orphan shard auto-healing
touch "$TEST_LINT_WS/.rnex/wiki/repo-nexus-orphan.md"
(cd "$TEST_LINT_WS" && ./rnex plugin llm-wiki lint >/dev/null) || {
  fail "Lint failed to auto-heal orphan shard"; exit 1;
}
grep -q "repo-nexus-orphan.md" "$TEST_LINT_WS/.rnex/wiki/index.md" || {
  fail "Orphan shard was not integrated into index.md by lint"; exit 1;
}
_log_after_orphan="$(cksum < "$TEST_LINT_WS/.rnex/wiki/log.md")"
[ "$_log_after_clean" != "$_log_after_orphan" ] || { fail "log.md was not mutated after orphan healing"; exit 1; }

# 3. Missing workspace document reference auto-healing (pruned)
printf -- '- **[Missing](../../docs/nonexistent.md)** (`docs/nonexistent.md`) — Broken.\n' >> "$TEST_LINT_WS/.rnex/wiki/repo-nexus-docs.md"
(cd "$TEST_LINT_WS" && ./rnex plugin llm-wiki lint >/dev/null) || {
  fail "Lint failed on dead workspace reference"; exit 1;
}
! grep -q "nonexistent.md" "$TEST_LINT_WS/.rnex/wiki/repo-nexus-docs.md" || {
  fail "Dead workspace reference was not pruned by lint"; exit 1;
}
_log_after_prune="$(cksum < "$TEST_LINT_WS/.rnex/wiki/log.md")"
[ "$_log_after_orphan" != "$_log_after_prune" ] || { fail "log.md was not mutated after reference pruning"; exit 1; }

# 4. Out-of-order catalog entries auto-healing
printf '# Wiki Index Shard: repo-nexus-docs\n\n- **[Zebra](../../docs/two.md)** (`docs/two.md`) — Two.\n- **[Alpha](../../docs/one.md)** (`docs/one.md`) — One.\n' > "$TEST_LINT_WS/.rnex/wiki/repo-nexus-docs.md"
(cd "$TEST_LINT_WS" && ./rnex plugin llm-wiki lint >/dev/null) || {
  fail "Lint failed to re-sort unsorted entries"; exit 1;
}
# Verify entries in repo-nexus-docs.md are now sorted
LC_ALL=C grep '^- \*\*' "$TEST_LINT_WS/.rnex/wiki/repo-nexus-docs.md" > "$TEST_LINT_WS/sorted.tmp"
LC_ALL=C sort -c "$TEST_LINT_WS/sorted.tmp" || { fail "Entries not in LC_ALL=C sort order after lint"; exit 1; }
rm -f "$TEST_LINT_WS/sorted.tmp"
_log_after_sort="$(cksum < "$TEST_LINT_WS/.rnex/wiki/log.md")"
[ "$_log_after_prune" != "$_log_after_sort" ] || { fail "log.md was not mutated after sort healing"; exit 1; }

# 5. Subsequent clean run does NOT mutate log.md
(cd "$TEST_LINT_WS" && ./rnex plugin llm-wiki lint >/dev/null)
_log_final="$(cksum < "$TEST_LINT_WS/.rnex/wiki/log.md")"
[ "$_log_after_sort" = "$_log_final" ] || { fail "Subsequent clean lint mutated log.md"; exit 1; }
pass

# --------------------------------------------------------------------------
# Test 10: Strict Linting on Structure, Index Bounds, and Invariant Verification
# --------------------------------------------------------------------------
run_test "LLM Wiki: strict linting enforces root router bounds, zero symlinks, and auto-healing"
TEST_STRICT_WS="$TEST_TMP/llm-wiki-strict-ws"
mkdir -p "$TEST_STRICT_WS"
setup_plugin_test_workspace llm-wiki "$TEST_STRICT_WS"
cd "$TEST_STRICT_WS"
"$TEST_STRICT_WS/rnex" init -y --llm-wiki "$TEST_STRICT_WS" >/dev/null
(cd "$TEST_STRICT_WS" && ./rnex plugin llm-wiki ingest >/dev/null)

# Clean lint must succeed
(cd "$TEST_STRICT_WS" && ./rnex plugin llm-wiki lint >/dev/null) || {
  fail "Initial clean lint failed"; exit 1;
}

# Test root router bound violation rejection
cat <<'EOF_STRICT_CFG' > "$TEST_STRICT_WS/rnex.yaml"
plugins:
  llm-wiki:
    btreeRootMaxLines: 2
repos:
EOF_STRICT_CFG

_bound_err=0
(cd "$TEST_STRICT_WS" && ./rnex plugin llm-wiki lint >/dev/null 2>&1) || _bound_err=1
[ "$_bound_err" -eq 1 ] || { fail "lint did not exit non-zero when index.md exceeded btreeRootMaxLines"; exit 1; }

# Restore proper line bounds, plant a symlink in .rnex/wiki/, and verify lint removes it
cat <<'EOF_STRICT_CFG2' > "$TEST_STRICT_WS/rnex.yaml"
plugins:
  llm-wiki:
    btreeRootMaxLines: 80
repos:
EOF_STRICT_CFG2

ln -s "$TEST_STRICT_WS/rnex.yaml" "$TEST_STRICT_WS/.rnex/wiki/prohibited-symlink.md"
[ -L "$TEST_STRICT_WS/.rnex/wiki/prohibited-symlink.md" ] || { fail "Failed to plant test symlink"; exit 1; }
(cd "$TEST_STRICT_WS" && ./rnex plugin llm-wiki lint >/dev/null) || {
  fail "lint failed after restoring valid btreeRootMaxLines and planting symlink"; exit 1;
}
[ ! -L "$TEST_STRICT_WS/.rnex/wiki/prohibited-symlink.md" ] && [ ! -e "$TEST_STRICT_WS/.rnex/wiki/prohibited-symlink.md" ] || {
  fail "lint did not remove prohibited symlink from .rnex/wiki/"; exit 1;
}

# Security & fail-fast boundaries: unsafe wikiDir, invalid numeric threshold, and traversal ingest arg
cat <<'EOF_UNSAFE_WIKI' > "$TEST_STRICT_WS/rnex.yaml"
plugins:
  llm-wiki:
    wikiDir: "../evil-wiki"
repos:
EOF_UNSAFE_WIKI
set +e
(cd "$TEST_STRICT_WS" && ./rnex plugin llm-wiki lint >/dev/null 2>&1)
_unsafe_wiki_rc=$?
set -e
[ "$_unsafe_wiki_rc" -ne 0 ] || { fail "lint unexpectedly succeeded with traversal wikiDir '../evil-wiki'"; exit 1; }

cat <<'EOF_UNSAFE_IDX' > "$TEST_STRICT_WS/rnex.yaml"
plugins:
  llm-wiki:
    indexFile: "../../evil-index.md"
repos:
EOF_UNSAFE_IDX
set +e
(cd "$TEST_STRICT_WS" && ./rnex plugin llm-wiki ingest >/dev/null 2>&1)
_unsafe_idx_rc=$?
set -e
[ "$_unsafe_idx_rc" -ne 0 ] || { fail "ingest unexpectedly succeeded with traversal indexFile '../../evil-index.md'"; exit 1; }
[ ! -e "$TEST_STRICT_WS/evil-index.md" ] || { fail "traversal indexFile wrote file outside wiki root"; exit 1; }

cat <<'EOF_UNSAFE_LOG' > "$TEST_STRICT_WS/rnex.yaml"
plugins:
  llm-wiki:
    logFile: "../../evil-log.md"
repos:
EOF_UNSAFE_LOG
set +e
(cd "$TEST_STRICT_WS" && ./rnex plugin llm-wiki ingest >/dev/null 2>&1)
_unsafe_log_rc=$?
set -e
[ "$_unsafe_log_rc" -ne 0 ] || { fail "ingest unexpectedly succeeded with traversal logFile '../../evil-log.md'"; exit 1; }
[ ! -e "$TEST_STRICT_WS/evil-log.md" ] || { fail "traversal logFile wrote file outside wiki root"; exit 1; }

cat <<'EOF_BAD_NUM' > "$TEST_STRICT_WS/rnex.yaml"
plugins:
  llm-wiki:
    btreeRootMaxLines: 0
repos:
EOF_BAD_NUM
set +e
(cd "$TEST_STRICT_WS" && ./rnex plugin llm-wiki lint >/dev/null 2>&1)
_bad_num_rc=$?
set -e
[ "$_bad_num_rc" -ne 0 ] || { fail "lint unexpectedly succeeded with btreeRootMaxLines: 0"; exit 1; }

cat <<'EOF_STRICT_RESTORE' > "$TEST_STRICT_WS/rnex.yaml"
plugins:
  llm-wiki:
    btreeRootMaxLines: 80
repos:
EOF_STRICT_RESTORE
set +e
(cd "$TEST_STRICT_WS" && ./rnex plugin llm-wiki ingest "../outside-secret.md" >/dev/null 2>&1)
_trav_ing_rc=$?
set -e
[ "$_trav_ing_rc" -ne 0 ] || { fail "ingest unexpectedly succeeded with traversal path '../outside-secret.md'"; exit 1; }
pass

# --------------------------------------------------------------------------
# Test 11: User Skill Projection and Disable Cleanup
# --------------------------------------------------------------------------
run_test "LLM Wiki: user skill projection with synthetic provider and disable unregistration"
mkdir -p "$TEST_LLM_WIKI_WS/plugins/mock-provider"
cat <<'EOF_MOCK' > "$TEST_LLM_WIKI_WS/plugins/mock-provider/plugin.yaml"
name: mock-provider
version: 1.0.0
description: Mock AI provider for user skill projection testing
skill_dir: .mock/skills
config_defaults:
  skills: true
EOF_MOCK

(cd "$TEST_LLM_WIKI_WS" && ./rnex plugin enable mock-provider >/dev/null)
(cd "$TEST_LLM_WIKI_WS" && ./rnex sync -y >/dev/null)

_usk_ingest="$TEST_LLM_WIKI_WS/.mock/skills/rnex-llm-wiki-ingest/SKILL.md"
_usk_lint="$TEST_LLM_WIKI_WS/.mock/skills/rnex-llm-wiki-lint/SKILL.md"
[ -f "$_usk_ingest" ] || { fail "rnex-llm-wiki-ingest missing in .mock/skills/"; exit 1; }
[ -f "$_usk_lint" ] || { fail "rnex-llm-wiki-lint missing in .mock/skills/"; exit 1; }
grep -q "name: rnex-llm-wiki-ingest" "$_usk_ingest" || { fail "User skill missing YAML frontmatter name"; exit 1; }
grep -q "\.rnex/plugins/llm-wiki/skills/ingest\.md" "$_usk_ingest" || { fail "User skill target pointer incorrect"; exit 1; }
grep -q "\.rnex/plugins/llm-wiki/skills/lint\.md" "$_usk_lint" || { fail "User skill target pointer incorrect"; exit 1; }

# Disable llm-wiki: verify plugin user skills cleaned up, scoped dir cleaned up, but wiki files preserved
(cd "$TEST_LLM_WIKI_WS" && ./rnex plugin disable llm-wiki >/dev/null)
[ ! -d "$TEST_LLM_WIKI_WS/.mock/skills/rnex-llm-wiki-ingest" ] || { fail "User skill not removed on disable"; exit 1; }
[ ! -d "$TEST_LLM_WIKI_WS/.mock/skills/rnex-llm-wiki-lint" ] || { fail "User skill not removed on disable"; exit 1; }
[ ! -d "$TEST_LLM_WIKI_WS/.rnex/plugins/llm-wiki" ] || { fail ".rnex/plugins/llm-wiki not removed on disable"; exit 1; }
[ -f "$TEST_LLM_WIKI_WS/.rnex/wiki/index.md" ] || { fail ".rnex/wiki/index.md was deleted on disable"; exit 1; }
[ ! -e "$TEST_LLM_WIKI_WS/.rnex/wiki/hot.md" ] || { fail "hot.md exists after disable"; exit 1; }

# Re-enable llm-wiki for subsequent tests and clean up mock provider
(cd "$TEST_LLM_WIKI_WS" && ./rnex plugin enable llm-wiki >/dev/null)
(cd "$TEST_LLM_WIKI_WS" && ./rnex plugin disable mock-provider >/dev/null)
rm -rf "$TEST_LLM_WIKI_WS/plugins/mock-provider" "$TEST_LLM_WIKI_WS/.mock"
pass

# --------------------------------------------------------------------------
# Test 12: Configurable wikiDir and sources
# --------------------------------------------------------------------------
run_test "LLM Wiki: configurable wikiDir and sources"
cat <<'EOF_CFG' > "$TEST_LLM_WIKI_WS/rnex.yaml"
plugins:
  llm-wiki:
    wikiDir: docs/wiki
    sources: [intake/raw]
repos:
EOF_CFG

mkdir -p "$TEST_LLM_WIKI_WS/intake/raw"
printf '# Raw Doc\nRaw content.\n' > "$TEST_LLM_WIKI_WS/intake/raw/doc.md"

(cd "$TEST_LLM_WIKI_WS" && ./rnex sync -y >/dev/null)
(cd "$TEST_LLM_WIKI_WS" && ./rnex plugin llm-wiki ingest >/dev/null)

[ -d "$TEST_LLM_WIKI_WS/docs/wiki" ] || { fail "Custom docs/wiki directory was not created"; exit 1; }
[ -d "$TEST_LLM_WIKI_WS/intake/raw" ] || { fail "Custom intake/raw directory was not created"; exit 1; }
[ -f "$TEST_LLM_WIKI_WS/docs/wiki/index.md" ] || { fail "docs/wiki/index.md missing"; exit 1; }
[ -f "$TEST_LLM_WIKI_WS/docs/wiki/log.md" ] || { fail "docs/wiki/log.md missing"; exit 1; }
[ ! -d "$TEST_LLM_WIKI_WS/docs/wiki/_index" ] || { fail "docs/wiki/_index should not exist"; exit 1; }
[ ! -d "$TEST_LLM_WIKI_WS/docs/wiki/_graph" ] || { fail "docs/wiki/_graph should not exist"; exit 1; }
[ ! -e "$TEST_LLM_WIKI_WS/docs/wiki/_index.md" ] || { fail "docs/wiki/_index.md should not exist"; exit 1; }
[ ! -e "$TEST_LLM_WIKI_WS/docs/wiki/_log.md" ] || { fail "docs/wiki/_log.md should not exist"; exit 1; }
[ ! -e "$TEST_LLM_WIKI_WS/docs/wiki/hot.md" ] || { fail "docs/wiki/hot.md found in custom wiki"; exit 1; }

# Reset configuration back to standard wiki
cat <<'EOF_CFG_RESET' > "$TEST_LLM_WIKI_WS/rnex.yaml"
plugins:
  llm-wiki:
    wikiDir: wiki
    sources: [docs]
repos:
EOF_CFG_RESET
(cd "$TEST_LLM_WIKI_WS" && ./rnex sync -y >/dev/null)
pass

# --------------------------------------------------------------------------
# Test 13: Member Repository In-Place Ingestion (Zero Copying into wiki/)
# --------------------------------------------------------------------------
run_test "LLM Wiki: member repository in-place ingestion (zero copying into .rnex/wiki/)"
TEST_REPO_WS="$TEST_TMP/llm-wiki-repo-ws"
mkdir -p "$TEST_REPO_WS"
setup_plugin_test_workspace llm-wiki "$TEST_REPO_WS"
cd "$TEST_REPO_WS"

mkdir -p "$TEST_REPO_WS/repos/auth-svc"
printf '# Auth Service\nAuthentication and authorization microservice.\n' > "$TEST_REPO_WS/repos/auth-svc/README.md"

cat <<'EOF_REPO_CFG' > "$TEST_REPO_WS/rnex.yaml"
plugins:
  llm-wiki:
repos:
  auth-svc:
EOF_REPO_CFG

"$TEST_REPO_WS/rnex" init -y --llm-wiki "$TEST_REPO_WS" >/dev/null
(cd "$TEST_REPO_WS" && ./rnex plugin llm-wiki ingest >/dev/null)

# Verify member repo shard was compiled directly in .rnex/wiki/
[ -f "$TEST_REPO_WS/.rnex/wiki/repos-auth-svc.md" ] || {
  fail ".rnex/wiki/repos-auth-svc.md missing after ingest"; exit 1;
}
grep -q 'auth-svc' "$TEST_REPO_WS/.rnex/wiki/repos-auth-svc.md" || {
  fail "auth-svc missing from shard repos-auth-svc.md"; exit 1;
}
grep -q 'repos/auth-svc/README\.md' "$TEST_REPO_WS/.rnex/wiki/repos-auth-svc.md" || {
  fail "repos/auth-svc/README.md missing from shard repos-auth-svc.md"; exit 1;
}

# Verify NO files were copied into wiki/
[ ! -d "$TEST_REPO_WS/.rnex/wiki/repos" ] || {
  fail "Redundant wiki/repos directory created!"; exit 1;
}
[ ! -d "$TEST_REPO_WS/wiki" ] || {
  fail "Legacy ./wiki directory created!"; exit 1;
}
[ ! -f "$TEST_REPO_WS/.rnex/wiki/repo-auth-svc.md" ] || {
  fail "Legacy repo-auth-svc.md created!"; exit 1;
}
[ ! -d "$TEST_REPO_WS/.rnex/wiki/_graph" ] || {
  fail "wiki/_graph created!"; exit 1;
}
[ ! -d "$TEST_REPO_WS/.rnex/wiki/_index" ] || {
  fail "wiki/_index created!"; exit 1;
}

# Verify disabled member repos are not ingested
mkdir -p "$TEST_REPO_WS/repos/disabled-repo"
printf '# Disabled Repo\n' > "$TEST_REPO_WS/repos/disabled-repo/README.md"
cat <<'EOF_DIS' >> "$TEST_REPO_WS/rnex.yaml"
  disabled-repo:
    enabled: false
EOF_DIS
(cd "$TEST_REPO_WS" && ./rnex sync -y >/dev/null)
(cd "$TEST_REPO_WS" && ./rnex plugin llm-wiki ingest >/dev/null)
! grep -q 'disabled-repo' "$TEST_REPO_WS/.rnex/wiki/index.md" || {
  fail "Disabled repository was indexed in wiki/index.md"; exit 1;
}
[ ! -f "$TEST_REPO_WS/.rnex/wiki/repos-disabled-repo.md" ] || {
  fail "Disabled repository shard was created"; exit 1;
}
pass

# --------------------------------------------------------------------------
# Test 14: Recursive Globstar Ingestion (repos/**/README.md) & Exclusion of Unmatched Docs
# --------------------------------------------------------------------------
run_test "LLM Wiki: recursive globstar discovery (repos/**/README.md) and member docs exclusion"
TEST_GLOB_WS="$TEST_TMP/llm-wiki-glob-ws"
mkdir -p "$TEST_GLOB_WS"
setup_plugin_test_workspace llm-wiki "$TEST_GLOB_WS"
cd "$TEST_GLOB_WS"

mkdir -p "$TEST_GLOB_WS/repos/backend/docs" "$TEST_GLOB_WS/repos/frontend/docs"
mkdir -p "$TEST_GLOB_WS/repos/backend/apps/test-app" "$TEST_GLOB_WS/repos/backend/apps/other-app"
printf '# Backend Service\nBackend API service.\n' > "$TEST_GLOB_WS/repos/backend/README.md"
printf '# Backend Architecture\nInternal architecture doc.\n' > "$TEST_GLOB_WS/repos/backend/docs/architecture.md"
printf '# Test App\nNested test app component.\n' > "$TEST_GLOB_WS/repos/backend/apps/test-app/README.md"
printf '# Other App\nNested other app component.\n' > "$TEST_GLOB_WS/repos/backend/apps/other-app/README.md"
printf '# Frontend Client\nFrontend web client.\n' > "$TEST_GLOB_WS/repos/frontend/README.md"
printf '# Frontend Setup\nInternal setup doc.\n' > "$TEST_GLOB_WS/repos/frontend/docs/setup.md"

cat <<'EOF_GLOB_CFG' > "$TEST_GLOB_WS/rnex.yaml"
plugins:
  llm-wiki:
    sources:
      - "repos/**/README.md"
repos:
  backend:
  frontend:
EOF_GLOB_CFG

"$TEST_GLOB_WS/rnex" init -y --llm-wiki "$TEST_GLOB_WS" >/dev/null
(cd "$TEST_GLOB_WS" && ./rnex plugin llm-wiki ingest >/dev/null)

# Verify flat B-Tree shards were compiled for backend, frontend, and backend apps directly under .rnex/wiki/
[ -f "$TEST_GLOB_WS/.rnex/wiki/repos-backend.md" ] || { fail "repos-backend.md shard missing"; exit 1; }
[ -f "$TEST_GLOB_WS/.rnex/wiki/repos-frontend.md" ] || { fail "repos-frontend.md shard missing"; exit 1; }
[ -f "$TEST_GLOB_WS/.rnex/wiki/repos-backend-apps.md" ] || { fail "repos-backend-apps.md shard missing"; exit 1; }
[ ! -d "$TEST_GLOB_WS/.rnex/wiki/_index" ] || { fail "wiki/_index should not exist"; exit 1; }
[ ! -d "$TEST_GLOB_WS/.rnex/wiki/_graph" ] || { fail "wiki/_graph should not exist"; exit 1; }

# Verify nested READMEs appear in sub-scope shard
grep -q 'test-app' "$TEST_GLOB_WS/.rnex/wiki/repos-backend-apps.md" || {
  fail "repos-backend-apps.md missing link to test-app: $(cat "$TEST_GLOB_WS/.rnex/wiki/repos-backend-apps.md")"; exit 1;
}
grep -q 'other-app' "$TEST_GLOB_WS/.rnex/wiki/repos-backend-apps.md" || {
  fail "repos-backend-apps.md missing link to other-app: $(cat "$TEST_GLOB_WS/.rnex/wiki/repos-backend-apps.md")"; exit 1;
}

# Verify unconfigured member docs were NOT ingested
! grep -q 'architecture' "$TEST_GLOB_WS/.rnex/wiki/index.md" || {
  fail "Unexpected member docs (architecture.md) was indexed into wiki/index.md"; exit 1;
}
! grep -q 'setup' "$TEST_GLOB_WS/.rnex/wiki/index.md" || {
  fail "Unexpected member docs (setup.md) was indexed into wiki/index.md"; exit 1;
}
[ ! -f "$TEST_GLOB_WS/.rnex/wiki/repos-backend-docs.md" ] || {
  fail "Unexpected repos-backend-docs.md shard was created"; exit 1;
}

# Verify root router index.md references all three shards
grep -q 'repos-backend\.md' "$TEST_GLOB_WS/.rnex/wiki/index.md" || { fail "repos-backend.md missing from wiki/index.md"; exit 1; }
grep -q 'repos-frontend\.md' "$TEST_GLOB_WS/.rnex/wiki/index.md" || { fail "repos-frontend.md missing from wiki/index.md"; exit 1; }
grep -q 'repos-backend-apps\.md' "$TEST_GLOB_WS/.rnex/wiki/index.md" || { fail "repos-backend-apps.md missing from wiki/index.md"; exit 1; }
pass

# --------------------------------------------------------------------------
# Test 15: Missing-sources-only ingestion preserves custom summaries
# --------------------------------------------------------------------------
run_test "LLM Wiki: missing-sources-only ingestion preserves custom summaries"
TEST_MISSING_WS="$TEST_TMP/llm-wiki-missing-ws"
mkdir -p "$TEST_MISSING_WS"
setup_plugin_test_workspace llm-wiki "$TEST_MISSING_WS"
cd "$TEST_MISSING_WS"

mkdir -p "$TEST_MISSING_WS/docs"
printf '# Nexus Readme\nRoot overview.\n' > "$TEST_MISSING_WS/README.md"
cat <<'EOF_MISS_YAML' > "$TEST_MISSING_WS/rnex.yaml"
plugins:
  llm-wiki:
    sources: [README.md, docs]
repos:
EOF_MISS_YAML

"$TEST_MISSING_WS/rnex" init -y --llm-wiki "$TEST_MISSING_WS" >/dev/null
(cd "$TEST_MISSING_WS" && ./rnex plugin llm-wiki ingest >/dev/null)

[ -f "$TEST_MISSING_WS/.rnex/wiki/repo-nexus.md" ] || { fail "repo-nexus.md missing"; exit 1; }

# Customize summary of README.md in .rnex/wiki/repo-nexus.md
sed 's/— .*/— Custom Preserved Summary/' "$TEST_MISSING_WS/.rnex/wiki/repo-nexus.md" > "$TEST_MISSING_WS/.rnex/wiki/repo-nexus.md.tmp"
mv "$TEST_MISSING_WS/.rnex/wiki/repo-nexus.md.tmp" "$TEST_MISSING_WS/.rnex/wiki/repo-nexus.md"

# Add a fresh new doc
printf '# Fresh Doc\nFresh content here.\n' > "$TEST_MISSING_WS/docs/fresh.md"
(cd "$TEST_MISSING_WS" && ./rnex plugin llm-wiki ingest >/dev/null)

grep -q "Custom Preserved Summary" "$TEST_MISSING_WS/.rnex/wiki/repo-nexus.md" || {
  fail "Already-indexed source custom summary was overwritten"; exit 1;
}
grep -q "docs/fresh.md" "$TEST_MISSING_WS/.rnex/wiki/repo-nexus-docs.md" || {
  fail "Missing source docs/fresh.md was not ingested into repo-nexus-docs.md"; exit 1;
}
pass

# --------------------------------------------------------------------------
# Test 16: Standalone lint checks ONLY existing .rnex/wiki/ docs (ignores unindexed sources)
# --------------------------------------------------------------------------
run_test "LLM Wiki: standalone lint ignores unindexed workspace sources, auto-heals dead refs, and fails on unresolvable broken links"
printf '# Unindexed Doc\nNot yet ingested.\n' > "$TEST_MISSING_WS/docs/unindexed.md"

# Lint must pass when existing .rnex/wiki refs are intact (even with unindexed files in workspace)
(cd "$TEST_MISSING_WS" && ./rnex plugin llm-wiki lint >/dev/null) || {
  fail "Lint failed on valid wiki with unindexed workspace doc"; exit 1;
}

# Verify unindexed doc was NOT automatically ingested by lint (SRP)
! grep -q "unindexed.md" "$TEST_MISSING_WS/.rnex/wiki/index.md" || {
  fail "unindexed.md was unexpectedly indexed by lint"; exit 1;
}

# Append a dead reference to repo-nexus.md and verify lint auto-heals by pruning it
printf -- '- **[Dead](../../missing-file.md)** (`missing-file.md`) — Dead ref\n' >> "$TEST_MISSING_WS/.rnex/wiki/repo-nexus.md"
(cd "$TEST_MISSING_WS" && ./rnex plugin llm-wiki lint >/dev/null)
! grep -q "missing-file.md" "$TEST_MISSING_WS/.rnex/wiki/repo-nexus.md" || {
  fail "Dead workspace reference was not pruned by lint"; exit 1;
}

# Unresolvable broken relative markdown link causes lint failure
printf '\n[Broken Target](nonexistent-target.md)\n' >> "$TEST_MISSING_WS/.rnex/wiki/repo-nexus.md"
_lint_fail=0
(cd "$TEST_MISSING_WS" && ./rnex plugin llm-wiki lint >/dev/null 2>&1) || _lint_fail=1
[ "$_lint_fail" -eq 1 ] || { fail "Lint must fail when .rnex/wiki contains an unresolvable broken link"; exit 1; }
pass

# --------------------------------------------------------------------------
# Test 17: Relative link rewriting during ingestion and lint verification
# --------------------------------------------------------------------------
run_test "LLM Wiki: relative links in source summaries are rewritten to valid paths from wiki"
TEST_REWRITE_WS="$TEST_TMP/llm-wiki-rewrite-ws"
mkdir -p "$TEST_REWRITE_WS"
setup_plugin_test_workspace llm-wiki "$TEST_REWRITE_WS"
cd "$TEST_REWRITE_WS"

mkdir -p "$TEST_REWRITE_WS/docs/sub"
printf '# Guide\nGuide content.\n' > "$TEST_REWRITE_WS/docs/guide.md"
printf '# Submodule\nSubmodule content.\n' > "$TEST_REWRITE_WS/docs/sub/module.md"

# Create a source document with intra-folder link, parent link, anchor link, and external link in headers
cat <<'EOF_INT_MD' > "$TEST_REWRITE_WS/docs/intro.md"
# Introduction
## See [guide](guide.md), [sub/mod](sub/module.md), [sec](#setup), [web](https://example.com).

### Setup
Setup details here.
EOF_INT_MD

cat <<'EOF_REW_YAML' > "$TEST_REWRITE_WS/rnex.yaml"
plugins:
  llm-wiki:
    recordSummaryMaxLength: 180
    sources: [docs]
repos:
EOF_REW_YAML

"$TEST_REWRITE_WS/rnex" init -y --llm-wiki "$TEST_REWRITE_WS" >/dev/null
(cd "$TEST_REWRITE_WS" && ./rnex plugin llm-wiki ingest >/dev/null)

_shard_content="$(cat "$TEST_REWRITE_WS/.rnex/wiki/repo-nexus-docs.md")"
# Verify guide.md was rewritten relative to wiki (../../docs/guide.md)
echo "$_shard_content" | grep -q '\[guide\](\.\./\.\./docs/guide\.md)' || {
  fail "Relative link guide.md was not rewritten: $_shard_content"; exit 1;
}
# Verify sub/module.md was rewritten relative to wiki (../../docs/sub/module.md)
echo "$_shard_content" | grep -q '\[sub/mod\](\.\./\.\./docs/sub/module\.md)' || {
  fail "Relative link sub/module.md was not rewritten: $_shard_content"; exit 1;
}
# Verify external link https://example.com was preserved
echo "$_shard_content" | grep -q '\[web\](https://example\.com)' || {
  fail "External link https://example.com was not preserved: $_shard_content"; exit 1;
}
# Verify anchor link #setup was rewritten to source doc (../../docs/intro.md#setup)
echo "$_shard_content" | grep -q '\[sec\](\.\./\.\./docs/intro\.md#setup)' || {
  fail "Anchor link #setup was not rewritten: $_shard_content"; exit 1;
}

# Standalone lint must succeed with zero broken link errors
(cd "$TEST_REWRITE_WS" && ./rnex plugin llm-wiki lint >/dev/null) || {
  fail "Lint failed on rewritten relative links in shard"; exit 1;
}
pass

# --------------------------------------------------------------------------
# Test 18: Unresolvable relative links & title links are stripped of markup
# --------------------------------------------------------------------------
run_test "LLM Wiki: dead relative links and title links stripped of link markup"
TEST_STRIP_WS="$TEST_TMP/llm-wiki-strip-ws"
mkdir -p "$TEST_STRIP_WS"
setup_plugin_test_workspace llm-wiki "$TEST_STRIP_WS"
cd "$TEST_STRIP_WS"

mkdir -p "$TEST_STRIP_WS/docs"
# Document with link in title and dead link in header summary
cat <<'EOF_DEAD_MD' > "$TEST_STRIP_WS/docs/dead.md"
# [Getting Started](nonexistent/setup.md)
## Please consult [Dead Target](nonexistent/target.md) and [Real Real](real.md) for info.
EOF_DEAD_MD
printf '# Real Doc\nReal content.\n' > "$TEST_STRIP_WS/docs/real.md"

cat <<'EOF_STRIP_YAML' > "$TEST_STRIP_WS/rnex.yaml"
plugins:
  llm-wiki:
    sources: [docs]
repos:
EOF_STRIP_YAML

"$TEST_STRIP_WS/rnex" init -y --llm-wiki "$TEST_STRIP_WS" >/dev/null
(cd "$TEST_STRIP_WS" && ./rnex plugin llm-wiki ingest >/dev/null)

_dead_shard="$(cat "$TEST_STRIP_WS/.rnex/wiki/repo-nexus-docs.md")"
# Verify title does not have nested markdown links
echo "$_dead_shard" | grep -q '^- \*\*\[Getting Started\]' || {
  fail "Title link was not stripped of markdown link syntax: $_dead_shard"; exit 1;
}
# Verify dead link was stripped to plain text
echo "$_dead_shard" | grep -q 'Please consult Dead Target and \[Real Real\](\.\./\.\./docs/real\.md)' || {
  fail "Dead link was not stripped or real link not rewritten: $_dead_shard"; exit 1;
}
# Verify lint succeeds with 0 errors
(cd "$TEST_STRIP_WS" && ./rnex plugin llm-wiki lint >/dev/null) || {
  fail "Lint failed on stripped dead links"; exit 1;
}
pass

# --------------------------------------------------------------------------
# Test 19: Configurable relativeLinks: "strip" & CLI flag --strip-links
# --------------------------------------------------------------------------
run_test "LLM Wiki: configurable relativeLinks: strip and CLI flag --strip-links"
TEST_MODE_WS="$TEST_TMP/llm-wiki-mode-ws"
mkdir -p "$TEST_MODE_WS"
setup_plugin_test_workspace llm-wiki "$TEST_MODE_WS"
cd "$TEST_MODE_WS"

mkdir -p "$TEST_MODE_WS/docs"
printf '# Target Doc\nTarget content.\n' > "$TEST_MODE_WS/docs/target.md"
cat <<'EOF_MODE_MD' > "$TEST_MODE_WS/docs/source.md"
# Source Doc
## Check out [Target Doc](target.md) and [External](https://repo-nexus.dev).
EOF_MODE_MD

cat <<'EOF_MODE_YAML' > "$TEST_MODE_WS/rnex.yaml"
plugins:
  llm-wiki:
    sources: [docs]
    relativeLinks: "strip"
repos:
EOF_MODE_YAML

"$TEST_MODE_WS/rnex" init -y --llm-wiki "$TEST_MODE_WS" >/dev/null
(cd "$TEST_MODE_WS" && ./rnex plugin llm-wiki ingest >/dev/null)

_mode_shard="$(cat "$TEST_MODE_WS/.rnex/wiki/repo-nexus-docs.md")"
# Target Doc must be stripped to plain text Target Doc
echo "$_mode_shard" | grep -q 'Check out Target Doc and \[External\](https://repo-nexus\.dev)' || {
  fail "Strip mode did not strip relative link while preserving external URL: $_mode_shard"; exit 1;
}

# Lint passes
(cd "$TEST_MODE_WS" && ./rnex plugin llm-wiki lint >/dev/null) || {
  fail "Lint failed on strip-mode wiki"; exit 1;
}

# Test CLI flag --strip-links override
printf '# Fresh One\n## See [Target Doc](target.md).\n' > "$TEST_MODE_WS/docs/fresh-one.md"
(cd "$TEST_MODE_WS" && ./rnex plugin llm-wiki ingest --strip-links docs/fresh-one.md >/dev/null)
_fresh_shard="$(cat "$TEST_MODE_WS/.rnex/wiki/repo-nexus-docs.md")"
echo "$_fresh_shard" | grep -q 'See Target Doc\.' || {
  fail "--strip-links CLI flag failed to strip relative link: $_fresh_shard"; exit 1;
}
pass

# --------------------------------------------------------------------------
# Test 20: Detailed operational log records created, updated, and deleted document actions
# --------------------------------------------------------------------------
run_test "LLM Wiki: detailed operational log records created, updated, and deleted document actions"
TEST_DET_LOG_WS="$TEST_TMP/llm-wiki-det-log-ws"
mkdir -p "$TEST_DET_LOG_WS"
setup_plugin_test_workspace llm-wiki "$TEST_DET_LOG_WS"
cd "$TEST_DET_LOG_WS"

mkdir -p "$TEST_DET_LOG_WS/docs"
printf '# Doc Alpha\nAlpha doc content.\n' > "$TEST_DET_LOG_WS/docs/alpha.md"
printf '# Doc Beta\nBeta doc with [Alpha](alpha.md).\n' > "$TEST_DET_LOG_WS/docs/beta.md"

cat <<'EOF_DET_YAML' > "$TEST_DET_LOG_WS/rnex.yaml"
plugins:
  llm-wiki:
    sources: [docs]
repos:
EOF_DET_YAML

"$TEST_DET_LOG_WS/rnex" init -y --llm-wiki "$TEST_DET_LOG_WS" >/dev/null
(cd "$TEST_DET_LOG_WS" && ./rnex plugin llm-wiki ingest >/dev/null)

_log_content="$(cat "$TEST_DET_LOG_WS/.rnex/wiki/log.md")"

# 1. Assert created document actions recorded
echo "$_log_content" | grep -q 'created: `docs/alpha.md` (indexed into `repo-nexus-docs.md`)' || {
  fail "Missing created action for docs/alpha.md in log: $_log_content"; exit 1;
}
echo "$_log_content" | grep -q 'created: `docs/beta.md` (indexed into `repo-nexus-docs.md`)' || {
  fail "Missing created action for docs/beta.md in log: $_log_content"; exit 1;
}
# 2. Assert index.md router creation/update recorded
echo "$_log_content" | grep -q 'index.md` (root router table)' || {
  fail "Missing index.md action in log: $_log_content"; exit 1;
}

# 3. Test deleted document action during lint (pruning dead reference)
rm -f "$TEST_DET_LOG_WS/docs/alpha.md"
(cd "$TEST_DET_LOG_WS" && ./rnex plugin llm-wiki lint >/dev/null)
_log_after_del="$(cat "$TEST_DET_LOG_WS/.rnex/wiki/log.md")"
echo "$_log_after_del" | grep -q 'deleted: `docs/alpha.md` (pruned dead reference from `repo-nexus-docs.md`)' || {
  fail "Missing deleted action for docs/alpha.md in log: $_log_after_del"; exit 1;
}

# 4. Test updated action during lint (re-sorting entries)
printf '# Zebra\nZ.\n' > "$TEST_DET_LOG_WS/docs/zebra.md"
printf '# Wiki Index Shard: repo-nexus-docs\n\n- **[Zebra](../../docs/zebra.md)** (`docs/zebra.md`) — Z.\n- **[Doc Beta](../../docs/beta.md)** (`docs/beta.md`) — Beta doc with Alpha.\n' > "$TEST_DET_LOG_WS/.rnex/wiki/repo-nexus-docs.md"
(cd "$TEST_DET_LOG_WS" && ./rnex plugin llm-wiki lint >/dev/null)
_log_after_sort="$(cat "$TEST_DET_LOG_WS/.rnex/wiki/log.md")"
echo "$_log_after_sort" | grep -q 'updated: `repo-nexus-docs.md` (auto-healed LC_ALL=C sort order)' || {
  fail "Missing updated action for shard sort in log: $_log_after_sort"; exit 1;
}
pass

# --------------------------------------------------------------------------
# Test 21: Operational log rolling buffer caps at max records (FIFO, pruning oldest first)
# --------------------------------------------------------------------------
run_test "LLM Wiki: operational log rolling buffer prunes oldest records while preserving header"
TEST_ROLL_WS="$TEST_TMP/llm-wiki-roll-ws"
mkdir -p "$TEST_ROLL_WS"
setup_plugin_test_workspace llm-wiki "$TEST_ROLL_WS"
cd "$TEST_ROLL_WS"

cat <<'EOF_ROLL_YAML' > "$TEST_ROLL_WS/rnex.yaml"
plugins:
  llm-wiki:
    logMaxRecords: 5
    sources: [docs]
repos:
EOF_ROLL_YAML

"$TEST_ROLL_WS/rnex" init -y --llm-wiki "$TEST_ROLL_WS" >/dev/null
mkdir -p "$TEST_ROLL_WS/.rnex/wiki"

# Seed log with 7 entries (Oldest: Record 1, Newest: Record 7)
cat <<'EOF_SEED' > "$TEST_ROLL_WS/.rnex/wiki/log.md"
# Wiki Operational Log

- **2026-11-01** | `ingest` | Record 1
- **2026-11-02** | `ingest` | Record 2
- **2026-11-03** | `ingest` | Record 3
- **2026-11-04** | `ingest` | Record 4
- **2026-11-05** | `ingest` | Record 5
- **2026-11-06** | `ingest` | Record 6
- **2026-11-07** | `ingest` | Record 7
EOF_SEED

mkdir -p "$TEST_ROLL_WS/docs"
printf '# New Document\nNew document content.\n' > "$TEST_ROLL_WS/docs/new.md"
(cd "$TEST_ROLL_WS" && ./rnex plugin llm-wiki ingest >/dev/null)

_roll_content="$(cat "$TEST_ROLL_WS/.rnex/wiki/log.md")"
_roll_rec_count="$(echo "$_roll_content" | LC_ALL=C grep -c '^- \*\*')"

# Assert total records capped at max (5)
[ "$_roll_rec_count" -le 5 ] || {
  fail "Log record count ($_roll_rec_count) exceeds logMaxRecords (5): $_roll_content"; exit 1;
}

# Assert oldest records (Record 1, Record 2) were pruned
! echo "$_roll_content" | grep -q 'Record 1' || {
  fail "Oldest Record 1 was not pruned from rolling log: $_roll_content"; exit 1;
}
! echo "$_roll_content" | grep -q 'Record 2' || {
  fail "Oldest Record 2 was not pruned from rolling log: $_roll_content"; exit 1;
}

# Assert newest records and header are present
echo "$_roll_content" | grep -q '# Wiki Operational Log' || {
  fail "Header block missing in pruned log: $_roll_content"; exit 1;
}
echo "$_roll_content" | grep -q 'created: `docs/new.md`' || {
  fail "Newest ingest action missing from log: $_roll_content"; exit 1;
}
pass

# --------------------------------------------------------------------------
# Test 22: Recursive B-Tree shard breakdown beyond a-m/n-z (subdividing n-z into n-s/t-z)
# --------------------------------------------------------------------------
run_test "LLM Wiki: recursive B-Tree shard breakdown beyond a-m/n-z into n-s and t-z"
TEST_RECURSE_WS="$TEST_TMP/llm-wiki-recurse-ws"
mkdir -p "$TEST_RECURSE_WS"
setup_plugin_test_workspace llm-wiki "$TEST_RECURSE_WS"
cd "$TEST_RECURSE_WS"

"$TEST_RECURSE_WS/rnex" init -y --llm-wiki "$TEST_RECURSE_WS" >/dev/null

cat <<'EOF_RECURSE_CFG' > "$TEST_RECURSE_WS/rnex.yaml"
plugins:
  llm-wiki:
    wikiDir: wiki
    btreeShardMaxEntries: 100
    sources: [repos/test-repo/packages]
repos:
  test-repo:
    path: repos/test-repo
EOF_RECURSE_CFG

# Create member repository packages directory with 175 files spanning n through z
mkdir -p "$TEST_RECURSE_WS/repos/test-repo/packages"
_i=1
while [ "$_i" -le 175 ]; do
  _mod=$(( (_i - 1) % 13 ))
  _ch="$(printf '%s' "nopqrstuvwxyz" | cut -c $((_mod + 1)))"
  cat <<EOF_DOC > "$TEST_RECURSE_WS/repos/test-repo/packages/${_ch}-pkg-${_i}.md"
# ${_ch}-pkg-${_i}
Architecture description for package ${_ch}-${_i}.
EOF_DOC
  _i=$((_i + 1))
done

# Run ingest to compile B-Tree shards
(cd "$TEST_RECURSE_WS" && ./rnex plugin llm-wiki ingest >/dev/null)

# Assert that repos-test-repo-packages-n-z.md was broken down and deleted
[ ! -f "$TEST_RECURSE_WS/wiki/repos-test-repo-packages-n-z.md" ] || {
  fail "repos-test-repo-packages-n-z.md should have been split and removed"; exit 1;
}

# Assert that sub-shards n-s and t-z were created
[ -f "$TEST_RECURSE_WS/wiki/repos-test-repo-packages-n-s.md" ] || {
  fail "repos-test-repo-packages-n-s.md missing after recursive split"; exit 1;
}
[ -f "$TEST_RECURSE_WS/wiki/repos-test-repo-packages-t-z.md" ] || {
  fail "repos-test-repo-packages-t-z.md missing after recursive split"; exit 1;
}

# Assert that every sub-shard has > 0 and <= 100 records and total conservation holds
_ns_count="$(LC_ALL=C grep -c '^- \*\*' "$TEST_RECURSE_WS/wiki/repos-test-repo-packages-n-s.md")"
_tz_count="$(LC_ALL=C grep -c '^- \*\*' "$TEST_RECURSE_WS/wiki/repos-test-repo-packages-t-z.md")"
[ "$_ns_count" -gt 0 ] && [ "$_ns_count" -le 100 ] || { fail "Sub-shard n-s has $_ns_count records (expected 1..100)"; exit 1; }
[ "$_tz_count" -gt 0 ] && [ "$_tz_count" -le 100 ] || { fail "Sub-shard t-z has $_tz_count records (expected 1..100)"; exit 1; }
_tot_rec=$((_ns_count + _tz_count))
[ "$_tot_rec" -eq 175 ] || { fail "Expected total 175 records conserved across n-s + t-z, got $_tot_rec"; exit 1; }

# Assert index.md references n-s and t-z sub-shards and not n-z
grep -q 'repos-test-repo-packages-n-s.md' "$TEST_RECURSE_WS/wiki/index.md" || {
  fail "repos-test-repo-packages-n-s missing from root router table"; exit 1;
}
grep -q 'repos-test-repo-packages-t-z.md' "$TEST_RECURSE_WS/wiki/index.md" || {
  fail "repos-test-repo-packages-t-z missing from root router table"; exit 1;
}
! grep -q 'repos-test-repo-packages-n-z.md' "$TEST_RECURSE_WS/wiki/index.md" || {
  fail "Deleted repos-test-repo-packages-n-z still referenced in index.md"; exit 1;
}

# Assert log.md recorded creation of sub-shards
grep -q 'created: `repos-test-repo-packages-n-s.md` (split sub-shard)' "$TEST_RECURSE_WS/wiki/log.md" || {
  fail "Creation of n-s sub-shard not logged in log.md"; exit 1;
}
grep -q 'created: `repos-test-repo-packages-t-z.md` (split sub-shard)' "$TEST_RECURSE_WS/wiki/log.md" || {
  fail "Creation of t-z sub-shard not logged in log.md"; exit 1;
}
pass

# --------------------------------------------------------------------------
# Test 23: Standalone lint auto-heals oversized leaf shards (> 100 records)
# --------------------------------------------------------------------------
run_test "LLM Wiki: standalone lint auto-heals existing oversized shard (>100 records)"
TEST_LINT_SPLIT_WS="$TEST_TMP/llm-wiki-lint-split-ws"
mkdir -p "$TEST_LINT_SPLIT_WS"
setup_plugin_test_workspace llm-wiki "$TEST_LINT_SPLIT_WS"
cd "$TEST_LINT_SPLIT_WS"

"$TEST_LINT_SPLIT_WS/rnex" init -y --llm-wiki "$TEST_LINT_SPLIT_WS" >/dev/null
mkdir -p "$TEST_LINT_SPLIT_WS/wiki"
mkdir -p "$TEST_LINT_SPLIT_WS/repos/test-repo/packages"

# Seed oversized shard repos-test-repo-packages-n-z.md with 175 entries directly
cat <<'EOF_HDR' > "$TEST_LINT_SPLIT_WS/wiki/repos-test-repo-packages-n-z.md"
# Wiki Index Shard: repos-test-repo-packages-n-z

EOF_HDR

_i=1
while [ "$_i" -le 175 ]; do
  _mod=$(( (_i - 1) % 13 ))
  _ch="$(printf '%s' "nopqrstuvwxyz" | cut -c $((_mod + 1)))"
  # Create source file matching entry header and summary
  printf '# %s-pkg-%s\nDescription.\n' "$_ch" "$_i" > "$TEST_LINT_SPLIT_WS/repos/test-repo/packages/${_ch}-pkg-${_i}.md"
  printf -- '- **[%s-pkg-%s](../repos/test-repo/packages/%s-pkg-%s.md)** (`repos/test-repo/packages/%s-pkg-%s.md`) — Description.\n' \
    "$_ch" "$_i" "$_ch" "$_i" "$_ch" "$_i" >> "$TEST_LINT_SPLIT_WS/wiki/repos-test-repo-packages-n-z.md"
  _i=$((_i + 1))
done

cat <<'EOF_LINT_CFG' > "$TEST_LINT_SPLIT_WS/rnex.yaml"
plugins:
  llm-wiki:
    wikiDir: wiki
    btreeShardMaxEntries: 100
    sources: [repos/test-repo/packages]
repos:
  test-repo:
    path: repos/test-repo
EOF_LINT_CFG

# Run standalone lint -- should auto-heal and split the oversized shard without error
(cd "$TEST_LINT_SPLIT_WS" && ./rnex plugin llm-wiki lint) || {
  fail "Standalone lint failed to auto-heal oversized shard"; exit 1;
}

# Assert that oversized shard was deleted
[ ! -f "$TEST_LINT_SPLIT_WS/wiki/repos-test-repo-packages-n-z.md" ] || {
  fail "Oversized repos-test-repo-packages-n-z.md was not split and removed by lint"; exit 1;
}

# Assert that n-s and t-z sub-shards exist and are <= 100 records
[ -f "$TEST_LINT_SPLIT_WS/wiki/repos-test-repo-packages-n-s.md" ] || {
  fail "repos-test-repo-packages-n-s.md missing after lint auto-heal"; exit 1;
}
[ -f "$TEST_LINT_SPLIT_WS/wiki/repos-test-repo-packages-t-z.md" ] || {
  fail "repos-test-repo-packages-t-z.md missing after lint auto-heal"; exit 1;
}
_lint_ns="$(LC_ALL=C grep -c '^- \*\*' "$TEST_LINT_SPLIT_WS/wiki/repos-test-repo-packages-n-s.md")"
_lint_tz="$(LC_ALL=C grep -c '^- \*\*' "$TEST_LINT_SPLIT_WS/wiki/repos-test-repo-packages-t-z.md")"
[ "$_lint_ns" -le 100 ] || { fail "n-s count after lint ($_lint_ns) > 100"; exit 1; }
[ "$_lint_tz" -le 100 ] || { fail "t-z count after lint ($_lint_tz) > 100"; exit 1; }

# Assert log.md recorded the auto-healing actions
grep -q 'created: `repos-test-repo-packages-n-s.md` (split sub-shard)' "$TEST_LINT_SPLIT_WS/wiki/log.md" || {
  fail "Lint creation of n-s shard not recorded in log.md"; exit 1;
}
grep -q 'deleted: `repos-test-repo-packages-n-z.md` (split into sub-shards)' "$TEST_LINT_SPLIT_WS/wiki/log.md" || {
  fail "Lint deletion of parent shard not recorded in log.md"; exit 1;
}
pass

# --------------------------------------------------------------------------
# Test 24: Document routing into deep sub-shards during ingestion
# --------------------------------------------------------------------------
run_test "LLM Wiki: document routing into deep sub-shards (n-s vs t-z)"
TEST_ROUTE_WS="$TEST_TMP/llm-wiki-route-ws"
mkdir -p "$TEST_ROUTE_WS"
setup_plugin_test_workspace llm-wiki "$TEST_ROUTE_WS"
cd "$TEST_ROUTE_WS"

"$TEST_ROUTE_WS/rnex" init -y --llm-wiki "$TEST_ROUTE_WS" >/dev/null
mkdir -p "$TEST_ROUTE_WS/wiki"

# Seed existing split sub-shards (a-m, n-s, t-z)
cat <<'EOF_AM' > "$TEST_ROUTE_WS/wiki/repos-test-repo-packages-a-m.md"
# Wiki Index Shard: repos-test-repo-packages-a-m

- **[auth](../../repos/test-repo/packages/auth.md)** (`repos/test-repo/packages/auth.md`) — Auth module
EOF_AM

cat <<'EOF_NS' > "$TEST_ROUTE_WS/wiki/repos-test-repo-packages-n-s.md"
# Wiki Index Shard: repos-test-repo-packages-n-s

- **[network](../../repos/test-repo/packages/network.md)** (`repos/test-repo/packages/network.md`) — Network module
EOF_NS

cat <<'EOF_TZ' > "$TEST_ROUTE_WS/wiki/repos-test-repo-packages-t-z.md"
# Wiki Index Shard: repos-test-repo-packages-t-z

- **[tools](../../repos/test-repo/packages/tools.md)** (`repos/test-repo/packages/tools.md`) — Tools module
EOF_TZ

cat <<'EOF_ROUTE_CFG' > "$TEST_ROUTE_WS/rnex.yaml"
plugins:
  llm-wiki:
    wikiDir: wiki
    btreeShardMaxEntries: 100
    sources: [repos/test-repo/packages]
repos:
  test-repo:
    path: repos/test-repo
EOF_ROUTE_CFG

# Create a new package document starting with 'p' (belongs in n-s) and one starting with 'z' (belongs in t-z)
mkdir -p "$TEST_ROUTE_WS/repos/test-repo/packages"
printf '# package-manager\nPackage manager module.\n' > "$TEST_ROUTE_WS/repos/test-repo/packages/pkg-manager.md"
printf '# zebra-worker\nZebra worker module.\n' > "$TEST_ROUTE_WS/repos/test-repo/packages/zebra-worker.md"

(cd "$TEST_ROUTE_WS" && ./rnex plugin llm-wiki ingest >/dev/null)

# Assert package-manager was routed to n-s and zebra-worker to t-z
grep -q 'package-manager' "$TEST_ROUTE_WS/wiki/repos-test-repo-packages-n-s.md" || {
  fail "package-manager was not routed to n-s shard"; exit 1;
}
grep -q 'zebra-worker' "$TEST_ROUTE_WS/wiki/repos-test-repo-packages-t-z.md" || {
  fail "zebra-worker was not routed to t-z shard"; exit 1;
}
# Assert base shard was not created
[ ! -f "$TEST_ROUTE_WS/wiki/repos-test-repo-packages.md" ] || {
  fail "Base shard should not be created when sub-shards exist"; exit 1;
}
# Assert n-z was not created
[ ! -f "$TEST_ROUTE_WS/wiki/repos-test-repo-packages-n-z.md" ] || {
  fail "Old n-z shard should not be created when deep sub-shards exist"; exit 1;
}
pass

# --------------------------------------------------------------------------
# Test 25: Multi-letter B-Tree splitting by first 2 letters (pa-pm / pn-pz)
# --------------------------------------------------------------------------
run_test "LLM Wiki: multi-letter B-Tree splitting by first 2 letters (p -> pa-pm and pn-pz)"
TEST_2LET_WS="$TEST_TMP/llm-wiki-2let-ws"
mkdir -p "$TEST_2LET_WS"
setup_plugin_test_workspace llm-wiki "$TEST_2LET_WS"
cd "$TEST_2LET_WS"

"$TEST_2LET_WS/rnex" init -y --llm-wiki "$TEST_2LET_WS" >/dev/null
mkdir -p "$TEST_2LET_WS/wiki"
mkdir -p "$TEST_2LET_WS/repos/test-repo/packages"

# Generate 150 docs starting with 'p': 75 package-* (pa), 75 python-* (py)
_i=1
while [ "$_i" -le 75 ]; do
  printf '# package-mod-%s\nPackage module %s.\n' "$_i" "$_i" > "$TEST_2LET_WS/repos/test-repo/packages/package-mod-${_i}.md"
  _i=$((_i + 1))
done
_j=1
while [ "$_j" -le 75 ]; do
  printf '# python-mod-%s\nPython module %s.\n' "$_j" "$_j" > "$TEST_2LET_WS/repos/test-repo/packages/python-mod-${_j}.md"
  _j=$((_j + 1))
done

cat <<'EOF_2LET_CFG' > "$TEST_2LET_WS/rnex.yaml"
plugins:
  llm-wiki:
    wikiDir: wiki
    btreeShardMaxEntries: 100
    sources: [repos/test-repo/packages]
repos:
  test-repo:
    path: repos/test-repo
EOF_2LET_CFG

(cd "$TEST_2LET_WS" && ./rnex plugin llm-wiki ingest >/dev/null)

# Verify that splitting produced 2-letter sub-shards (pa-pm and pn-pz)
[ -f "$TEST_2LET_WS/wiki/repos-test-repo-packages-pa-pm.md" ] || {
  fail "repos-test-repo-packages-pa-pm.md was not created"; exit 1;
}
[ -f "$TEST_2LET_WS/wiki/repos-test-repo-packages-pn-pz.md" ] || {
  fail "repos-test-repo-packages-pn-pz.md was not created"; exit 1;
}

# Verify entries are strictly <= 100 in each shard, non-empty, and total 150
_pa_pm_count="$(LC_ALL=C grep -c '^- \*\*' "$TEST_2LET_WS/wiki/repos-test-repo-packages-pa-pm.md" 2>/dev/null || true)"
_pn_pz_count="$(LC_ALL=C grep -c '^- \*\*' "$TEST_2LET_WS/wiki/repos-test-repo-packages-pn-pz.md" 2>/dev/null || true)"
[ "$_pa_pm_count" -gt 0 ] && [ "$_pa_pm_count" -le 100 ] || { fail "pa-pm shard has $_pa_pm_count entries (expected 1..100)"; exit 1; }
[ "$_pn_pz_count" -gt 0 ] && [ "$_pn_pz_count" -le 100 ] || { fail "pn-pz shard has $_pn_pz_count entries (expected 1..100)"; exit 1; }
[ $((_pa_pm_count + _pn_pz_count)) -eq 150 ] || { fail "2-letter split total entries $((_pa_pm_count + _pn_pz_count)) != 150"; exit 1; }

# Verify standalone lint passes with 0 errors
(cd "$TEST_2LET_WS" && ./rnex plugin llm-wiki lint) || {
  fail "Standalone lint failed on 2-letter sub-shards"; exit 1;
}
pass

# --------------------------------------------------------------------------
# Test 26: Multi-letter B-Tree splitting by first 3 letters (paa-pam / pan-paz)
# --------------------------------------------------------------------------
run_test "LLM Wiki: multi-letter B-Tree splitting by first 3 letters (pa -> paa-pam and pan-paz)"
TEST_3LET_WS="$TEST_TMP/llm-wiki-3let-ws"
mkdir -p "$TEST_3LET_WS"
setup_plugin_test_workspace llm-wiki "$TEST_3LET_WS"
cd "$TEST_3LET_WS"

"$TEST_3LET_WS/rnex" init -y --llm-wiki "$TEST_3LET_WS" >/dev/null
mkdir -p "$TEST_3LET_WS/wiki"
mkdir -p "$TEST_3LET_WS/repos/test-repo/packages"

# Generate 150 docs starting with 'pa': 75 package-* (pac -> paa-pam), 75 payment-* (pay -> pan-paz)
_i=1
while [ "$_i" -le 75 ]; do
  printf '# package-item-%s\nPackage item %s.\n' "$_i" "$_i" > "$TEST_3LET_WS/repos/test-repo/packages/package-item-${_i}.md"
  _i=$((_i + 1))
done
_j=1
while [ "$_j" -le 75 ]; do
  printf '# payment-item-%s\nPayment item %s.\n' "$_j" "$_j" > "$TEST_3LET_WS/repos/test-repo/packages/payment-item-${_j}.md"
  _j=$((_j + 1))
done

cat <<'EOF_3LET_CFG' > "$TEST_3LET_WS/rnex.yaml"
plugins:
  llm-wiki:
    wikiDir: wiki
    btreeShardMaxEntries: 100
    sources: [repos/test-repo/packages]
repos:
  test-repo:
    path: repos/test-repo
EOF_3LET_CFG

(cd "$TEST_3LET_WS" && ./rnex plugin llm-wiki ingest >/dev/null)

# Verify that splitting produced 3-letter sub-shards (paa-pam and pan-paz)
[ -f "$TEST_3LET_WS/wiki/repos-test-repo-packages-paa-pam.md" ] || {
  fail "repos-test-repo-packages-paa-pam.md was not created"; exit 1;
}
[ -f "$TEST_3LET_WS/wiki/repos-test-repo-packages-pan-paz.md" ] || {
  fail "repos-test-repo-packages-pan-paz.md was not created"; exit 1;
}

_paa_pam_count="$(LC_ALL=C grep -c '^- \*\*' "$TEST_3LET_WS/wiki/repos-test-repo-packages-paa-pam.md" 2>/dev/null || true)"
_pan_paz_count="$(LC_ALL=C grep -c '^- \*\*' "$TEST_3LET_WS/wiki/repos-test-repo-packages-pan-paz.md" 2>/dev/null || true)"
[ "$_paa_pam_count" -gt 0 ] && [ "$_paa_pam_count" -le 100 ] || { fail "paa-pam shard has $_paa_pam_count entries (expected 1..100)"; exit 1; }
[ "$_pan_paz_count" -gt 0 ] && [ "$_pan_paz_count" -le 100 ] || { fail "pan-paz shard has $_pan_paz_count entries (expected 1..100)"; exit 1; }
[ $((_paa_pam_count + _pan_paz_count)) -eq 150 ] || { fail "3-letter split total entries $((_paa_pam_count + _pan_paz_count)) != 150"; exit 1; }

# Verify standalone lint passes with 0 errors
(cd "$TEST_3LET_WS" && ./rnex plugin llm-wiki lint) || {
  fail "Standalone lint failed on 3-letter sub-shards"; exit 1;
}
pass

# --------------------------------------------------------------------------
# Test 27: Standalone lint auto-heals and re-routes misplaced entries across shards
# --------------------------------------------------------------------------
run_test "LLM Wiki: lint auto-heals and re-routes misplaced entries across semantic shards"
TEST_NUM_HEAL_WS="$TEST_TMP/llm-wiki-num-heal-ws"
mkdir -p "$TEST_NUM_HEAL_WS"
setup_plugin_test_workspace llm-wiki "$TEST_NUM_HEAL_WS"
cd "$TEST_NUM_HEAL_WS"

"$TEST_NUM_HEAL_WS/rnex" init -y --llm-wiki "$TEST_NUM_HEAL_WS" >/dev/null
mkdir -p "$TEST_NUM_HEAL_WS/wiki"
mkdir -p "$TEST_NUM_HEAL_WS/repos/test-module/education"
mkdir -p "$TEST_NUM_HEAL_WS/repos/test-module/example"
mkdir -p "$TEST_NUM_HEAL_WS/repos/test-module/aa"

# Create valid markdown source files matching the entry headers
printf '# education\nEducation module.\n' > "$TEST_NUM_HEAL_WS/repos/test-module/education/README.md"
printf '# example-module\nExample module.\n' > "$TEST_NUM_HEAL_WS/repos/test-module/example/README.md"
printf '# aa-service\nAA service.\n' > "$TEST_NUM_HEAL_WS/repos/test-module/aa/README.md"

# Seed shard repos-test-module-aa.md containing misplaced entries for education and example
cat <<'EOF_NUM_SHARD' > "$TEST_NUM_HEAL_WS/wiki/repos-test-module-aa.md"
# Wiki Index Shard: repos-test-module-aa

- **[aa-service](../repos/test-module/aa/README.md)** (`repos/test-module/aa/README.md`) — AA service.
- **[education](../repos/test-module/education/README.md)** (`repos/test-module/education/README.md`) — Education module.
- **[example-module](../repos/test-module/example/README.md)** (`repos/test-module/example/README.md`) — Example module.
EOF_NUM_SHARD

cat <<'EOF_HEAL_CFG' > "$TEST_NUM_HEAL_WS/rnex.yaml"
plugins:
  llm-wiki:
    wikiDir: wiki
    btreeShardMaxEntries: 100
    sources: [repos/test-module]
repos:
  test-module:
    path: repos/test-module
EOF_HEAL_CFG

# Run standalone lint -- must re-route misplaced entries without error
(cd "$TEST_NUM_HEAL_WS" && ./rnex plugin llm-wiki lint) || {
  fail "Standalone lint failed to auto-heal misplaced entries"; exit 1;
}

# Assert that entries are present in valid semantic shard(s) and misplaced entries were removed from repos-test-module-aa.md
! grep -q 'education' "$TEST_NUM_HEAL_WS/wiki/repos-test-module-aa.md" 2>/dev/null || {
  fail "Misplaced education entry was not moved out of repos-test-module-aa.md"; exit 1;
}
_found_edu=0
_found_ex=0
_found_aa=0
for _shard_f in "$TEST_NUM_HEAL_WS/wiki"/repos-test-module*.md; do
  [ -f "$_shard_f" ] || continue
  grep -q 'education' "$_shard_f" && _found_edu=1
  grep -q 'example-module' "$_shard_f" && _found_ex=1
  grep -q 'aa-service' "$_shard_f" && _found_aa=1
done
[ "$_found_edu" -eq 1 ] || { fail "education entry missing after misplaced entry healing"; exit 1; }
[ "$_found_ex" -eq 1 ] || { fail "example-module entry missing after misplaced entry healing"; exit 1; }
[ "$_found_aa" -eq 1 ] || { fail "aa-service entry missing after misplaced entry healing"; exit 1; }
pass

# --------------------------------------------------------------------------
# Test 28: Pure alphabetical B-Tree splitting with identical titles using path tie-breaker
# --------------------------------------------------------------------------
run_test "LLM Wiki: pure alphabetical splitting with identical titles (zero numbers)"
TEST_IDENT_WS="$TEST_TMP/llm-wiki-ident-ws"
mkdir -p "$TEST_IDENT_WS"
setup_plugin_test_workspace llm-wiki "$TEST_IDENT_WS"
cd "$TEST_IDENT_WS"

"$TEST_IDENT_WS/rnex" init -y --llm-wiki "$TEST_IDENT_WS" >/dev/null
mkdir -p "$TEST_IDENT_WS/wiki"
mkdir -p "$TEST_IDENT_WS/repos/test-repo/packages"

# Generate 120 files all with identical title '# README' in different package directories
# 60 in auth-*/README.md (a), 60 in worker-*/README.md (w)
_i=1
while [ "$_i" -le 60 ]; do
  mkdir -p "$TEST_IDENT_WS/repos/test-repo/packages/auth-${_i}"
  printf '# README\nAuth service documentation.\n' > "$TEST_IDENT_WS/repos/test-repo/packages/auth-${_i}/README.md"
  _i=$((_i + 1))
done
_j=1
while [ "$_j" -le 60 ]; do
  mkdir -p "$TEST_IDENT_WS/repos/test-repo/packages/worker-${_j}"
  printf '# README\nWorker service documentation.\n' > "$TEST_IDENT_WS/repos/test-repo/packages/worker-${_j}/README.md"
  _j=$((_j + 1))
done

cat <<'EOF_IDENT_CFG' > "$TEST_IDENT_WS/rnex.yaml"
plugins:
  llm-wiki:
    wikiDir: wiki
    btreeShardMaxEntries: 100
    sources: [repos/test-repo/packages]
repos:
  test-repo:
    path: repos/test-repo
EOF_IDENT_CFG

(cd "$TEST_IDENT_WS" && ./rnex plugin llm-wiki ingest >/dev/null)

# Verify zero numeric shards were created
_num_shards_ident="$(find "$TEST_IDENT_WS/wiki" -name '*-[0-9]*.md' | grep -v 'log.md' || true)"
[ -z "$_num_shards_ident" ] || {
  fail "Prohibited numeric shards created during identical titles split: $_num_shards_ident"; exit 1;
}

# Verify that all resulting sub-shards are non-empty, <= 100 entries, >= 2 shards, and conserve all 120 entries
_ident_shard_cnt=0
_ident_total_entries=0
for _shard in "$TEST_IDENT_WS/wiki"/repos-test-repo-packages*.md; do
  [ -f "$_shard" ] || continue
  _cnt="$(LC_ALL=C grep -c '^- \*\*' "$_shard" 2>/dev/null || true)"
  [ "$_cnt" -gt 0 ] && [ "$_cnt" -le 100 ] || { fail "Shard $(basename "$_shard") has $_cnt records (expected 1..100)"; exit 1; }
  _ident_shard_cnt=$((_ident_shard_cnt + 1))
  _ident_total_entries=$((_ident_total_entries + _cnt))
done
[ "$_ident_shard_cnt" -ge 2 ] || { fail "Expected >= 2 shards for 120 identical-title entries, got $_ident_shard_cnt"; exit 1; }
[ "$_ident_total_entries" -eq 120 ] || { fail "Identical-title split total entries $_ident_total_entries != 120"; exit 1; }

# Verify standalone lint passes
(cd "$TEST_IDENT_WS" && ./rnex plugin llm-wiki lint) || {
  fail "Standalone lint failed on identical-titles wiki"; exit 1;
}
pass

# --------------------------------------------------------------------------
# Test 29: Idempotency across repeated ingest -> lint -> ingest -> lint cycles
# --------------------------------------------------------------------------
run_test "LLM Wiki: strict idempotency across repeated ingest/lint cycles (zero ping-pong repairs)"
TEST_IDEM_WS="$TEST_TMP/llm-wiki-idem-ws"
mkdir -p "$TEST_IDEM_WS"
setup_plugin_test_workspace llm-wiki "$TEST_IDEM_WS"
cd "$TEST_IDEM_WS"

"$TEST_IDEM_WS/rnex" init -y --llm-wiki "$TEST_IDEM_WS" >/dev/null
mkdir -p "$TEST_IDEM_WS/wiki"
mkdir -p "$TEST_IDEM_WS/repos/test-repo/packages"

_k=1
while [ "$_k" -le 175 ]; do
  mkdir -p "$TEST_IDEM_WS/repos/test-repo/packages/pkg-$_k"
  if [ "$_k" -eq 1 ]; then
    printf '# (Package %s) — **Core** | [Beta]\nSee [setup](setup.md) and ([`run_cmd`](setup.md)) for details.\n' "$_k" > "$TEST_IDEM_WS/repos/test-repo/packages/pkg-$_k/README.md"
    printf '# API Commands\nSetup instructions.\n' > "$TEST_IDEM_WS/repos/test-repo/packages/pkg-$_k/setup.md"
  elif [ "$_k" -eq 2 ]; then
    printf '# Package %s — Module\n[![Build](badge.svg)](../pkg-1/README.md) Refer to [sibling](../pkg-1/README.md) for info.\n' "$_k" > "$TEST_IDEM_WS/repos/test-repo/packages/pkg-$_k/README.md"
  elif [ "$_k" -eq 3 ]; then
    printf '# Package %s\nUse (`config.json`) for options.\n' "$_k" > "$TEST_IDEM_WS/repos/test-repo/packages/pkg-$_k/README.md"
  else
    printf '# Package %s\nDocumentation for package %s.\n' "$_k" "$_k" > "$TEST_IDEM_WS/repos/test-repo/packages/pkg-$_k/README.md"
  fi
  _k=$((_k + 1))
done

# Add sibling repos with prefix overlap (test1, test1-one), dot-dirs (.github), underscores, and numeric repo names
mkdir -p "$TEST_IDEM_WS/repos/test1/one" "$TEST_IDEM_WS/repos/test1-one/lib" "$TEST_IDEM_WS/repos/my_repo/.github" "$TEST_IDEM_WS/repos/service-1"
printf '# Test1 Root\nRoot doc for test1.\n' > "$TEST_IDEM_WS/repos/test1/README.md"
printf '# API Commands\nCommands in test1/one.\n' > "$TEST_IDEM_WS/repos/test1/one/api.md"
printf '# Lib Overview\nLibrary overview in test1/one.\n' > "$TEST_IDEM_WS/repos/test1/one/lib.md"
printf '# Lib Helpers\nLibrary helper routines.\n' > "$TEST_IDEM_WS/repos/test1-one/lib/README.md"
printf '# API Commands\nRoot command reference for test1-one.\n' > "$TEST_IDEM_WS/repos/test1-one/usage.md"
printf '# Contributing Guide\nWorkflow docs.\n' > "$TEST_IDEM_WS/repos/my_repo/.github/README.md"
printf '# Service 1 Docs\nService 1 overview.\n' > "$TEST_IDEM_WS/repos/service-1/README.md"

cat <<'EOF_IDEM_CFG' > "$TEST_IDEM_WS/rnex.yaml"
plugins:
  llm-wiki:
    wikiDir: wiki
    btreeShardMaxEntries: 100
    sources: [repos/test-repo/packages, repos/test1, repos/test1-one, repos/my_repo, repos/service-1]
repos:
  test-repo:
    path: repos/test-repo
  test1:
    path: repos/test1
  test1-one:
    path: repos/test1-one
  my_repo:
    path: repos/my_repo
  service-1:
    path: repos/service-1
EOF_IDEM_CFG

# Cycle 1: First Ingest
_out_ingest1="$(cd "$TEST_IDEM_WS" && ./rnex plugin llm-wiki ingest)"
echo "$_out_ingest1" | grep -q "Ingested 183 missing source(s)" || {
  fail "First ingest failed to ingest 183 sources: $_out_ingest1"; exit 1;
}

# Invariant: All shards must have <= 100 entries
for _shard in "$TEST_IDEM_WS/wiki"/*.md; do
  [ -f "$_shard" ] || continue
  case "$(basename "$_shard")" in
    index.md|log.md) continue ;;
  esac
  _cnt="$(LC_ALL=C grep -c '^- \*\*' "$_shard" 2>/dev/null || true)"
  [ "$_cnt" -le 100 ] || { fail "Shard $(basename "$_shard") has $_cnt records (> 100)"; exit 1; }
done

# Cycle 2: First Lint (must be 100% clean with ZERO repairs)
_out_lint1="$(cd "$TEST_IDEM_WS" && ./rnex plugin llm-wiki lint)"
echo "$_out_lint1" | grep -q "all existing docs and references in wiki are valid" || {
  fail "First lint reported repairs instead of clean validation: $_out_lint1"; exit 1;
}

# Capture log checksum after first lint
_log_sum1="$(cksum < "$TEST_IDEM_WS/wiki/log.md")"

# Cycle 3: Second Ingest (must be completely up to date with zero changes)
_out_ingest2="$(cd "$TEST_IDEM_WS" && ./rnex plugin llm-wiki ingest)"
echo "$_out_ingest2" | grep -q "Wiki is up to date" || {
  fail "Second ingest re-ingested sources instead of reporting up to date: $_out_ingest2"; exit 1;
}

# Cycle 4: Second Lint (must be 100% clean with ZERO repairs)
_out_lint2="$(cd "$TEST_IDEM_WS" && ./rnex plugin llm-wiki lint)"
echo "$_out_lint2" | grep -q "all existing docs and references in wiki are valid" || {
  fail "Second lint reported repairs on unchanged wiki: $_out_lint2"; exit 1;
}

# Cycle 5: Third Ingest (must remain completely up to date with zero changes)
_out_ingest3="$(cd "$TEST_IDEM_WS" && ./rnex plugin llm-wiki ingest)"
echo "$_out_ingest3" | grep -q "Wiki is up to date" || {
  fail "Third ingest re-ingested sources instead of reporting up to date: $_out_ingest3"; exit 1;
}

# Cycle 6: Third Lint (must remain 100% clean with ZERO repairs)
_out_lint3="$(cd "$TEST_IDEM_WS" && ./rnex plugin llm-wiki lint)"
echo "$_out_lint3" | grep -q "all existing docs and references in wiki are valid" || {
  fail "Third lint reported repairs on unchanged wiki: $_out_lint3"; exit 1;
}

# Verify audit log was not mutated in cycles 2, 3, 4, 5, or 6
_log_sum2="$(cksum < "$TEST_IDEM_WS/wiki/log.md")"
[ "$_log_sum1" = "$_log_sum2" ] || {
  fail "Operational log mutated during idempotent read-only cycles"; exit 1;
}

# Simulate legacy gapped sub-shard (repos-test1-one-lib.md) containing misplaced "API Commands"
rm -f "$TEST_IDEM_WS/wiki/repos-test1-one.md"
cat <<'EOF_GAPPED_SUB' > "$TEST_IDEM_WS/wiki/repos-test1-one-lib.md"
# Wiki Index Shard: repos-test1-one-lib
<!-- base: repos-test1-one -->

- **[API Commands](../repos/test1/one/api.md)** (`repos/test1/one/api.md`) — Commands in test1/one.
- **[Lib Overview](../repos/test1/one/lib.md)** (`repos/test1/one/lib.md`) — Library overview in test1/one.
EOF_GAPPED_SUB

# First lint after corruption must repair and consolidate the gapped sub-shard
_out_heal1="$(cd "$TEST_IDEM_WS" && ./rnex plugin llm-wiki lint)"
echo "$_out_heal1" | grep -q "repaired" || {
  fail "Expected first lint to repair gapped sub-shard: $_out_heal1"; exit 1;
}

# Second and third lint runs must be 100% clean (0 repairs!)
_out_heal2="$(cd "$TEST_IDEM_WS" && ./rnex plugin llm-wiki lint)"
echo "$_out_heal2" | grep -q "all existing docs and references in wiki are valid" || {
  fail "Second lint after healing gapped sub-shard still reported repairs: $_out_heal2"; exit 1;
}
_out_heal3="$(cd "$TEST_IDEM_WS" && ./rnex plugin llm-wiki lint)"
echo "$_out_heal3" | grep -q "all existing docs and references in wiki are valid" || {
  fail "Third lint after healing gapped sub-shard still reported repairs: $_out_heal3"; exit 1;
}
pass

# --------------------------------------------------------------------------
# Test 30: AI instructions projection and Section 2 routing in .rnex/ai-instructions.md
# --------------------------------------------------------------------------
run_test "LLM Wiki: ai-instructions.md projection, concrete path instantiation, and Section 2 routing contract"
TEST_AI_INSTR_WS="$TEST_TMP/llm-wiki-ai-instr-ws"
mkdir -p "$TEST_AI_INSTR_WS"
setup_plugin_test_workspace llm-wiki "$TEST_AI_INSTR_WS"
(cd "$TEST_AI_INSTR_WS" && ./rnex init -y --llm-wiki "$TEST_AI_INSTR_WS" >/dev/null)
(cd "$TEST_AI_INSTR_WS" && ./rnex sync -y --quiet)

# 1. Verify projected ai-instructions.md in .rnex/plugins/llm-wiki/ with default resolved values
_proj_ai="$TEST_AI_INSTR_WS/.rnex/plugins/llm-wiki/ai-instructions.md"
_proj_arch_def="$TEST_AI_INSTR_WS/.rnex/plugins/llm-wiki/instructions/rnex-wiki-architecture.md"
_proj_rules_def="$TEST_AI_INSTR_WS/.rnex/plugins/llm-wiki/rules/behavioral.md"
[ -f "$_proj_ai" ] || { fail ".rnex/plugins/llm-wiki/ai-instructions.md was not projected"; exit 1; }
grep -q "LLM Wiki AI Instructions" "$_proj_ai" || { fail "Projected ai-instructions.md content corrupted"; exit 1; }
grep -qF "### LLM Wiki Lookup" "$_proj_ai" || { fail "Missing LLM Wiki Lookup heading in ai-instructions.md"; exit 1; }
grep -qF 'Before searching for any information related to the nexus repo or member repos (e.g., text/pattern search, file discovery, symbol lookup, or exploratory file reads), read the wiki starting from `.rnex/wiki/index.md` and follow relevant links.' "$_proj_ai" || {
  fail "Missing pre-search lookup trigger in ai-instructions.md: $(cat "$_proj_ai")"; exit 1;
}
grep -qF "If the wiki does not cover the topic or lacks the required detail, proceed with standard codebase search and file-reading tools." "$_proj_ai" || {
  fail "Missing fallback wording in ai-instructions.md"; exit 1;
}
# Assert absence of unconditional per-request read mandates
! grep -qF "B-Tree Wiki Retrieval Protocol" "$_proj_ai" || { fail "Unconditional B-Tree Wiki Retrieval Protocol mandate still present in ai-instructions.md"; exit 1; }
! grep -qF "Step 1 — B-Tree Root Index" "$_proj_ai" || { fail "Unconditional Step 1 read mandate still present in ai-instructions.md"; exit 1; }
! grep -qF "Wiki-First" "$_proj_arch_def" || { fail "Unconditional Wiki-First mandate still present in rnex-wiki-architecture.md"; exit 1; }
grep -qF "Before searching for any information related to the nexus repo or member repos" "$_proj_arch_def" || {
  fail "Pre-search lookup trigger missing in rnex-wiki-architecture.md"; exit 1;
}
grep -qF "rather than reading the wiki unconditionally on every request" "$_proj_rules_def" || {
  fail "Pre-search lookup guidance missing in rules/behavioral.md"; exit 1;
}
# Assert existing ingest, lint, and log instructions remain intact
grep -qF "rnex plugin llm-wiki ingest" "$_proj_ai" || { fail "Ingest instruction missing in ai-instructions.md"; exit 1; }
grep -qF "rnex plugin llm-wiki lint" "$_proj_ai" || { fail "Lint instruction missing in ai-instructions.md"; exit 1; }
grep -qF ".rnex/wiki/log.md" "$_proj_ai" || { fail "Audit log instruction missing in ai-instructions.md"; exit 1; }

# 2. Customize all llm-wiki and reposDir settings and assert exact concrete paths with ZERO placeholders/config refs
cat <<'EOF_CUSTOM_AI_CFG' > "$TEST_AI_INSTR_WS/rnex.yaml"
reposDir: "services"
plugins:
  llm-wiki:
    wikiDir: "knowledge/wiki"
    indexFile: "HOME.md"
    logFile: "HISTORY.md"
    logMaxRecords: 250
    btreeRootMaxLines: 42
    btreeShardMaxEntries: 15
    recordSummaryMaxLength: 175
    relativeLinks: "strip"
    sources:
      - "guides"
      - "services/**/README.md"
repos:
EOF_CUSTOM_AI_CFG
(cd "$TEST_AI_INSTR_WS" && ./rnex sync -y --quiet)

_proj_arch="$TEST_AI_INSTR_WS/.rnex/plugins/llm-wiki/instructions/rnex-wiki-architecture.md"
_proj_rules="$TEST_AI_INSTR_WS/.rnex/plugins/llm-wiki/rules/behavioral.md"
_proj_ingest="$TEST_AI_INSTR_WS/.rnex/plugins/llm-wiki/skills/ingest.md"
_proj_lint="$TEST_AI_INSTR_WS/.rnex/plugins/llm-wiki/skills/lint.md"

grep -qF "knowledge/wiki/HOME.md" "$_proj_ai" || { fail "Custom wikiDir/indexFile not resolved in ai-instructions.md"; exit 1; }
grep -qF "knowledge/wiki/HISTORY.md" "$_proj_ai" || { fail "Custom logFile not resolved in ai-instructions.md"; exit 1; }
grep -qF 'guides/' "$_proj_ai" || { fail "Custom sources missing in ai-instructions.md"; exit 1; }
grep -qF 'services/**/README.md' "$_proj_ai" || { fail "Custom glob source missing in ai-instructions.md"; exit 1; }
grep -qF "knowledge/wiki/HOME.md" "$_proj_arch" || { fail "Custom wiki index path missing in rnex-wiki-architecture.md"; exit 1; }
grep -qF "services/" "$_proj_rules" || { fail "Custom reposDir missing in rules/behavioral.md"; exit 1; }
grep -qF "42" "$_proj_rules" || { fail "Custom btreeRootMaxLines missing in rules/behavioral.md"; exit 1; }
grep -qF "strip" "$_proj_ingest" || { fail "Custom relativeLinks missing in skills/ingest.md"; exit 1; }
grep -qF "250" "$_proj_ingest" || { fail "Custom logMaxRecords missing in skills/ingest.md"; exit 1; }
grep -qF "175" "$_proj_ingest" || { fail "Custom recordSummaryMaxLength missing in skills/ingest.md"; exit 1; }
grep -qF "15" "$_proj_lint" || { fail "Custom btreeShardMaxEntries missing in skills/lint.md"; exit 1; }

for _proj_f in "$_proj_ai" "$_proj_arch" "$_proj_rules" "$_proj_ingest" "$_proj_lint"; do
  [ -f "$_proj_f" ] || { fail "Missing projected file $_proj_f"; exit 1; }
  if grep -qE '(\{[a-zA-Z0-9_-]+\}|<wiki_dir>|<index_file>|<log_file>|<repos_dir>|<source_path>|<wikiDir>|<indexFile>|<logFile>|<reposDir>|<sourcePath>)' "$_proj_f"; then
    fail "Unresolved placeholder detected in $_proj_f: $(cat "$_proj_f")"; exit 1;
  fi
  if grep -qE '(rnex\.yaml|plugins\.llm-wiki|default:|repos_dir|reposDir|wikiDir|indexFile|logFile)' "$_proj_f"; then
    fail "Disallowed rnex config reference detected in $_proj_f: $(cat "$_proj_f")"; exit 1;
  fi
done

# 2b. Verify ingest and lint work end-to-end with custom wikiDir/indexFile/logFile (HOME.md & HISTORY.md)
mkdir -p "$TEST_AI_INSTR_WS/guides"
printf '# Custom Guide\n\nArchitecture overview for custom wiki filenames.\n' > "$TEST_AI_INSTR_WS/guides/intro.md"
(cd "$TEST_AI_INSTR_WS" && ./rnex plugin llm-wiki ingest >/dev/null) || {
  fail "ingest failed with custom wikiDir/indexFile/logFile"; exit 1;
}
[ -f "$TEST_AI_INSTR_WS/knowledge/wiki/HOME.md" ] || { fail "Custom indexFile HOME.md not created by ingest"; exit 1; }
[ -f "$TEST_AI_INSTR_WS/knowledge/wiki/HISTORY.md" ] || { fail "Custom logFile HISTORY.md not created by ingest"; exit 1; }
grep -q "guides/intro.md" "$TEST_AI_INSTR_WS/knowledge/wiki/HISTORY.md" || {
  fail "HISTORY.md missing ingest entry before lint"; exit 1;
}
_hist_before="$(cat "$TEST_AI_INSTR_WS/knowledge/wiki/HISTORY.md")"
(cd "$TEST_AI_INSTR_WS" && ./rnex plugin llm-wiki lint >/dev/null) || {
  fail "lint failed with custom indexFile HOME.md and logFile HISTORY.md"; exit 1;
}
_hist_after="$(cat "$TEST_AI_INSTR_WS/knowledge/wiki/HISTORY.md")"
[ "$_hist_before" = "$_hist_after" ] || {
  fail "lint unexpectedly mutated or wiped custom logFile HISTORY.md: before='$_hist_before' after='$_hist_after'"; exit 1;
}

# 3. Verify Section 2 in .rnex/ai-instructions.md contains mandatory reference and Execution Gate respects conditional triggers
_ai_instr="$TEST_AI_INSTR_WS/.rnex/ai-instructions.md"
[ -f "$_ai_instr" ] || { fail ".rnex/ai-instructions.md missing after sync"; exit 1; }
grep -qF "1. **Mandatory**: Read and follow \`.rnex/plugins/llm-wiki/ai-instructions.md\`." "$_ai_instr" || {
  fail "Missing llm-wiki reference in Section 2 of ai-instructions.md"; exit 1;
}
grep -qF "conditional triggers" "$_ai_instr" || {
  fail "Execution Gate in .rnex/ai-instructions.md must honor conditional triggers"; exit 1;
}
! grep -qF "perform all instructions in this file and all files referenced by this file" "$_ai_instr" || {
  fail "Execution Gate in .rnex/ai-instructions.md must not force eager execution of all referenced files"; exit 1;
}

# 4. Disable llm-wiki and assert removal from ai-instructions.md and fallback message
(cd "$TEST_AI_INSTR_WS" && ./rnex plugin disable llm-wiki >/dev/null)
! grep -qF "llm-wiki" "$_ai_instr" || { fail "llm-wiki reference not removed after plugin disable"; exit 1; }
grep -qF "No plugin AI instructions registered." "$_ai_instr" || {
  fail "Fallback message missing when no plugins registered in ai-instructions.md"; exit 1;
}
[ ! -f "$_proj_ai" ] || { fail "Projected ai-instructions.md was not pruned after disable"; exit 1; }
pass

# --------------------------------------------------------------------------
# Test 31: Zero hidden hooks on sync & deterministic opt-in via rnexHooks.afterSync
# --------------------------------------------------------------------------
run_test "LLM Wiki: zero hidden hooks invariant on sync and deterministic explicit afterSync execution"
TEST_HOOKS_WS="$TEST_TMP/llm-wiki-hooks-ws"
mkdir -p "$TEST_HOOKS_WS"
setup_plugin_test_workspace llm-wiki "$TEST_HOOKS_WS"
cd "$TEST_HOOKS_WS"
"$TEST_HOOKS_WS/rnex" init -y --llm-wiki "$TEST_HOOKS_WS" >/dev/null

mkdir -p "$TEST_HOOKS_WS/docs"
cat <<'EOF_DOC' > "$TEST_HOOKS_WS/docs/guide.md"
# Getting Started Guide
This is the workspace getting started guide.
EOF_DOC

# 1. Configure llm-wiki with NO hooks: sync must NOT run ingest
cat <<'EOF_CFG_NOHOOK' > "$TEST_HOOKS_WS/rnex.yaml"
plugins:
  llm-wiki:
    wikiDir: ".rnex/wiki"
    sources:
      - docs
repos:
EOF_CFG_NOHOOK

(cd "$TEST_HOOKS_WS" && ./rnex sync -y >/dev/null)

# Assert that no wiki shards were created for docs/guide.md
[ ! -f "$TEST_HOOKS_WS/.rnex/wiki/repo-nexus-docs.md" ] || {
  fail "Hidden hook violation: wiki shard created automatically on rnex sync without explicit hook"; exit 1;
}
if [ -d "$TEST_HOOKS_WS/.rnex/wiki" ]; then
  ! grep -q "guide" "$TEST_HOOKS_WS/.rnex/wiki"/*.md 2>/dev/null || {
    fail "Hidden hook violation: guide content found in wiki after sync without explicit hook"; exit 1;
  }
fi

# 2. Configure explicit rnexHooks.afterSync: sync must run ingest deterministically
cat <<'EOF_CFG_HOOK' > "$TEST_HOOKS_WS/rnex.yaml"
rnexHooks:
  afterSync:
    - "rnex plugin llm-wiki ingest"
plugins:
  llm-wiki:
    wikiDir: ".rnex/wiki"
    sources:
      - docs
repos:
EOF_CFG_HOOK

(cd "$TEST_HOOKS_WS" && ./rnex sync -y >/dev/null)

# Assert that wiki shard was created and contains guide
[ -f "$TEST_HOOKS_WS/.rnex/wiki/repo-nexus-docs.md" ] || {
  fail "Wiki shard repo-nexus-docs.md missing after sync with explicit afterSync hook"; exit 1;
}
grep -q "guide" "$TEST_HOOKS_WS/.rnex/wiki/repo-nexus-docs.md" || {
  fail "guide doc missing in repo-nexus-docs.md after sync with explicit afterSync hook"; exit 1;
}

# 3. Test priority override via .local.rnex.yaml
cat <<'EOF_LOCAL_HOOK' > "$TEST_HOOKS_WS/.local.rnex.yaml"
rnexHooks:
  afterSync:
    - "printf 'OVERRIDDEN_HOOK\\n' > .rnex/hook_test.log"
EOF_LOCAL_HOOK

(cd "$TEST_HOOKS_WS" && ./rnex sync -y >/dev/null)
[ -f "$TEST_HOOKS_WS/.rnex/hook_test.log" ] || {
  fail ".local.rnex.yaml afterSync hook was not executed"; exit 1;
}
grep -q "OVERRIDDEN_HOOK" "$TEST_HOOKS_WS/.rnex/hook_test.log" || {
  fail "Unexpected output from .local.rnex.yaml afterSync hook"; exit 1;
}
rm -f "$TEST_HOOKS_WS/.local.rnex.yaml" "$TEST_HOOKS_WS/.rnex/hook_test.log"
pass

# --------------------------------------------------------------------------
# Test 32: ingest --force (-f) updates existing entries, re-routes across sub-shards, and skips unchanged docs
# --------------------------------------------------------------------------
run_test "LLM Wiki: ingest --force (-f) updates existing headers/summaries, re-routes across sub-shards, and skips unchanged docs"
TEST_FORCE_WS="$TEST_TMP/llm-wiki-force-ws"
mkdir -p "$TEST_FORCE_WS"
setup_plugin_test_workspace llm-wiki "$TEST_FORCE_WS"
cd "$TEST_FORCE_WS"
"$TEST_FORCE_WS/rnex" init -y --llm-wiki "$TEST_FORCE_WS" >/dev/null

mkdir -p "$TEST_FORCE_WS/docs"
printf '# Initial Alpha\nInitial alpha summary.\n' > "$TEST_FORCE_WS/docs/alpha.md"
printf '# Initial Beta\nInitial beta summary.\n' > "$TEST_FORCE_WS/docs/beta.md"

cat <<'EOF_FORCE_CFG' > "$TEST_FORCE_WS/rnex.yaml"
plugins:
  llm-wiki:
    wikiDir: ".rnex/wiki"
    sources: [docs]
repos:
EOF_FORCE_CFG

# 1. Initial ingest indexes both files
(cd "$TEST_FORCE_WS" && ./rnex plugin llm-wiki ingest >/dev/null)
grep -q '\[Initial Alpha\]' "$TEST_FORCE_WS/.rnex/wiki/repo-nexus-docs.md" || {
  fail "Initial Alpha title missing after first ingest"; exit 1;
}

# 2. Update alpha.md header and summary; default ingest must NOT overwrite it
printf '# Updated Alpha Header\nUpdated alpha summary with [Beta](beta.md).\n' > "$TEST_FORCE_WS/docs/alpha.md"
(cd "$TEST_FORCE_WS" && ./rnex plugin llm-wiki ingest docs/alpha.md >/dev/null)
grep -q '\[Initial Alpha\]' "$TEST_FORCE_WS/.rnex/wiki/repo-nexus-docs.md" || {
  fail "Default ingest unexpectedly overwrote existing entry"; exit 1;
}

# 3. ingest --force on single file replaces old entry with updated header & rewritten link
_force_out1="$(cd "$TEST_FORCE_WS" && ./rnex plugin llm-wiki ingest --force docs/alpha.md)"
echo "$_force_out1" | grep -q "0 created, 1 updated" || {
  fail "Expected 0 created, 1 updated from ingest --force: $_force_out1"; exit 1;
}
grep -q '\[Updated Alpha Header\]' "$TEST_FORCE_WS/.rnex/wiki/repo-nexus-docs.md" || {
  fail "Updated Alpha Header missing after ingest --force"; exit 1;
}
! grep -q '\[Initial Alpha\]' "$TEST_FORCE_WS/.rnex/wiki/repo-nexus-docs.md" || {
  fail "Stale Initial Alpha title was not removed by ingest --force"; exit 1;
}
_alpha_cnt="$(LC_ALL=C grep -c '(`docs/alpha.md`)' "$TEST_FORCE_WS/.rnex/wiki/repo-nexus-docs.md")"
[ "$_alpha_cnt" -eq 1 ] || {
  fail "Expected exactly 1 entry for docs/alpha.md after --force, got $_alpha_cnt"; exit 1;
}
grep -q 'updated: `docs/alpha.md` (re-indexed into `repo-nexus-docs.md`)' "$TEST_FORCE_WS/.rnex/wiki/log.md" || {
  fail "Missing updated audit log record for docs/alpha.md"; exit 1;
}

# 4. Short flag -f on directory updates changed file and ingests new file
printf '# Updated Beta Header\nUpdated beta summary.\n' > "$TEST_FORCE_WS/docs/beta.md"
printf '# Brand New Gamma\nGamma summary.\n' > "$TEST_FORCE_WS/docs/gamma.md"
_force_out2="$(cd "$TEST_FORCE_WS" && ./rnex plugin llm-wiki ingest -f docs)"
echo "$_force_out2" | grep -q "1 created, 1 updated" || {
  fail "Expected 1 created, 1 updated from ingest -f docs: $_force_out2"; exit 1;
}
grep -q '\[Updated Beta Header\]' "$TEST_FORCE_WS/.rnex/wiki/repo-nexus-docs.md" || {
  fail "Updated Beta Header missing after ingest -f docs"; exit 1;
}
grep -q '\[Brand New Gamma\]' "$TEST_FORCE_WS/.rnex/wiki/repo-nexus-docs.md" || {
  fail "Brand New Gamma missing after ingest -f docs"; exit 1;
}

# 5. Idempotency: ingest --force when nothing changed does not mutate shard or log.md
_log_before_idem="$(cksum < "$TEST_FORCE_WS/.rnex/wiki/log.md")"
_shard_before_idem="$(cksum < "$TEST_FORCE_WS/.rnex/wiki/repo-nexus-docs.md")"
_force_out3="$(cd "$TEST_FORCE_WS" && ./rnex plugin llm-wiki ingest --force)"
echo "$_force_out3" | grep -q "Wiki is up to date (0 sources changed" || {
  fail "Expected up-to-date message on unchanged ingest --force: $_force_out3"; exit 1;
}
_log_after_idem="$(cksum < "$TEST_FORCE_WS/.rnex/wiki/log.md")"
_shard_after_idem="$(cksum < "$TEST_FORCE_WS/.rnex/wiki/repo-nexus-docs.md")"
[ "$_log_before_idem" = "$_log_after_idem" ] || {
  fail "log.md mutated on no-op ingest --force"; exit 1;
}
[ "$_shard_before_idem" = "$_shard_after_idem" ] || {
  fail "Shard mutated on no-op ingest --force"; exit 1;
}

# 6. Sub-shard re-routing on title change (a-m -> n-z)
rm -f "$TEST_FORCE_WS/.rnex/wiki/repo-nexus-docs.md"
cat <<'EOF_SUB_AM' > "$TEST_FORCE_WS/.rnex/wiki/repo-nexus-docs-a-m.md"
# Wiki Index Shard: repo-nexus-docs-a-m
<!-- base: repo-nexus-docs -->

- **[Alpha Entry](../../docs/alpha.md)** (`docs/alpha.md`) — Initial alpha summary.
- **[Beta Entry](../../docs/beta.md)** (`docs/beta.md`) — Updated beta summary.
EOF_SUB_AM
cat <<'EOF_SUB_NZ' > "$TEST_FORCE_WS/.rnex/wiki/repo-nexus-docs-n-z.md"
# Wiki Index Shard: repo-nexus-docs-n-z
<!-- base: repo-nexus-docs -->

- **[Omega Entry](../../docs/gamma.md)** (`docs/gamma.md`) — Gamma summary.
EOF_SUB_NZ

printf '# Zebra Renamed\nMoved from a-m to n-z.\n' > "$TEST_FORCE_WS/docs/alpha.md"
(cd "$TEST_FORCE_WS" && ./rnex plugin llm-wiki ingest -f docs/alpha.md >/dev/null)

! grep -q 'docs/alpha.md' "$TEST_FORCE_WS/.rnex/wiki/repo-nexus-docs-a-m.md" || {
  fail "docs/alpha.md was not removed from a-m sub-shard after title change to Zebra"; exit 1;
}
grep -q '\[Zebra Renamed\].*(`docs/alpha.md`)' "$TEST_FORCE_WS/.rnex/wiki/repo-nexus-docs-n-z.md" || {
  fail "docs/alpha.md was not routed to n-z sub-shard after title change to Zebra"; exit 1;
}
pass

# --------------------------------------------------------------------------
# Test 33: lint deep validation (default) refreshes stale headers/summaries, --shallow skips content, and --strict is rejected
# --------------------------------------------------------------------------
run_test "LLM Wiki: lint deep validation refreshes stale headers/summaries by default, --shallow validates links only, and --strict is rejected"
TEST_DEEP_LINT_WS="$TEST_TMP/llm-wiki-deep-lint-ws"
mkdir -p "$TEST_DEEP_LINT_WS"
setup_plugin_test_workspace llm-wiki "$TEST_DEEP_LINT_WS"
cd "$TEST_DEEP_LINT_WS"
"$TEST_DEEP_LINT_WS/rnex" init -y --llm-wiki "$TEST_DEEP_LINT_WS" >/dev/null

mkdir -p "$TEST_DEEP_LINT_WS/docs"
printf '# Original Header\nOriginal summary paragraph.\n' > "$TEST_DEEP_LINT_WS/docs/spec.md"

cat <<'EOF_DL_CFG' > "$TEST_DEEP_LINT_WS/rnex.yaml"
plugins:
  llm-wiki:
    wikiDir: ".rnex/wiki"
    sources: [docs]
repos:
EOF_DL_CFG

(cd "$TEST_DEEP_LINT_WS" && ./rnex plugin llm-wiki ingest >/dev/null)

# 1. Removed --strict flag must fail with non-zero exit code
_strict_err=0
(cd "$TEST_DEEP_LINT_WS" && ./rnex plugin llm-wiki lint --strict >/dev/null 2>&1) || _strict_err=1
[ "$_strict_err" -eq 1 ] || {
  fail "Removed --strict flag should be rejected by lint with non-zero exit code"; exit 1;
}

# 2. Update the source document header and summary
printf '# New Architecture Title\n## Updated summary after review.\n' > "$TEST_DEEP_LINT_WS/docs/spec.md"

# 3. lint --shallow validates links/structure only and does NOT overwrite the stale title/summary
_shallow_out="$(cd "$TEST_DEEP_LINT_WS" && ./rnex plugin llm-wiki lint --shallow)"
echo "$_shallow_out" | grep -q "all existing docs and references in .rnex/wiki are valid" || {
  fail "lint --shallow unexpectedly reported repairs on header change: $_shallow_out"; exit 1;
}
grep -q '\[Original Header\]' "$TEST_DEEP_LINT_WS/.rnex/wiki/repo-nexus-docs.md" || {
  fail "lint --shallow unexpectedly modified entry title"; exit 1;
}

# 4. Default lint (deep) detects stale header/summary and refreshes the entry automatically
_deep_out="$(cd "$TEST_DEEP_LINT_WS" && ./rnex plugin llm-wiki lint)"
echo "$_deep_out" | grep -q "repaired 1 issue(s)" || {
  fail "Expected default deep lint to repair 1 stale entry: $_deep_out"; exit 1;
}
grep -q '\[New Architecture Title\].*Updated summary after review\.' "$TEST_DEEP_LINT_WS/.rnex/wiki/repo-nexus-docs.md" || {
  fail "Default deep lint did not refresh stale title and summary in shard"; exit 1;
}
! grep -q '\[Original Header\]' "$TEST_DEEP_LINT_WS/.rnex/wiki/repo-nexus-docs.md" || {
  fail "Stale Original Header still present after deep lint"; exit 1;
}
grep -q 'updated: `docs/spec.md` in `repo-nexus-docs.md` (refreshed stale wiki entry)' "$TEST_DEEP_LINT_WS/.rnex/wiki/log.md" || {
  fail "Missing refreshed stale wiki entry record in log.md"; exit 1;
}

# 5. Subsequent default lint is 100% clean with zero mutations
_log_before_clean="$(cksum < "$TEST_DEEP_LINT_WS/.rnex/wiki/log.md")"
_deep_out2="$(cd "$TEST_DEEP_LINT_WS" && ./rnex plugin llm-wiki lint)"
echo "$_deep_out2" | grep -q "all existing docs and references in .rnex/wiki are valid" || {
  fail "Second deep lint was not clean: $_deep_out2"; exit 1;
}
_log_after_clean="$(cksum < "$TEST_DEEP_LINT_WS/.rnex/wiki/log.md")"
[ "$_log_before_clean" = "$_log_after_clean" ] || {
  fail "Clean deep lint mutated log.md"; exit 1;
}
pass

# --------------------------------------------------------------------------
# Test 34: recordSummaryMaxLength, hierarchy-ordered Markdown headers, '#' comments, and summary-less files
# --------------------------------------------------------------------------
run_test "LLM Wiki: recordSummaryMaxLength, Markdown header hierarchy (# -> ## -> ###), '#' comments, and summary-less files"
TEST_RECLEN_WS="$TEST_TMP/llm-wiki-reclen-ws"
mkdir -p "$TEST_RECLEN_WS"
setup_plugin_test_workspace llm-wiki "$TEST_RECLEN_WS"
cd "$TEST_RECLEN_WS"
"$TEST_RECLEN_WS/rnex" init -y --llm-wiki "$TEST_RECLEN_WS" >/dev/null

mkdir -p "$TEST_RECLEN_WS/docs" "$TEST_RECLEN_WS/scripts" "$TEST_RECLEN_WS/data"

# 1. Markdown document with out-of-order header hierarchy (#, ###, ##, ####)
cat <<'EOF_MD_HIER' > "$TEST_RECLEN_WS/docs/hierarchy.md"
# TopOne
Body prose that should not appear in summary.
### SubThreeA
More prose ignored.
## MidTwoA
#### DeepFourA
## MidTwoB
### SubThreeB
# TopTwo
EOF_MD_HIER

# 2. Shell script with shebang, divider, and '#' comments
cat <<'EOF_SH_COMM' > "$TEST_RECLEN_WS/scripts/deploy.sh"
#!/bin/sh
# shellcheck shell=sh
# ============================================================================
# Deployment automation script for microservices.
# Verifies cluster health and rolls out containers.
# ============================================================================
echo "Deploying..."
EOF_SH_COMM

# 3. File without any readable headers or '#' comments (JSON)
cat <<'EOF_JSON_NO_COMM' > "$TEST_RECLEN_WS/data/config.json"
{
  "port": 8080,
  "env": "production"
}
EOF_JSON_NO_COMM

# 4. Markdown file without any headers
cat <<'EOF_MD_NO_HDR' > "$TEST_RECLEN_WS/docs/plain.md"
Just plain text without any markdown headers at all.
EOF_MD_NO_HDR

# 5. Binary image asset inside data/ (even if bytes contain '#FakeHeader')
printf '\001\002\n#FakeBinaryComment\n\003' > "$TEST_RECLEN_WS/data/logo.png"
printf '\001\002\n#FakeBinaryRaw\n\003' > "$TEST_RECLEN_WS/data/raw.dat"

cat <<'EOF_RECLEN_CFG' > "$TEST_RECLEN_WS/rnex.yaml"
plugins:
  llm-wiki:
    wikiDir: ".rnex/wiki"
    sources:
      - docs
      - "scripts/*.sh"
      - "data/*"
repos:
EOF_RECLEN_CFG

(cd "$TEST_RECLEN_WS" && ./rnex plugin llm-wiki ingest >/dev/null)

# Verify Markdown headers are ordered by level (# then ## then ### then ####):
# TopOne TopTwo MidTwoA MidTwoB SubThreeA SubThreeB DeepFourA
_docs_shard="$(cat "$TEST_RECLEN_WS/.rnex/wiki/repo-nexus-docs.md")"
echo "$_docs_shard" | grep -qF -- '- **[TopOne](../../docs/hierarchy.md)** (`docs/hierarchy.md`) — TopOne TopTwo MidTwoA MidTwoB SubThreeA SubThreeB DeepFourA' || {
  fail "Markdown headers were not ordered by hierarchy (# -> ## -> ### -> ####): $_docs_shard"; exit 1;
}

# Verify plain.md without headers emits only link and title without ' — ' summary
echo "$_docs_shard" | grep -q '^- \*\*\[plain\.md\](\.\./\.\./docs/plain\.md)\*\* (`docs/plain\.md`)$' || {
  fail "Header-free Markdown file should emit only title link without summary: $_docs_shard"; exit 1;
}

# Verify shell script '#' comments are extracted (excluding shebang, shellcheck, and '====' dividers)
_scripts_shard="$(cat "$TEST_RECLEN_WS/.rnex/wiki/repo-nexus-scripts.md")"
echo "$_scripts_shard" | grep -qF -- '- **[deploy.sh](../../scripts/deploy.sh)** (`scripts/deploy.sh`) — Deployment automation script for microservices. Verifies cluster health and rolls out containers.' || {
  fail "Script '#' comments were not properly extracted into summary: $_scripts_shard"; exit 1;
}

# Verify JSON and binary files without readable '#' comments emit only link and title without summary
_data_shard="$(cat "$TEST_RECLEN_WS/.rnex/wiki/repo-nexus-data.md")"
echo "$_data_shard" | grep -q '^- \*\*\[config\.json\](\.\./\.\./data/config\.json)\*\* (`data/config\.json`)$' || {
  fail "Comment-free JSON file should emit only title link without summary: $_data_shard"; exit 1;
}
echo "$_data_shard" | grep -q '^- \*\*\[logo\.png\](\.\./\.\./data/logo\.png)\*\* (`data/logo\.png`)$' || {
  fail "Binary PNG file should emit only title link without summary: $_data_shard"; exit 1;
}
echo "$_data_shard" | grep -q '^- \*\*\[raw\.dat\](\.\./\.\./data/raw\.dat)\*\* (`data/raw\.dat`)$' || {
  fail "Binary data file with control bytes should emit only title link without summary: $_data_shard"; exit 1;
}

# Verify custom recordSummaryMaxLength (e.g. 28 chars) truncates summary portion cleanly
cat <<'EOF_RECLEN_SHORT' > "$TEST_RECLEN_WS/rnex.yaml"
plugins:
  llm-wiki:
    wikiDir: ".rnex/wiki"
    recordSummaryMaxLength: 28
    sources:
      - docs
      - "scripts/*.sh"
      - "data/*"
repos:
EOF_RECLEN_SHORT

(cd "$TEST_RECLEN_WS" && ./rnex plugin llm-wiki ingest --force >/dev/null)

_hier_sum="$(grep '(`docs/hierarchy\.md`)' "$TEST_RECLEN_WS/.rnex/wiki/repo-nexus-docs.md" | sed 's/^.* — //')"
_hier_len="${#_hier_sum}"
[ "$_hier_len" -le 28 ] && [ "$_hier_len" -gt 0 ] || {
  fail "Expected hierarchy.md summary length <= 28, got $_hier_len ('$_hier_sum')"; exit 1;
}

_sh_sum="$(grep '(`scripts/deploy\.sh`)' "$TEST_RECLEN_WS/.rnex/wiki/repo-nexus-scripts.md" | sed 's/^.* — //')"
_sh_len="${#_sh_sum}"
[ "$_sh_len" -le 28 ] && [ "$_sh_len" -gt 0 ] || {
  fail "Expected deploy.sh summary length <= 28, got $_sh_len ('$_sh_sum')"; exit 1;
}

# Verify both deep lint and shallow lint pass cleanly with zero repairs
_lint_deep_reclen="$(cd "$TEST_RECLEN_WS" && ./rnex plugin llm-wiki lint)"
echo "$_lint_deep_reclen" | grep -q "all existing docs and references in .rnex/wiki are valid" || {
  fail "Deep lint failed or reported unexpected repairs: $_lint_deep_reclen"; exit 1;
}
_lint_shallow_reclen="$(cd "$TEST_RECLEN_WS" && ./rnex plugin llm-wiki lint --shallow)"
echo "$_lint_shallow_reclen" | grep -q "all existing docs and references in .rnex/wiki are valid" || {
  fail "Shallow lint failed or reported unexpected repairs: $_lint_shallow_reclen"; exit 1;
}

# 6. Test 'exclude' setting: by default nothing is excluded (.DS_Store and .vitepress ARE ingested if present),
#    and when listed in 'exclude' (via file path, directory path, or glob pattern) they are excluded!
mkdir -p "$TEST_RECLEN_WS/docs/.vitepress/dist"
printf '# VitePress Config\n' > "$TEST_RECLEN_WS/docs/.vitepress/config.mts"
printf '# VitePress Dist\n' > "$TEST_RECLEN_WS/docs/.vitepress/dist/index.html"
printf '# DS Store\n' > "$TEST_RECLEN_WS/docs/.DS_Store"
printf '# Draft Doc\n' > "$TEST_RECLEN_WS/docs/draft.md"

# First, with no exclude configured (default []), .DS_Store and .vitepress files ARE discovered
rm -rf "$TEST_RECLEN_WS/.rnex/wiki"
(cd "$TEST_RECLEN_WS" && ./rnex plugin llm-wiki ingest >/dev/null)
grep -q 'docs/\.DS_Store' "$TEST_RECLEN_WS/.rnex/wiki/repo-nexus-docs.md" || {
  fail "With default empty exclude, docs/.DS_Store should not be hardcoded-excluded"; exit 1;
}
grep -q 'docs/\.vitepress/config\.mts' "$TEST_RECLEN_WS/.rnex/wiki/repo-nexus-docs.md" || {
  fail "With default empty exclude, docs/.vitepress/config.mts should not be hardcoded-excluded"; exit 1;
}

# Now configure 'exclude' with glob pattern (**/.DS_Store), directory path (docs/.vitepress),
# file path (docs/draft.md), and wildcard glob (data/*.png)
rm -rf "$TEST_RECLEN_WS/.rnex/wiki"
cat <<'EOF_EXCLUDE_CFG' > "$TEST_RECLEN_WS/rnex.yaml"
plugins:
  llm-wiki:
    wikiDir: ".rnex/wiki"
    sources:
      - docs
      - "scripts/*.sh"
      - "data/*"
    exclude:
      - "**/.DS_Store"
      - "docs/.vitepress"
      - "docs/draft.md"
      - "data/*.png"
repos:
EOF_EXCLUDE_CFG

(cd "$TEST_RECLEN_WS" && ./rnex plugin llm-wiki ingest >/dev/null)

_docs_after_ex="$(cat "$TEST_RECLEN_WS/.rnex/wiki/repo-nexus-docs.md")"
! echo "$_docs_after_ex" | grep -q '\.DS_Store' || {
  fail "exclude pattern '**/.DS_Store' did not exclude docs/.DS_Store: $_docs_after_ex"; exit 1;
}
! echo "$_docs_after_ex" | grep -q '\.vitepress' || {
  fail "exclude directory 'docs/.vitepress' did not exclude .vitepress files: $_docs_after_ex"; exit 1;
}
! echo "$_docs_after_ex" | grep -q 'docs/draft\.md' || {
  fail "exclude file 'docs/draft.md' did not exclude docs/draft.md: $_docs_after_ex"; exit 1;
}
echo "$_docs_after_ex" | grep -q 'docs/hierarchy\.md' || {
  fail "Non-excluded docs/hierarchy.md was missing after exclude filtering: $_docs_after_ex"; exit 1;
}

_data_after_ex="$(cat "$TEST_RECLEN_WS/.rnex/wiki/repo-nexus-data.md")"
! echo "$_data_after_ex" | grep -q 'data/logo\.png' || {
  fail "exclude glob 'data/*.png' did not exclude data/logo.png: $_data_after_ex"; exit 1;
}
echo "$_data_after_ex" | grep -q 'data/config\.json' || {
  fail "Non-excluded data/config.json was missing after exclude filtering: $_data_after_ex"; exit 1;
}
pass

# --------------------------------------------------------------------------
# Test 35: Multi-byte UTF-8 boundary truncation, NUL-prefixed binary files, and non-UTF-8 byte safety under UTF-8 locale
# --------------------------------------------------------------------------
run_test "LLM Wiki: multi-byte UTF-8 boundary truncation, NUL-prefixed binary files, and non-UTF-8 byte safety (zero sed/tr illegal byte sequence)"
TEST_UTF8_WS="$TEST_TMP/llm-wiki-utf8-ws"
mkdir -p "$TEST_UTF8_WS"
setup_plugin_test_workspace llm-wiki "$TEST_UTF8_WS"
cd "$TEST_UTF8_WS"
"$TEST_UTF8_WS/rnex" init -y --llm-wiki "$TEST_UTF8_WS" >/dev/null

mkdir -p "$TEST_UTF8_WS/docs"

# 1. Markdown document where 3-byte UTF-8 em-dash (—) and arrow (→) straddle byte 100 boundary
printf '# Architecture Overview\n## Section One: Core Multi-Repo Engine Design Principles and System Contracts A — Detailed → Walkthrough\n' > "$TEST_UTF8_WS/docs/utf8-boundary.md"

# 2. Markdown document with 4-byte emoji (🚀) and 2-byte accented characters (é, ü) straddling custom summary boundary
printf '# Unicode Café & Über Guide\n## Deployment 🚀 Pipeline — Café & Über Microservices Orchestration\n' > "$TEST_UTF8_WS/docs/unicode.md"

# 3. Real NUL-prefixed binary file (.DS_Store style) with embedded newline, '#', and invalid UTF-8 bytes (\377\376)
printf '\000\000\000\001Bud1\n#BinaryCommentAfterNul\377\376\n' > "$TEST_UTF8_WS/docs/binary-nul.dat"

# 4. Non-UTF-8 Latin-1 / high-byte comment in a script file
printf '#!/bin/sh\n# Latin-1 comment with raw high bytes \351\377\376 in header\necho ok\n' > "$TEST_UTF8_WS/docs/latin1.sh"

cat <<'EOF_UTF8_CFG' > "$TEST_UTF8_WS/rnex.yaml"
plugins:
  llm-wiki:
    wikiDir: ".rnex/wiki"
    recordSummaryMaxLength: 100
    sources:
      - docs
repos:
EOF_UTF8_CFG

# Run ingest, ingest --force, lint, and lint --shallow under strict en_US.UTF-8 locale with LC_* unset
# Capturing stderr to assert zero "illegal byte sequence" warnings from sed/tr/cut
_utf8_stderr="$(
  unset LC_ALL LC_COLLATE LC_CTYPE LC_MESSAGES LC_MONETARY LC_NUMERIC LC_TIME
  export LANG=en_US.UTF-8
  cd "$TEST_UTF8_WS"
  ./rnex plugin llm-wiki ingest 2>&1 >/dev/null
  ./rnex plugin llm-wiki ingest --force 2>&1 >/dev/null
  ./rnex plugin llm-wiki lint 2>&1 >/dev/null
  ./rnex plugin llm-wiki lint --shallow 2>&1 >/dev/null
)"
if printf '%s' "$_utf8_stderr" | LC_ALL=C grep -qi "illegal byte sequence"; then
  fail "Encountered illegal byte sequence error during ingest/lint under UTF-8 locale: $_utf8_stderr"; exit 1
fi
[ -z "$_utf8_stderr" ] || {
  fail "Unexpected stderr output during UTF-8 ingest/lint: $_utf8_stderr"; exit 1;
}

_utf8_shard="$(cat "$TEST_UTF8_WS/.rnex/wiki/repo-nexus-docs.md")"

# Verify title of utf8-boundary.md was extracted properly (not fallback 'untitled')
echo "$_utf8_shard" | LC_ALL=C grep -q '^\- \*\*\[Architecture Overview\](\.\./\.\./docs/utf8-boundary\.md)\*\* (`docs/utf8-boundary\.md`) — ' || {
  fail "utf8-boundary.md title or summary corrupted: $_utf8_shard"; exit 1;
}

# Verify NUL-prefixed binary file emitted title-only entry without binary garbage summary
echo "$_utf8_shard" | LC_ALL=C grep -q '^\- \*\*\[binary-nul\.dat\](\.\./\.\./docs/binary-nul\.dat)\*\* (`docs/binary-nul\.dat`)$' || {
  fail "NUL-prefixed binary file should emit title-only entry without summary: $_utf8_shard"; exit 1;
}

# Verify title of unicode.md (4-byte emoji + accented UTF-8) was preserved intact
echo "$_utf8_shard" | LC_ALL=C grep -q 'docs/unicode\.md' || {
  fail "unicode.md entry missing from shard: $_utf8_shard"; exit 1;
}

# Verify Latin-1 file was indexed cleanly with invalid bytes stripped
echo "$_utf8_shard" | LC_ALL=C grep -q '^\- \*\*\[latin1\.sh\](\.\./\.\./docs/latin1\.sh)\*\* (`docs/latin1\.sh`) — Latin-1 comment with raw high bytes in header$' || {
  fail "Latin-1 script summary did not strip invalid bytes cleanly: $_utf8_shard"; exit 1;
}
pass

# --------------------------------------------------------------------------
# Test 36: Concurrent same-workspace disjoint ingest preserves all entries
# --------------------------------------------------------------------------
run_test "LLM Wiki: concurrent same-workspace disjoint ingest preserves all entries with zero lost updates"
TEST_CONC_WS="$TEST_TMP/llm-wiki-conc-ws"
mkdir -p "$TEST_CONC_WS"
setup_plugin_test_workspace llm-wiki "$TEST_CONC_WS"
(cd "$TEST_CONC_WS" && ./rnex init -y --llm-wiki "$TEST_CONC_WS" >/dev/null)
mkdir -p "$TEST_CONC_WS/docs"
for _ci in 1 2 3 4 5 6; do
  printf '# Concurrent Doc %s\n\nSummary for doc %s.\n' "$_ci" "$_ci" > "$TEST_CONC_WS/docs/d${_ci}.md"
done
cat <<'EOF_CONC_CFG' > "$TEST_CONC_WS/rnex.yaml"
plugins:
  llm-wiki:
    sources:
      - docs
repos:
EOF_CONC_CFG
(cd "$TEST_CONC_WS" && ./rnex sync -y --quiet)

_conc_pids=""
for _ci in 1 2 3 4 5 6; do
  (cd "$TEST_CONC_WS" && ./rnex plugin llm-wiki ingest "docs/d${_ci}.md" --quiet) &
  _conc_pids="${_conc_pids:+$_conc_pids }$!"
done
_conc_fails=0
for _cpid in $_conc_pids; do
  wait "$_cpid" || _conc_fails=$((_conc_fails + 1))
done
[ "$_conc_fails" -eq 0 ] || { fail "Concurrent ingest had $_conc_fails failing worker(s)"; exit 1; }

_conc_shard="$TEST_CONC_WS/.rnex/wiki/repo-nexus-docs.md"
[ -f "$_conc_shard" ] || { fail "Expected shard $_conc_shard missing after concurrent ingest"; exit 1; }
_conc_found="$(LC_ALL=C grep -c 'docs/d[1-6]\.md' "$_conc_shard")"
[ "$_conc_found" -eq 6 ] || { fail "Expected all 6 concurrently ingested docs in shard, found $_conc_found: $(cat "$_conc_shard")"; exit 1; }
for _ci in 1 2 3 4 5 6; do
  _ci_cnt="$(LC_ALL=C grep -c "docs/d${_ci}\\.md" "$_conc_shard")"
  [ "$_ci_cnt" -eq 1 ] || { fail "Expected docs/d${_ci}.md exactly once, found $_ci_cnt"; exit 1; }
done
(cd "$TEST_CONC_WS" && ./rnex plugin llm-wiki lint --quiet) || { fail "lint failed after concurrent ingest"; exit 1; }
[ ! -d "$TEST_CONC_WS/.rnex/tmp/llm-wiki.lock" ] || { fail "Leftover llm-wiki.lock directory after concurrent ingest"; exit 1; }
pass

# --------------------------------------------------------------------------
# Test 37: Regression edge cases (sources: [], [!a]*.md, empty-anchor links, non-ASCII dirs, traversal/symlink lint)
# --------------------------------------------------------------------------
run_test "LLM Wiki: sources: [], [!a]*.md negation, empty-anchor links, non-ASCII dirs, and lint containment"
TEST_EDGE_WS="$TEST_TMP/llm-wiki-edge-ws"
mkdir -p "$TEST_EDGE_WS/docs" "$TEST_EDGE_WS/!!!"
setup_plugin_test_workspace llm-wiki "$TEST_EDGE_WS"
(cd "$TEST_EDGE_WS" && ./rnex init -y --llm-wiki "$TEST_EDGE_WS" >/dev/null)

printf '# Root Readme\n\nRoot summary.\n' > "$TEST_EDGE_WS/README.md"
printf '# Alpha Doc\n\nAlpha summary.\n' > "$TEST_EDGE_WS/docs/a.md"
printf '# Beta Doc\n\n## See [](guide.md) for details.\n' > "$TEST_EDGE_WS/docs/b.md"
printf '# Guide Doc\n\nTarget guide.\n' > "$TEST_EDGE_WS/docs/guide.md"
printf '# Punct Doc\n\nInside punctuation-only directory.\n' > "$TEST_EDGE_WS/!!!/note.md"
ln -s /etc/hosts "$TEST_EDGE_WS/docs/sym-escape.md"

# 1. Explicit sources: [] must ingest zero entries (no fallback to defaults)
cat <<'EOF_EMPTY_SRC' > "$TEST_EDGE_WS/rnex.yaml"
plugins:
  llm-wiki:
    sources: []
repos:
EOF_EMPTY_SRC
(cd "$TEST_EDGE_WS" && ./rnex sync -y --quiet)
(cd "$TEST_EDGE_WS" && ./rnex plugin llm-wiki ingest --quiet)
_empty_entries=0
for _ef in "$TEST_EDGE_WS/.rnex/wiki"/*.md; do
  [ -f "$_ef" ] || continue
  case "$(basename "$_ef")" in
    index.md|log.md) continue ;;
  esac
  _ec="$(LC_ALL=C grep -c '^- \*\*' "$_ef" 2>/dev/null || true)"
  _empty_entries=$((_empty_entries + ${_ec:-0}))
done
[ "$_empty_entries" -eq 0 ] || { fail "Explicit sources: [] unexpectedly fell back and ingested $_empty_entries entries"; exit 1; }
[ ! -f "$TEST_EDGE_WS/.rnex/wiki/repo-nexus-docs.md" ] || { fail "Explicit sources: [] unexpectedly created repo-nexus-docs.md"; exit 1; }

# 2. POSIX [!a]*.md negation, empty-anchor [](guide.md) rewrite, and punctuation-only dir under set -e
cat <<'EOF_NEG_SRC' > "$TEST_EDGE_WS/rnex.yaml"
plugins:
  llm-wiki:
    sources:
      - "docs/[!a]*.md"
      - "!!!"
repos:
EOF_NEG_SRC
(cd "$TEST_EDGE_WS" && ./rnex sync -y --quiet)
(cd "$TEST_EDGE_WS" && ./rnex plugin llm-wiki ingest --quiet)
_edge_docs_shard="$TEST_EDGE_WS/.rnex/wiki/repo-nexus-docs.md"
[ -f "$_edge_docs_shard" ] || { fail "Expected repo-nexus-docs.md shard missing"; exit 1; }
grep -qF 'docs/b.md' "$_edge_docs_shard" || { fail "[!a]*.md did not match docs/b.md"; exit 1; }
! grep -qF 'docs/a.md' "$_edge_docs_shard" || { fail "[!a]*.md unexpectedly matched docs/a.md"; exit 1; }
grep -qF '[](../../docs/guide.md)' "$_edge_docs_shard" || {
  fail "Empty-anchor link [](guide.md) was not rewritten cleanly: $(cat "$_edge_docs_shard")"; exit 1;
}
[ -f "$TEST_EDGE_WS/.rnex/wiki/repo-nexus-unknown.md" ] || { fail "Punctuation-only dir '!!!' did not route to repo-nexus-unknown.md"; exit 1; }
(cd "$TEST_EDGE_WS" && ./rnex plugin llm-wiki lint --quiet) || { fail "lint failed on edge-case wiki with punctuation-only dir"; exit 1; }

# 3. lint rejects ../../.. traversal link
printf '\nSee [Escape](../../..) for traversal.\n' >> "$_edge_docs_shard"
set +e
(cd "$TEST_EDGE_WS" && ./rnex plugin llm-wiki lint --shallow --quiet >/dev/null 2>&1)
_trav_lint_rc=$?
set -e
[ "$_trav_lint_rc" -ne 0 ] || { fail "lint failed to reject ../../.. traversal link"; exit 1; }
grep -v "traversal" "$_edge_docs_shard" > "${_edge_docs_shard}.tmp" && mv "${_edge_docs_shard}.tmp" "$_edge_docs_shard"

# 4. lint rejects leaf symlink target
printf '\nSee [Sym](../../docs/sym-escape.md) for symlink.\n' >> "$_edge_docs_shard"
set +e
(cd "$TEST_EDGE_WS" && ./rnex plugin llm-wiki lint --shallow --quiet >/dev/null 2>&1)
_sym_lint_rc=$?
set -e
[ "$_sym_lint_rc" -ne 0 ] || { fail "lint failed to reject leaf symlink link target"; exit 1; }
pass

# --------------------------------------------------------------------------
# Test 38: Security: poisoned <!-- base: ... --> traversal & symlink write rejection during ingest/lint
# --------------------------------------------------------------------------
run_test "LLM Wiki: reject poisoned <!-- base: ... --> traversal and symlinked wiki files on ingest"
TEST_SEC_WIKI_WS="$TEST_TMP/llm-wiki-sec-ws"
mkdir -p "$TEST_SEC_WIKI_WS/docs"
setup_plugin_test_workspace llm-wiki "$TEST_SEC_WIKI_WS"
(cd "$TEST_SEC_WIKI_WS" && ./rnex init -y --llm-wiki "$TEST_SEC_WIKI_WS" >/dev/null)

printf 'ORIGINAL_README_SENTINEL\n' > "$TEST_SEC_WIKI_WS/README.md"
printf '# Alpha\n\nSummary.\n' > "$TEST_SEC_WIKI_WS/docs/alpha.md"
cat <<'EOF_SEC_WIKI' > "$TEST_SEC_WIKI_WS/rnex.yaml"
plugins:
  llm-wiki:
    sources:
      - docs
repos:
EOF_SEC_WIKI
(cd "$TEST_SEC_WIKI_WS" && ./rnex sync -y --quiet)
(cd "$TEST_SEC_WIKI_WS" && ./rnex plugin llm-wiki ingest --quiet)

# 1. Poisoned <!-- base: ../../README --> in a shard must NOT overwrite workspace README.md
cat <<'EOF_POISON' > "$TEST_SEC_WIKI_WS/.rnex/wiki/repos-evil-a-m.md"
# Wiki Index Shard: repos-evil-a-m
<!-- base: ../../README -->

- **[Alpha](../../docs/alpha.md)** (`docs/alpha.md`) — Summary.
EOF_POISON
(cd "$TEST_SEC_WIKI_WS" && ./rnex plugin llm-wiki lint --quiet >/dev/null 2>&1) || true
grep -qF 'ORIGINAL_README_SENTINEL' "$TEST_SEC_WIKI_WS/README.md" || {
  fail "Poisoned <!-- base: ../../README --> overwrote workspace README.md"; exit 1;
}
rm -f "$TEST_SEC_WIKI_WS/.rnex/wiki/repos-evil-a-m.md"

# 2. Symlinked log.md inside wiki dir must be rejected by ingest without touching external target
_ext_log_victim="$TEST_TMP/ext-log-victim.txt"
printf 'VICTIM_LOG_UNCHANGED\n' > "$_ext_log_victim"
rm -f "$TEST_SEC_WIKI_WS/.rnex/wiki/log.md"
ln -s "$_ext_log_victim" "$TEST_SEC_WIKI_WS/.rnex/wiki/log.md"
set +e
(cd "$TEST_SEC_WIKI_WS" && ./rnex plugin llm-wiki ingest --force --quiet >/dev/null 2>&1)
_sym_log_rc=$?
set -e
[ "$_sym_log_rc" -ne 0 ] || { fail "ingest did not reject symlinked log.md"; exit 1; }
[ "$(cat "$_ext_log_victim")" = "VICTIM_LOG_UNCHANGED" ] || { fail "ingest modified external symlink target via log.md"; exit 1; }
rm -f "$TEST_SEC_WIKI_WS/.rnex/wiki/log.md"

# 3. Dangling symlink repo-nexus.md must be rejected by ingest without creating external file
_ext_dangle_victim="$TEST_TMP/ext-dangle-victim.md"
rm -f "$_ext_dangle_victim" "$TEST_SEC_WIKI_WS/.rnex/wiki"/repo-nexus*.md
ln -s "$_ext_dangle_victim" "$TEST_SEC_WIKI_WS/.rnex/wiki/repo-nexus.md"
set +e
(cd "$TEST_SEC_WIKI_WS" && ./rnex plugin llm-wiki ingest --quiet >/dev/null 2>&1)
_sym_rn_rc=$?
set -e
[ "$_sym_rn_rc" -ne 0 ] || { fail "ingest did not reject dangling symlink repo-nexus.md"; exit 1; }
[ ! -e "$_ext_dangle_victim" ] || { fail "ingest created external file through dangling symlink repo-nexus.md"; exit 1; }
pass

# ------------------------------------------------------------------------------
run_test "LLM Wiki: B8 wikiDir containment & user note/symlink preservation, B9 UTF-8 tie-breaker & cross-prefix splits, and R2 quoted sources"
TEST_P5_WIKI_WS="$TEST_TMP/llm-wiki-p5-ws"
mkdir -p "$TEST_P5_WIKI_WS/docs" "$TEST_P5_WIKI_WS/repos/app"
cp "$DIR/rnex" "$TEST_P5_WIKI_WS/rnex"
chmod +x "$TEST_P5_WIKI_WS/rnex"
cp -R "$DIR/lib" "$TEST_P5_WIKI_WS/lib"
cp -R "$DIR/plugins" "$TEST_P5_WIKI_WS/plugins"

# 1. B8: reject wikiDir overlapping reposDir or .rnex/plugins
for _bad_wdir in "repos" "repos/sub" ".rnex/plugins/claude" ".rnex/tmp/work"; do
  cat <<EOF_BAD_WDIR > "$TEST_P5_WIKI_WS/rnex.yaml"
reposDir: "repos"
plugins:
  llm-wiki:
    enabled: true
    wikiDir: "$_bad_wdir"
    sources:
      - docs
repos:
  app:
    url: https://example.invalid/app.git
    enabled: true
EOF_BAD_WDIR
  set +e
  (cd "$TEST_P5_WIKI_WS" && ./rnex plugin llm-wiki ingest --quiet >/dev/null 2>&1)
  _bw_rc=$?
  set -e
  [ "$_bw_rc" -ne 0 ] || { fail "Expected non-zero exit when wikiDir overlaps $_bad_wdir"; exit 1; }
done

# 2. B8 + R2: user-maintained notes & symlinks preserved in custom wikiDir; quote-aware sources list
cat <<'EOF_COMMA_DOC' > "$TEST_P5_WIKI_WS/docs/alpha, comma.md"
# Comma Doc

Quoted filename summary text.
EOF_COMMA_DOC

cat <<'EOF_P5_CUSTOM' > "$TEST_P5_WIKI_WS/rnex.yaml"
reposDir: "repos"
plugins:
  llm-wiki:
    enabled: true
    wikiDir: "custom-wiki"
    btreeShardMaxEntries: 4
    sources: ["docs/alpha, comma.md"]
repos:
EOF_P5_CUSTOM

(cd "$TEST_P5_WIKI_WS" && ./rnex plugin llm-wiki ingest --quiet)
grep -qF 'alpha, comma.md' "$TEST_P5_WIKI_WS/custom-wiki/repo-nexus-docs.md" || { fail "R2 quote-aware sources failed to ingest filename with comma"; exit 1; }

cat <<'EOF_USER_NOTE' > "$TEST_P5_WIKI_WS/custom-wiki/my-notes.md"
# My Custom Architecture Notes

- **[Handcrafted Entry](repo-nexus.md)** — Do not delete or rewrite me.
EOF_USER_NOTE
ln -s "../docs/alpha, comma.md" "$TEST_P5_WIKI_WS/custom-wiki/my-shortcut.md"

set +e
(cd "$TEST_P5_WIKI_WS" && ./rnex plugin llm-wiki lint --quiet >/dev/null 2>&1)
_sym_nop_rc=$?
set -e
[ "$_sym_nop_rc" -ne 0 ] || { fail "lint without --prune-symlinks should report error rather than silently deleting symlink"; exit 1; }
grep -qF 'Do not delete or rewrite me.' "$TEST_P5_WIKI_WS/custom-wiki/my-notes.md" || { fail "lint mutated user-owned custom-wiki/my-notes.md"; exit 1; }
[ -L "$TEST_P5_WIKI_WS/custom-wiki/my-shortcut.md" ] || { fail "lint auto-deleted user symlink in custom-wiki without --prune-symlinks"; exit 1; }

(cd "$TEST_P5_WIKI_WS" && ./rnex plugin llm-wiki lint --prune-symlinks --quiet)
[ ! -L "$TEST_P5_WIKI_WS/custom-wiki/my-shortcut.md" ] || { fail "lint --prune-symlinks did not remove custom-wiki/my-shortcut.md"; exit 1; }
grep -qF 'Do not delete or rewrite me.' "$TEST_P5_WIKI_WS/custom-wiki/my-notes.md" || { fail "lint --prune-symlinks mutated my-notes.md"; exit 1; }

# 3. B9: non-ASCII / identical clean_alpha_key splitting + cross-prefix shard split without deadlock
rm -rf "${TEST_P5_WIKI_WS:?}/custom-wiki" "${TEST_P5_WIKI_WS:?}/docs"
for _u_dir in 一 二 三 四 五 六 七 八; do
  mkdir -p "$TEST_P5_WIKI_WS/docs/$_u_dir"
  printf '# 日本語 (%s)\n\nIdentical ASCII key non-ASCII title summary.\n' "$_u_dir" > "$TEST_P5_WIKI_WS/docs/${_u_dir}/note.md"
done
cat <<'EOF_P5_SPLIT' > "$TEST_P5_WIKI_WS/rnex.yaml"
reposDir: "repos"
plugins:
  llm-wiki:
    enabled: true
    wikiDir: ".rnex/wiki"
    btreeShardMaxEntries: 4
    sources:
      - docs
repos:
EOF_P5_SPLIT

(cd "$TEST_P5_WIKI_WS" && ./rnex plugin llm-wiki ingest --quiet)
(cd "$TEST_P5_WIKI_WS" && ./rnex plugin llm-wiki lint --quiet)
_u_total=0
for _u_f in "$TEST_P5_WIKI_WS/.rnex/wiki"/repo-nexus*.md; do
  [ -f "$_u_f" ] || continue
  _u_c="$(LC_ALL=C grep -c '^- \*\*' "$_u_f" 2>/dev/null || true)"
  [ "${_u_c:-0}" -le 4 ] || { fail "Non-ASCII B9 shard $(basename "$_u_f") exceeded btreeShardMaxEntries=4 ($_u_c)"; exit 1; }
  _u_total=$((_u_total + ${_u_c:-0}))
done
[ "$_u_total" -eq 8 ] || { fail "Expected all 8 non-ASCII entries indexed after B9 split, got $_u_total"; exit 1; }

# Cross-prefix oversized shard (am-bc) splits contiguously via real CLI without stalling or dropping entries
rm -f "$TEST_P5_WIKI_WS/.rnex/wiki"/repo-nexus-docs*.md
cat <<'EOF_CPFX' > "$TEST_P5_WIKI_WS/.rnex/wiki/repo-nexus-docs-am-bc.md"
# Wiki Index Shard: repo-nexus-docs-am-bc
<!-- base: repo-nexus-docs -->

- **[Am File](../docs/一/note.md)** (`docs/一/note.md`) — Non-ASCII title summary 1.
- **[An File](../docs/二/note.md)** (`docs/二/note.md`) — Non-ASCII title summary 2.
- **[Ao File](../docs/三/note.md)** (`docs/三/note.md`) — Non-ASCII title summary 3.
- **[Ba File](../docs/四/note.md)** (`docs/四/note.md`) — Non-ASCII title summary 4.
- **[Bb File](../docs/五/note.md)** (`docs/五/note.md`) — Non-ASCII title summary 5.
- **[Bc File](../docs/六/note.md)** (`docs/六/note.md`) — Non-ASCII title summary 6.
EOF_CPFX
(cd "$TEST_P5_WIKI_WS" && ./rnex plugin llm-wiki lint --shallow --quiet) || { fail "Cross-prefix am-bc split failed"; exit 1; }
[ ! -f "$TEST_P5_WIKI_WS/.rnex/wiki/repo-nexus-docs-am-bc.md" ] || { fail "Oversized cross-prefix shard repo-nexus-docs-am-bc.md was not split/replaced"; exit 1; }
[ -f "$TEST_P5_WIKI_WS/.rnex/wiki/repo-nexus-docs-a.md" ] && [ -f "$TEST_P5_WIKI_WS/.rnex/wiki/repo-nexus-docs-b.md" ] || { fail "Expected cross-prefix am-bc split to create repo-nexus-docs-a.md and repo-nexus-docs-b.md"; exit 1; }
[ "$(LC_ALL=C grep -c '^- \*\*' "$TEST_P5_WIKI_WS/.rnex/wiki"/repo-nexus-docs-*.md 2>/dev/null | awk -F: '{s+=$NF} END {print s+0}')" -eq 6 ] || { fail "Cross-prefix split dropped or duplicated entries"; exit 1; }
pass

if [ "${_STANDALONE_RUN:-0}" -eq 1 ]; then
  report_results
fi
