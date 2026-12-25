#!/bin/sh
# shellcheck shell=sh
# ============================================================================
# plugins/llm-wiki/tests/test_plugin.sh — Self-contained unit tests for llm-wiki
# ============================================================================
set -e

PDIR="$(CDPATH='' cd -- "${0%/*}/.." 2>/dev/null && pwd -P)"
_T_TOT=0; _T_PASS=0; _T_FAIL=0
_T_TMP="$(cd -P -- "$(mktemp -d)" && pwd -P)"
_t_cleanup() { rm -rf "${_T_TMP:?}"; }
trap '_t_cleanup' EXIT INT TERM
run_test() { _T_TOT=$((_T_TOT + 1)); printf '==> Test %d: %s\n' "$_T_TOT" "$1"; }
pass() { _T_PASS=$((_T_PASS + 1)); printf '  [✓] Passed\n'; }
fail() { _T_FAIL=$((_T_FAIL + 1)); printf '  [✗] FAILED: %s\n' "$1" >&2; }
_t_finish() {
  [ -n "${TEST_METRICS_FILE:-}" ] && printf '%d %d %d\n' "$_T_TOT" "$_T_PASS" "$_T_FAIL" > "$TEST_METRICS_FILE"
  printf '\n====================================\n'
  if [ "$_T_FAIL" -eq 0 ] && [ "$_T_TOT" -gt 0 ]; then
    printf '  All %d Automated Tests Passed! ✓\n====================================\n' "$_T_TOT"; return 0
  fi
  printf '  %d/%d Passed, %d FAILED\n====================================\n' "$_T_PASS" "$_T_TOT" "$_T_FAIL"; return 1
}

# ---- Self-contained SDK stubs isolating plugins/llm-wiki/lib/*.sh ----------
STUB_REPOS_DIR="repos"
STUB_REPOS_META=""
STUB_DISABLED_REPOS=""
STUB_CFG_SCALARS=""
STUB_CFG_SOURCES=""
STUB_CFG_SOURCES_RC=1
STUB_CFG_EXCLUDES=""
STUB_CFG_EXCLUDES_RC=1

rnex_sdk_get_workspace_root() { printf '%s' "${1:-${RNEX_WORKSPACE_ROOT:-$PWD}}"; }
rnex_sdk_get_repos_dir() { printf '%s' "$STUB_REPOS_DIR"; }
rnex_sdk_list_repos_metadata() { printf '%s' "$STUB_REPOS_META"; }
rnex_sdk_repo_is_enabled() {
  case " ${STUB_DISABLED_REPOS:-} " in *" $2 "*) return 1 ;; *) return 0 ;; esac
}
rnex_sdk_mktemp_in() { mkdir -p "$1" && mktemp "${1%/}/${2:-.tmp}.XXXXXX"; }
rnex_sdk_atomic_write() { chmod "${3:-0644}" "$2" 2>/dev/null || true; mv -f "$2" "$1"; }
rnex_sdk_with_lock() { shift 3; "$@"; }
rnex_sdk_validate_rel_path() {
  _v_ws="$1"; _v_rel="$2"
  case "$_v_rel" in ''|/*|.|..|../*|*/../*|*/..) return 1 ;; esac
  [ ! -L "$_v_ws/$_v_rel" ] || return 1
  return 0
}
rnex_sdk_assert_contained_file() {
  _a_ws="$1"; _a_f="$2"
  case "/$_a_f/" in */../*) return 1 ;; esac
  [ -f "$_a_f" ] && [ ! -L "$_a_f" ] || return 1
  _a_wc="$(cd -P -- "$_a_ws" 2>/dev/null && pwd -P)" || return 1
  _a_dc="$(cd -P -- "${_a_f%/*}" 2>/dev/null && pwd -P)" || return 1
  case "$_a_dc/${_a_f##*/}" in "$_a_wc"/?*) return 0 ;; *) return 1 ;; esac
}
rnex_sdk_plugin_get_config_scalar() {
  _k="$3"
  [ -n "$STUB_CFG_SCALARS" ] || return 1
  _hit="$(printf '%s\n' "$STUB_CFG_SCALARS" | awk -F= -v k="$_k" '$1 == k { sub(/^[^=]*=/, ""); print; exit }')"
  [ -n "$_hit" ] || return 1
  printf '%s' "$_hit"
}
rnex_sdk_plugin_get_config_seq_records() {
  _k="$4"
  _r_us="$(printf '\037')"
  case "$_k" in
    sources)
      [ "$STUB_CFG_SOURCES_RC" -eq 0 ] || return "$STUB_CFG_SOURCES_RC"
      _raw="$STUB_CFG_SOURCES"
      ;;
    exclude)
      [ "$STUB_CFG_EXCLUDES_RC" -eq 0 ] || return "$STUB_CFG_EXCLUDES_RC"
      _raw="$STUB_CFG_EXCLUDES"
      ;;
    *) return 1 ;;
  esac
  if [ -n "$_raw" ]; then
    printf '%s\n' "$_raw" | while IFS= read -r _item || [ -n "$_item" ]; do
      if [ -n "$_item" ]; then printf 'S%s%s\n' "$_r_us" "$_item"; fi
    done
  fi
  return 0
}

# Source plugin libraries directly (isolated from core lib/)
PLUGIN_ROOT="$PDIR"
export PLUGIN_ROOT
# shellcheck source=plugins/llm-wiki/lib/utils.sh
. "$PDIR/lib/utils.sh"
# shellcheck source=plugins/llm-wiki/lib/config.sh
. "$PDIR/lib/config.sh"
# shellcheck source=plugins/llm-wiki/lib/source_helpers.sh
. "$PDIR/lib/source_helpers.sh"
# shellcheck source=plugins/llm-wiki/lib/btree_helpers.sh
. "$PDIR/lib/btree_helpers.sh"
# shellcheck source=plugins/llm-wiki/lib/lint_helpers.sh
. "$PDIR/lib/lint_helpers.sh"

_NL='
'
_TAB="$(printf '\t')"
_US="$(printf '\037')"

run_test "llm-wiki: manifest contract and hooks skill projection / disable guard"
if ! grep -q '^name: llm-wiki$' "$PDIR/plugin.yaml" || \
   ! grep -q '^  ingest:$' "$PDIR/plugin.yaml" || \
   ! grep -q '^  lint:$' "$PDIR/plugin.yaml"; then
  fail "plugin.yaml manifest contract mismatch"; exit 1
fi
_HWS="$_T_TMP/hws"; mkdir -p "$_HWS"
_HEV="$_T_TMP/hev"
# shellcheck disable=SC2030
(
  export RNEX_ROOT="$_HWS" NEXUS_DIR="$_HWS"
  rnex_sdk_sync_plugin_skills() { printf 'SYNC:%s:%s\n' "$1" "$2" > "$_HEV"; }
  rnex_sdk_clean_plugin_skills() { printf 'CLEAN:%s:%s\n' "$1" "$2" >> "$_HEV"; }
  # shellcheck source=plugins/llm-wiki/hooks/after_sync.sh
  . "$PDIR/hooks/after_sync.sh"
  grep -q "SYNC:$_HWS:llm-wiki" "$_HEV" || exit 10
  : > "$_HEV"
  RNEX_PLUGIN_NAME="claude" sh -c '. "$1"' _ "$PDIR/hooks/before_plugin_disable.sh"
  [ ! -s "$_HEV" ] || exit 11
  RNEX_PLUGIN_NAME="llm-wiki"
  # shellcheck source=plugins/llm-wiki/hooks/before_plugin_disable.sh
  . "$PDIR/hooks/before_plugin_disable.sh"
  grep -q "CLEAN:$_HWS:llm-wiki" "$_HEV" || exit 12
) || { fail "llm-wiki hooks failed ($?)"; exit 1; }
pass

run_test "llm-wiki: config contract, upward prefix, and B8 wikiDir security boundaries"
_CWS="$_T_TMP/cws"; mkdir -p "$_CWS/repos/api" "$_CWS/docs"
ln -s "$_CWS/docs" "$_CWS/sym-wiki"
STUB_REPOS_META="api${_TAB}true${_TAB}false${_TAB}repos/api${_NL}"

for _bad_dir in "." "../escape" "/abs" ".git" ".git/wiki" ".rnex" ".rnex/tmp" "repos" "repos/api" "sym-wiki"; do
  if (RNEX_CFG_WIKI_DIR="$_bad_dir" load_wiki_config_contract "$_CWS" 2>/dev/null); then
    fail "Unsafe wikiDir accepted: $_bad_dir"; exit 1
  fi
done
if (RNEX_CFG_INDEX_FILE="same.md" RNEX_CFG_LOG_FILE="same.md" load_wiki_config_contract "$_CWS" 2>/dev/null); then
  fail "Identical indexFile/logFile accepted"; exit 1
fi
if (RNEX_CFG_BTREE_SHARD_MAX_ENTRIES="0" load_wiki_config_contract "$_CWS" 2>/dev/null); then
  fail "Zero threshold accepted"; exit 1
fi

RNEX_CFG_WIKI_DIR="team/wiki" RNEX_CFG_RELATIVE_LINKS="strip" load_wiki_config_contract "$_CWS"
[ "$RNEX_WIKI_UP_PREFIX" = "../../" ] && [ "$RNEX_WIKI_RELATIVE_LINKS" = "strip" ] && [ "$RNEX_WIKI_ROOT" = "$_CWS/team/wiki" ] || {
  fail "Custom wiki config resolution failed"; exit 1
}
pass

run_test "llm-wiki: globstar, [!...] character class, exclude, disabled repos, and empty sources"
_SWS="$_T_TMP/sws"; mkdir -p "$_SWS/docs/sub" "$_SWS/repos/api/docs" "$_SWS/repos/disabled-r/docs"
printf '# Top\n' > "$_SWS/README.md"
printf '# Alpha\n' > "$_SWS/docs/alpha.md"
printf '# Draft\n' > "$_SWS/docs/draft.md"
printf '# Nested\n' > "$_SWS/docs/sub/guide.md"
printf '# API\n' > "$_SWS/repos/api/README.md"
printf '# Disabled\n' > "$_SWS/repos/disabled-r/README.md"
ln -s "$_SWS/README.md" "$_SWS/docs/sym.md"

if ! match_globstar_path "docs/sub/guide.md" "docs/**/*.md" || \
   ! match_globstar_path "docs/alpha.md" "docs/[!d]*.md"; then
  fail "Globstar or [!...] match failed"; exit 1
fi
if match_globstar_path "docs/draft.md" "docs/[!d]*.md"; then fail "Negated char class matched draft.md"; exit 1; fi

RNEX_CFG_WIKI_DIR=".rnex/wiki" RNEX_CFG_RELATIVE_LINKS="" load_wiki_config_contract "$_SWS"
STUB_DISABLED_REPOS="disabled-r"
STUB_CFG_SOURCES_RC=0
STUB_CFG_SOURCES="README.md${_NL}docs/[!d]*.md${_NL}docs/sub/**/*.md${_NL}{reposDir}/**/README.md${_NL}"
STUB_CFG_EXCLUDES_RC=0
STUB_CFG_EXCLUDES="docs/sub/**${_NL}"

_cand="$_T_TMP/cands"
resolve_candidate_sources "" "$_cand"
if ! grep -Fxq "README.md" "$_cand" || ! grep -Fxq "docs/alpha.md" "$_cand" || ! grep -Fxq "repos/api/README.md" "$_cand"; then
  fail "Candidate discovery missed expected files"; exit 1
fi
if grep -q "draft.md" "$_cand" || grep -q "docs/sub/guide.md" "$_cand" || grep -q "disabled-r" "$_cand" || grep -q "sym.md" "$_cand"; then
  fail "Candidate filter failed (got: $(tr '\n' ' ' < "$_cand"))"; exit 1
fi

# Explicit empty sources: [] returns 0 candidates (no fallback to defaults)
STUB_CFG_SOURCES=""
: > "$_cand"
resolve_candidate_sources "" "$_cand"
[ ! -s "$_cand" ] || { fail "Empty sources: [] fell back to defaults"; exit 1; }
pass

run_test "llm-wiki: markdown title/summary extraction, relativeLinks rewrite vs strip, UTF-8 safety"
_MWS="$_T_TMP/mws"; mkdir -p "$_MWS/docs/guides" "$_MWS/docs/ref" "$_MWS/.rnex/tmp"
printf '# Target\n' > "$_MWS/docs/ref/target.md"
cat <<'EOF_MD' > "$_MWS/docs/guides/intro.md"
# [Intro Guide](https://example.invalid) v1

## Read [target spec](../ref/target.md#sec) and ![logo](pic.png) and [[MissingPage|Alias]] café naïve 🚀
EOF_MD
: > "$_MWS/docs/guides/empty.bin"

RNEX_WORKSPACE_ROOT="$_MWS" RNEX_WIKI_UP_PREFIX="../../" RNEX_WIKI_RECORD_SUMMARY_MAX_LENGTH=120
_bt="\`"
_line_rw="$(build_wiki_entry_line "docs/guides/intro.md" "../../" "rewrite" 160)"
if ! printf '%s\n' "$_line_rw" | grep -q "^- \*\*\[Intro Guide v1\](../../docs/guides/intro.md)\*\* (${_bt}docs/guides/intro.md${_bt}) — " || \
   ! printf '%s\n' "$_line_rw" | grep -q '\[target spec\](../../docs/ref/target.md#sec)' || \
   ! printf '%s\n' "$_line_rw" | grep -q 'Alias'; then
  fail "Rewrite mode entry line mismatch: $_line_rw"; exit 1
fi

_line_st="$(build_wiki_entry_line "docs/guides/intro.md" "../../" "strip" 140)"
if printf '%s\n' "$_line_st" | grep -q '\](../../docs/ref/target.md' || \
   ! printf '%s\n' "$_line_st" | grep -q 'target spec'; then
  fail "Strip mode left markdown link intact: $_line_st"; exit 1
fi

_trunc="$(sanitize_markdown_summary "Café [broken link](path/file.md)" 14)"
! printf '%s' "$_trunc" | grep -q '\[' || { fail "Truncation split incomplete markdown link: $_trunc"; exit 1; }

_bin_line="$(build_wiki_entry_line "docs/guides/empty.bin" "../../" "rewrite" 100)"
printf '%s\n' "$_bin_line" | grep -q 'empty.bin' || { fail "Binary file fallback failed"; exit 1; }
pass

run_test "llm-wiki: B-Tree splitting (1/2/3-char & identical titles), ingest --force, and up-to-date"
_BWS="$_T_TMP/bws"; mkdir -p "$_BWS/docs" "$_BWS/repos/api" "$_BWS/.rnex/tmp"
STUB_REPOS_META="api${_TAB}true${_TAB}false${_TAB}repos/api${_NL}"
STUB_DISABLED_REPOS=""
STUB_CFG_EXCLUDES_RC=1
STUB_CFG_SOURCES_RC=0
STUB_CFG_SOURCES="README.md${_NL}docs${_NL}repos/api/README.md${_NL}"

printf '# Workspace Root\nOverview doc.\n' > "$_BWS/README.md"
printf '# API Service\nAPI overview.\n' > "$_BWS/repos/api/README.md"
for _i in 1 2 3 4 5 6; do
  printf '# Alpha Item %s\nAlpha summary %s.\n' "$_i" "$_i" > "$_BWS/docs/alpha-0${_i}.md"
done
printf '# Duplicate Heading\nFirst copy.\n' > "$_BWS/docs/dup-a.md"
printf '# Duplicate Heading\nSecond copy.\n' > "$_BWS/docs/dup-b.md"
printf '# Beta Doc\nBeta summary.\n' > "$_BWS/docs/beta-01.md"

RNEX_CFG_WIKI_DIR=".rnex/wiki" RNEX_CFG_BTREE_SHARD_MAX_ENTRIES=4 RNEX_CFG_BTREE_ROOT_MAX_LINES=80
load_wiki_config_contract "$_BWS"

_mf="$_T_TMP/ingest_mf"
resolve_missing_sources_to_ingest "" "$_mf"
ingest_missing_sources_into_btree "$_mf" "" >/dev/null

[ -f "$RNEX_WIKI_INDEX_FILE" ] && [ -f "$RNEX_WIKI_LOG_FILE" ] || { fail "index.md or log.md missing"; exit 1; }
_shard_cnt="$(find "$RNEX_WIKI_ROOT" -maxdepth 1 -name 'docs-*.md' -o -name 'repo-nexus*.md' | wc -l | tr -d ' ')"
[ "$_shard_cnt" -ge 3 ] || { fail "Expected B-Tree split shards >= 3 (got $_shard_cnt)"; exit 1; }
_dup_hits="$(grep -rl 'Duplicate Heading' "$RNEX_WIKI_ROOT" | xargs grep -c 'Duplicate Heading' | awk -F: '{s+=$NF} END {print s+0}')"
[ "$_dup_hits" -eq 2 ] || { fail "Identical titles collapsed (hits=$_dup_hits)"; exit 1; }

# No shard exceeds btreeShardMaxEntries=4 except cross-prefix/collision leaves if any; verify alpha split
for _s in "$RNEX_WIKI_ROOT"/repo-nexus*.md; do
  [ -f "$_s" ] || continue
  _n="$(grep -c '^- \*\*' "$_s" 2>/dev/null || true)"
  [ "${_n:-0}" -le 4 ] || { fail "Shard ${_s##*/} has $_n entries > 4"; exit 1; }
done

# Incremental ingest is a clean no-op
: > "$_mf"
resolve_missing_sources_to_ingest "" "$_mf"
[ ! -s "$_mf" ] || { fail "Incremental ingest reported already-ingested docs"; exit 1; }

# Edit one doc and force re-ingest
printf '# Alpha Item 1 Revised\n## Updated summary heading.\n' > "$_BWS/docs/alpha-01.md"
resolve_candidate_sources "docs/alpha-01.md" "$_mf"
force_reingest_sources_into_btree "$_mf" "docs/alpha-01.md" >/dev/null
if ! grep -rq 'Alpha Item 1 Revised' "$RNEX_WIKI_ROOT" || grep -rq 'Alpha summary 1' "$RNEX_WIKI_ROOT"; then
  fail "Force re-ingest failed to update entry in place"; exit 1
fi
pass

run_test "llm-wiki: lint deep/shallow, dead ref pruning, shard reroute, symlinks, and log rolling"
# Introduce dead doc, stale summary, wrong link depth, symlink in wikiDir, and oversized log
rm -f "$_BWS/docs/alpha-06.md"
printf '# Alpha Item 2\n## Changed outside wiki\n' > "$_BWS/docs/alpha-02.md"
ln -s "$_BWS/README.md" "$RNEX_WIKI_ROOT/bad-sym.md"

# Corrupt link depth on beta entry cleanly via awk
for _f in "$RNEX_WIKI_ROOT"/repo-nexus*.md; do
  [ -f "$_f" ] || continue
  if grep -q 'beta-01\.md' "$_f"; then
    sed 's|\.\./\.\./docs/beta-01\.md|../docs/beta-01.md|g' "$_f" > "$_f.tmp" && mv "$_f.tmp" "$_f"
  fi
done

# Shallow lint fixes link depth, prunes dead alpha-06, prunes symlink inside .rnex/wiki, leaves alpha-02 stale summary
lint_existing_wiki_directory 1 1 0
[ ! -L "$RNEX_WIKI_ROOT/bad-sym.md" ] || { fail "Symlink inside .rnex/wiki not pruned"; exit 1; }
! grep -q 'alpha-06\.md' "$RNEX_WIKI_ROOT"/repo-nexus*.md || { fail "Dead reference alpha-06.md not pruned"; exit 1; }
grep -rq '\.\./\.\./docs/beta-01\.md' "$RNEX_WIKI_ROOT" || { fail "Shallow lint did not heal link depth"; exit 1; }

# Deep lint heals stale summary for alpha-02
lint_existing_wiki_directory 0 1 0
grep -rq 'Changed outside wiki' "$RNEX_WIKI_ROOT" || { fail "Deep lint did not refresh stale summary"; exit 1; }

# Log rolling buffer trims to logMaxRecords=5
_bt="\`"
{
  printf '# Wiki Operational Log\n\n'
  for _j in 1 2 3 4 5 6 7 8; do
    printf -- '- **2026-01-0%s** | %singest%s | entry-%s\n' "$_j" "$_bt" "$_bt" "$_j"
  done
} > "$RNEX_WIKI_LOG_FILE"
trim_wiki_log_records "$RNEX_WIKI_LOG_FILE" 5
if [ "$(grep -c '^- \*\*' "$RNEX_WIKI_LOG_FILE")" -ne 5 ] || ! grep -q 'entry-8' "$RNEX_WIKI_LOG_FILE" || grep -q 'entry-1' "$RNEX_WIKI_LOG_FILE"; then
  fail "Log rolling buffer failed"; exit 1
fi

# Custom wikiDir rejects symlinks without --prune-symlinks, succeeds with --prune-symlinks
mkdir -p "$_BWS/custom-wiki"
printf '# Custom Index\n\n<!-- router -->\n' > "$_BWS/custom-wiki/index.md"
ln -s "$_BWS/README.md" "$_BWS/custom-wiki/ext-sym.md"
RNEX_CFG_WIKI_DIR="custom-wiki" load_wiki_config_contract "$_BWS"
if lint_existing_wiki_directory 1 1 0 2>/dev/null; then fail "Custom wikiDir should reject symlink without --prune-symlinks"; exit 1; fi
lint_existing_wiki_directory 1 1 1
[ ! -L "$_BWS/custom-wiki/ext-sym.md" ] || { fail "--prune-symlinks did not remove symlink"; exit 1; }
pass

_t_finish
