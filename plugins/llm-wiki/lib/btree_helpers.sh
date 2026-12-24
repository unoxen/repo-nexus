#!/bin/sh
# shellcheck shell=sh
# shellcheck disable=SC2016
# =============================================================================
# File: plugins/llm-wiki/lib/btree_helpers.sh
# Architectural Layer: Domain Helpers (helpers/)
# Single Responsibility: Maintain flat B-Tree shards (.rnex/wiki/*.md): merge
# missing sources (default ingest), re-index existing sources (forced ingest),
# maintain strict LC_ALL=C sort order, consolidate/split shards, compile the
# .rnex/wiki/index.md router, and append audit entries to log.md.
#
# Design Patterns Applied:
#   - Builder Pattern: Incrementally merges entries and builds clean Markdown
#     shard catalogs and root router index tables.
#   - Strategy Pattern: Two interchangeable ingestion strategies share one
#     entry builder and one shard writer:
#       * ingest_missing_sources_into_btree  (missing-only, default)
#       * force_reingest_sources_into_btree  (--force: replace stale entries)
#   - Information Expert (GRASP): Encapsulates title extraction, summary
#     sanitization, B-Tree shard routing, and Markdown shard formatting.
#   - Don't Repeat Yourself (DRY): Centralizes canonical entry construction
#     (build_wiki_entry_line — the SINGLE source of truth reused by ingest AND
#     lint), routed shard upserts (upsert_wiki_entry_line), entry removal
#     (remove_wiki_entries_for_paths), sub-shard consolidation
#     (consolidate_gapped_sub_shards), atomic shard writing
#     (write_btree_shard_entries), link-depth healing
#     (heal_entry_title_link_depth), and entry re-routing
#     (reroute_wiki_entry_line), and reuses RNEX_WIKI_AWK_LIB from utils.sh.
#
# Variable Scoping Contract:
#   POSIX sh has no `local`. Helpers that return data on stdout are designed to
#   be invoked via command substitution "$(...)" (subshell), so their working
#   variables never leak into the caller. Helpers executed in the caller's
#   shell use a unique per-function variable prefix (e.g. `_rwe_`, `_cg_`).
#
# Standards: Pure POSIX Shell (/bin/sh), OWASP ASVS A03 Atomic File Operations.
# =============================================================================

# Guard against redundant multiple inclusion
if [ "${RNEX_LLM_WIKI_BTREE_HELPERS_SH_SOURCED:-0}" = "1" ]; then
    # shellcheck disable=SC2317
    return 0 2>/dev/null || exit 0
fi
RNEX_LLM_WIKI_BTREE_HELPERS_SH_SOURCED=1

# -----------------------------------------------------------------------------
# ensure_baseline_flat_shards
# Summary: Ensures at least the baseline repo-nexus.md shard exists inside
#          $RNEX_WIKI_ROOT when no repo-nexus* shards have been created yet.
# @returns: 0 on success.
# @sideEffects: Creates ${RNEX_WIKI_ROOT}/repo-nexus.md if no repo-nexus* shard exists.
# -----------------------------------------------------------------------------
_validate_wiki_base_id() {
    _vwb_id="${1:-}"
    case "$_vwb_id" in
        ''|.|..|*..*|-*|*/*|*\\*|*[!a-z0-9._-]*)
            return 1
            ;;
        repo-nexus|repo-nexus-[a-z0-9._-]*|repos-[a-z0-9._-]*)
            return 0
            ;;
        *)
            return 1
            ;;
    esac
}

_assert_wiki_target_safe() {
    _awt_path="${1:-}"
    [ -n "$_awt_path" ] || return 1
    case "/$_awt_path/" in
        */../*) return 1 ;;
    esac
    [ ! -L "$_awt_path" ] || return 1
    if [ -e "$_awt_path" ] && [ ! -f "$_awt_path" ]; then
        return 1
    fi
    _awt_w_canon="$(cd -P -- "$RNEX_WIKI_ROOT" 2>/dev/null && pwd -P)" || return 1
    _awt_p_dir="$(dirname -- "$_awt_path")"
    _awt_p_canon="$(cd -P -- "$_awt_p_dir" 2>/dev/null && pwd -P)" || return 1
    _awt_full="${_awt_p_canon}/$(basename -- "$_awt_path")"
    case "$_awt_full" in
        "${_awt_w_canon}"/?*) return 0 ;;
        *) return 1 ;;
    esac
}

ensure_baseline_flat_shards() {
    mkdir -p "$RNEX_WIKI_ROOT"
    _has_nexus_shard=0
    for _nf in "${RNEX_WIKI_ROOT}"/repo-nexus*.md; do
        if [ -L "$_nf" ]; then
            printf 'Error [wiki]: Refusing to operate on symbolic link shard: %s\n' "$_nf" >&2
            return 1
        fi
        [ -f "$_nf" ] && { _has_nexus_shard=1; break; }
    done
    if [ "$_has_nexus_shard" -eq 0 ]; then
        _eb_target="${RNEX_WIKI_ROOT}/repo-nexus.md"
        _assert_wiki_target_safe "$_eb_target" || {
            printf 'Error [wiki]: Refusing unsafe baseline shard target: %s\n' "$_eb_target" >&2
            return 1
        }
        _eb_tmp="$(_wiki_mktemp_in "$RNEX_WIKI_ROOT" ".tmp.rn")" || return 1
        cat <<'EOF' > "$_eb_tmp" || { rm -f "$_eb_tmp"; return 1; }
# Wiki Shard: repo-nexus

- *(No source pages indexed for `repo-nexus` yet.)*
EOF
        _wiki_atomic_write "$_eb_target" "$_eb_tmp" 0644 || { rm -f "$_eb_tmp"; return 1; }
    fi
    return 0
}

# -----------------------------------------------------------------------------
# write_btree_shard_entries
# Summary: Atomically writes or merges catalog entries into a target B-Tree
#          shard file with canonical header and embedded base shard metadata,
#          maintaining strict LC_ALL=C unique sort order.
# @param $1: target_shard_file - Absolute path to target .md shard file.
# @param $2: base_shard_id     - Canonical base shard ID for metadata comment.
# @param $3: entries_source    - File path containing entries OR single entry line.
# @param $4: is_file_source    - "1" if $3 is a file path, "0" if $3 is a single line.
# @returns: 0 on success.
# @sideEffects: Atomically creates or updates $1 in sorted unique order.
# -----------------------------------------------------------------------------
write_btree_shard_entries() {
    _wb_file="$1"
    _wb_base_id="$2"
    _wb_source="$3"
    _wb_is_file="${4:-0}"

    _assert_wiki_target_safe "$_wb_file" || {
        printf 'Error [wiki]: Refusing unsafe shard target: %s\n' "$_wb_file" >&2
        return 1
    }
    _validate_wiki_base_id "$_wb_base_id" || {
        printf 'Error [wiki]: Refusing unsafe base shard id: %s\n' "$_wb_base_id" >&2
        return 1
    }

    _wb_dir="$(dirname -- "$_wb_file")"
    _wb_sid="$(basename -- "$_wb_file" .md)"
    _wb_merged="$(_wiki_mktemp_in "${RNEX_WORKSPACE_ROOT}/.rnex/tmp" ".mrg")" || return 1
    : > "$_wb_merged"

    if [ -f "$_wb_file" ]; then
        LC_ALL=C grep '^- \*\*' "$_wb_file" >> "$_wb_merged" 2>/dev/null || true
    fi

    if [ "$_wb_is_file" = "1" ]; then
        [ -f "$_wb_source" ] && cat "$_wb_source" >> "$_wb_merged"
    else
        [ -n "$_wb_source" ] && printf '%s\n' "$_wb_source" >> "$_wb_merged"
    fi

    atomic_sort_unique_file "$_wb_merged" || { rm -f "$_wb_merged"; return 1; }

    _wb_tmp="$(_wiki_mktemp_in "$_wb_dir" ".wb")" || { rm -f "$_wb_merged"; return 1; }
    if ! {
        printf '# Wiki Index Shard: %s\n<!-- base: %s -->\n\n' "$_wb_sid" "$_wb_base_id" > "$_wb_tmp" &&
        cat "$_wb_merged" >> "$_wb_tmp"
    }; then
        rm -f "$_wb_merged" "$_wb_tmp"
        return 1
    fi
    rm -f "$_wb_merged"
    _wiki_atomic_write "$_wb_file" "$_wb_tmp" 0644 || { rm -f "$_wb_tmp"; return 1; }
    return 0
}

# -----------------------------------------------------------------------------
# heal_entry_title_link_depth
# Summary: Ensures a catalog entry's title Markdown link target uses the current
#          RNEX_WIKI_UP_PREFIX depth when the referenced workspace file exists.
# @param $1: entry_line - Catalog bullet line ('- **[Title](target)** (`path`) — ...').
# @param $2: doc_rel    - Workspace-relative document path.
# @returns: Healed (or unchanged) entry line on stdout; returns 0 if modified, 1 if unchanged.
# @pure
# -----------------------------------------------------------------------------
heal_entry_title_link_depth() {
    _hl_line="$1"
    _hl_rel="$2"
    if [ -n "$_hl_rel" ] && [ -f "${RNEX_WORKSPACE_ROOT}/${_hl_rel}" ]; then
        _hl_expected="${RNEX_WIKI_UP_PREFIX:-../../}${_hl_rel}"
        _hl_curr="$(printf '%s\n' "$_hl_line" | LC_ALL=C sed -n 's/^- \*\*\[[^]]*\](\([^)]*\)).*/\1/p')"
        if [ -n "$_hl_curr" ] && [ "$_hl_curr" != "$_hl_expected" ]; then
            _hl_title="$(extract_entry_title "$_hl_line")"
            _hl_rest="${_hl_line#*\*\* (\`"${_hl_rel}"\`)}"
            printf -- '- **[%s](%s)** (`%s`)%s\n' "$_hl_title" "$_hl_expected" "$_hl_rel" "$_hl_rest"
            return 0
        fi
    fi
    printf '%s\n' "$_hl_line"
    return 1
}

# -----------------------------------------------------------------------------
# reroute_wiki_entry_line
# Summary: Parses a displaced wiki catalog entry line, heals its link depth,
#          resolves its canonical destination B-Tree shard file, and merges it
#          into that shard in sorted order.
# @param $1: entry_line       - Catalog entry line to re-route.
# @param $2: fallback_base_id - Fallback base shard ID if entry lacks a path.
# @returns: "<target_shard_id>|<title>" on stdout.
# @sideEffects: Merges entry into resolved target shard file.
# -----------------------------------------------------------------------------
reroute_wiki_entry_line() {
    _rr_line="$1"
    _rr_fallback_base="$2"

    _rr_rel="$(extract_entry_rel_path "$_rr_line")"
    _rr_title="$(extract_entry_title "$_rr_line")"

    # Entries without a parsable path cannot derive a base shard from their
    # location, so the caller-supplied fallback base shard is used instead.
    _rr_base_id=""
    [ -n "$_rr_rel" ] || _rr_base_id="$_rr_fallback_base"

    # Heal link depth first so the merged line is canonical, then delegate the
    # routing + atomic merge to the shared upsert helper (DRY).
    _rr_line="$(heal_entry_title_link_depth "$_rr_line" "$_rr_rel" || true)"
    _rr_result="$(upsert_wiki_entry_line "$_rr_line" "$_rr_base_id")" || return 1
    _rr_target_id="${_rr_result%%|*}"

    printf '%s|%s\n' "$_rr_target_id" "$_rr_title"
    return 0
}

# -----------------------------------------------------------------------------
# upsert_wiki_entry_line
# Summary: Routes a single canonical catalog entry line to its destination
#          B-Tree shard (base shard derived from the entry path, sub-shard
#          derived from the entry title) and merges it atomically in strict
#          LC_ALL=C sorted unique order.
# @pattern Information Expert — the entry line itself carries every datum
#          (path, title) required to determine its shard.
# @param $1: entry_line       - Canonical catalog entry line.
# @param $2: base_id_override - Optional base shard ID; when empty the base ID
#                               is derived from the entry's workspace path.
# @returns: "<target_shard_id>|<shard_existed 0|1>" on stdout.
# @sideEffects: Creates or rewrites the resolved target shard file. Invoke via
#               "$(...)" so working variables stay scoped to a subshell.
# -----------------------------------------------------------------------------
upsert_wiki_entry_line() {
    _ue_line="$1"
    _ue_base="${2:-}"

    _ue_rel="$(extract_entry_rel_path "$_ue_line")"
    _ue_title="$(extract_entry_title "$_ue_line")"
    [ -n "$_ue_base" ] || _ue_base="$(derive_shard_id_for_workspace_path "$_ue_rel")"

    # Sub-shard routing depends on the title, so a title change can legitimately
    # move an entry to a different sub-shard than the one it previously lived in.
    _ue_target="$(resolve_target_btree_shard_file "$_ue_base" "$_ue_title" "$_ue_rel")"

    _ue_existed=0
    [ -f "$_ue_target" ] && _ue_existed=1

    write_btree_shard_entries "$_ue_target" "$_ue_base" "$_ue_line" "0" || return 1
    printf '%s|%s\n' "$(basename "$_ue_target" .md)" "$_ue_existed"
    return 0
}

# -----------------------------------------------------------------------------
# extract_markdown_title_and_summary
# Summary: Extracts a canonical entry title and bounded summary from any
#          workspace source file:
#            - For Markdown files (*.md, *.mdx, *.markdown): extracts the first
#              H1 heading as title (falling back to $2) and reads all readable
#              Markdown headers ordered by level (#, then ##, then ### and
#              lower) up to max_summary_len, skipping YAML frontmatter and
#              fenced code blocks.
#            - For non-Markdown files: uses $2 (filename) as title and reads
#              all readable '#' comment lines (skipping shebangs, shellcheck
#              directives, and decorative dividers) up to max_summary_len.
#            - If a file has no readable headers or '#' comments, returns an
#              empty summary string so only the title link is emitted.
# @param $1: abs_file_path   - Absolute path to the workspace source file.
# @param $2: fallback_title  - Fallback title (e.g. basename) if no H1 exists.
# @param $3: max_summary_len - Maximum summary character length (default: 100).
# @returns: "<title>|<summary>" on stdout.
# @pure
# -----------------------------------------------------------------------------
extract_markdown_title_and_summary() {
    _file="$1"
    _fallback="$2"
    _max_len="${3:-${RNEX_WIKI_RECORD_SUMMARY_MAX_LENGTH:-100}}"
    case "$_max_len" in
        ''|*[!0-9]*|0) _max_len=100 ;;
    esac

    _is_md=0
    case "$_file" in
        *.md|*.MD|*.mdx|*.MDX|*.markdown|*.MARKDOWN)
            _is_md=1
            ;;
        *.png|*.PNG|*.jpg|*.JPG|*.jpeg|*.JPEG|*.gif|*.GIF|*.webp|*.WEBP|*.ico|*.ICO|*.bmp|*.BMP|*.tiff|*.TIFF|*.pdf|*.PDF|*.zip|*.ZIP|*.tar|*.TAR|*.gz|*.GZ|*.tgz|*.TGZ|*.bz2|*.BZ2|*.xz|*.XZ|*.7z|*.7Z|*.rar|*.RAR|*.woff|*.WOFF|*.woff2|*.WOFF2|*.ttf|*.TTF|*.otf|*.OTF|*.eot|*.EOT|*.mp3|*.MP3|*.mp4|*.MP4|*.wav|*.WAV|*.ogg|*.OGG|*.webm|*.WEBM|*.mov|*.MOV|*.avi|*.AVI|*.wasm|*.WASM|*.o|*.a|*.so|*.dylib|*.dll|*.DLL|*.exe|*.EXE|*.bin|*.BIN|*.pyc|*.class|*.jar|*.JAR|*.db|*.DB|*.sqlite|*.sqlite3)
            printf '%s|\n' "$_fallback"
            return 0
            ;;
    esac

    LC_ALL=C tr '\000' '\001' < "$_file" | LC_ALL=C _BWE_DEF_TITLE="$_fallback" awk -v is_md="$_is_md" -v max_len="$_max_len" "
        ${RNEX_WIKI_AWK_LIB}
        BEGIN { def_title = ENVIRON[\"_BWE_DEF_TITLE\"] }
        function clean_line(s) {
            gsub(/\r/, \"\", s)
            gsub(/[\001-\037\177|]/, \" \", s)
            s = sanitize_utf8(s)
            gsub(/  +/, \" \", s)
            sub(/^ +/, \"\", s)
            sub(/ +\$/, \"\", s)
            return s
        }
        function is_readable(s) {
            return (s ~ /[a-zA-Z0-9]/)
        }
        function visible_len(s,   tmp) {
            tmp = s
            while (match(tmp, /\]\([^()]*\)/)) {
                tmp = substr(tmp, 1, RSTART) substr(tmp, RSTART + RLENGTH)
            }
            return length(tmp)
        }
        BEGIN {
            in_frontmatter = 0
            in_code = 0
            title = \"\"
            summary = \"\"
            max_lvl = 0
        }
        /[\001-\010\013\014\016-\037\177]/ {
            if (is_md == 0) {
                summary = \"\"
                exit
            }
        }
        is_md == 1 {
            if (NR == 1 && /^---[[:space:]]*\$/) {
                in_frontmatter = 1
                next
            }
            if (in_frontmatter == 1) {
                if (/^(---|\.\.\.)[[:space:]]*\$/) in_frontmatter = 0
                next
            }
            if (/^[[:space:]]*(\`\`\`|~~~)/) {
                in_code = !in_code
                next
            }
            if (in_code == 1) next

            if (/^[[:space:]]*#+[[:space:]]+/) {
                line = \$0
                sub(/^[[:space:]]*/, \"\", line)
                match(line, /^#+/)
                lvl = RLENGTH
                sub(/^#+[[:space:]]+/, \"\", line)
                sub(/[[:space:]]+#+[[:space:]]*\$/, \"\", line)
                line = clean_line(line)
                if (is_readable(line)) {
                    if (lvl == 1 && title == \"\") {
                        t_line = line
                        gsub(/[*]/, \" \", t_line)
                        t_line = clean_line(t_line)
                        if (t_line != \"\") title = t_line
                    }
                    hdr_cnt[lvl]++
                    hdrs[lvl, hdr_cnt[lvl]] = line
                    if (lvl > max_lvl) max_lvl = lvl
                }
            }
            next
        }
        is_md == 0 {
            if (NR == 1 && /^#!/) next
            if (/^[[:space:]]*#[[:space:]]*shellcheck[[:space:]]/) next
            if (/^[[:space:]]*#[[:space:]]*(include|define|undef|ifdef|ifndef|if|elif|else|endif|pragma|error|line)([[:space:]<\"(]|\$)/) next
            if (/^[[:space:]]*#/) {
                line = \$0
                sub(/^[[:space:]]*#+[[:space:]]*/, \"\", line)
                sub(/[[:space:]]*#+[[:space:]]*\$/, \"\", line)
                line = clean_line(line)
                if (is_readable(line)) {
                    summary = (summary == \"\") ? line : (summary \" \" line)
                    if (visible_len(summary) >= (max_len + 0)) exit
                }
            }
        }
        END {
            if (title == \"\") title = def_title
            if (is_md == 1) {
                for (l = 1; l <= max_lvl; l++) {
                    c = hdr_cnt[l] + 0
                    for (i = 1; i <= c; i++) {
                        h = hdrs[l, i]
                        summary = (summary == \"\") ? h : (summary \" \" h)
                        if (visible_len(summary) >= (max_len + 0)) break
                    }
                    if (visible_len(summary) >= (max_len + 0)) break
                }
            }
            printf \"%s|%s\n\", title, summary
        }
    "
}

# -----------------------------------------------------------------------------
# resolve_wiki_up_prefix
# Summary: Resolves the upward relative prefix leading from the wiki directory
#          back to the workspace root (e.g. ".rnex/wiki" -> "../../"), honoring
#          a pre-computed RNEX_WIKI_UP_PREFIX when available.
# @returns: Upward prefix string (always ending in "/") on stdout.
# @pure (reads only configuration environment variables)
# -----------------------------------------------------------------------------
resolve_wiki_up_prefix() {
    _rup_prefix="${RNEX_WIKI_UP_PREFIX:-}"
    if [ -z "$_rup_prefix" ] && command -v compute_upward_rel_prefix >/dev/null 2>&1; then
        _rup_prefix="$(compute_upward_rel_prefix "$RNEX_WIKI_REL_DIR")"
    fi
    # Default matches the canonical ".rnex/wiki" depth (two levels deep).
    [ -n "$_rup_prefix" ] || _rup_prefix="../../"
    printf '%s\n' "$_rup_prefix"
}

# -----------------------------------------------------------------------------
# build_wiki_entry_line
# Summary: Builds the canonical catalog entry line for a workspace document
#          directly from its authoritative source content:
#            - **[<title>](<up_prefix><rel_path>)** (`<rel_path>`) — <summary>
#          or, when the file has no readable headers or '#' comments:
#            - **[<title>](<up_prefix><rel_path>)** (`<rel_path>`)
#          This is the SINGLE source of truth for entry construction. Ingest
#          uses it to create/replace entries; deep lint uses it to detect and
#          refresh stale entries. Sharing it guarantees ingest and lint can
#          never disagree about what a "fresh" entry looks like (zero ping-pong).
# @pattern Builder
# @param $1: rel_path   - Workspace-relative path of the source document.
# @param $2: up_prefix  - Upward prefix from the wiki dir to the workspace root.
# @param $3: links_mode - Relative link strategy: "rewrite" (default) or "strip".
# @param $4: max_len    - Optional max summary length (defaults to RNEX_WIKI_RECORD_SUMMARY_MAX_LENGTH or 100).
# @returns: Canonical entry line on stdout and exit 0; exit 1 (no output) if
#           the source document does not exist as a regular file.
# @pure (reads the source document only; invoke via "$(...)")
# -----------------------------------------------------------------------------
build_wiki_entry_line() {
    _bwe_rel="$1"
    _bwe_up="$2"
    _bwe_mode="${3:-rewrite}"
    _bwe_max_len="${4:-${RNEX_WIKI_RECORD_SUMMARY_MAX_LENGTH:-100}}"
    _bwe_abs="${RNEX_WORKSPACE_ROOT}/${_bwe_rel}"

    # Only regular non-symlink files strictly inside canonical workspace root can be indexed.
    _wiki_assert_contained_file "$RNEX_WORKSPACE_ROOT" "$_bwe_abs" || return 1

    # 1. Extract raw title and headers/comments summary from the source.
    _bwe_meta="$(extract_markdown_title_and_summary "$_bwe_abs" "$(basename "$_bwe_rel")" "$_bwe_max_len")"
    _bwe_raw_title="${_bwe_meta%%|*}"
    _bwe_raw_summary="${_bwe_meta#*|}"

    # 2. Title: strip link markup, sanitize, and drop characters that would
    #    break the "**[title](link)**" entry grammar.
    _bwe_title="$(sanitize_markdown_summary "$(strip_markdown_links "$_bwe_raw_title")" 140)"
    _bwe_title="$(printf '%s' "$_bwe_title" | LC_ALL=C tr -d '[]*')"
    [ -n "$_bwe_title" ] || _bwe_title="$(basename "$_bwe_rel")"

    # 3. Summary: if readable headers or comments exist, re-anchor relative
    #    links from the wiki dir (or strip them), then sanitize and truncate
    #    to the configured recordSummaryMaxLength.
    _bwe_summary=""
    if [ -n "$_bwe_raw_summary" ]; then
        _bwe_summary="$(rewrite_markdown_links_in_summary \
            "$_bwe_raw_summary" \
            "$_bwe_rel" \
            "$RNEX_WORKSPACE_ROOT" \
            "$_bwe_up" \
            "$_bwe_mode")"
        _bwe_summary="$(sanitize_markdown_summary "$_bwe_summary" "$_bwe_max_len")"
    fi

    if [ -n "$_bwe_summary" ]; then
        printf -- '- **[%s](%s%s)** (`%s`) — %s\n' \
            "$_bwe_title" "$_bwe_up" "$_bwe_rel" "$_bwe_rel" "$_bwe_summary"
    else
        printf -- '- **[%s](%s%s)** (`%s`)\n' \
            "$_bwe_title" "$_bwe_up" "$_bwe_rel" "$_bwe_rel"
    fi
    return 0
}

# -----------------------------------------------------------------------------
# trim_wiki_log_records
# Summary: Enforces the maximum record ceiling on the operational log file
#          by pruning the oldest bullet records ('^- \*\*') while preserving
#          the markdown header block intact.
# @param $1: log_file    - Absolute path to log.md.
# @param $2: max_records - Maximum allowed record count (default: 1000).
# @returns: 0 on success.
# @sideEffects: Replaces $1 atomically via a temporary file if pruning is needed.
# -----------------------------------------------------------------------------
trim_wiki_log_records() {
    _log_path="$1"
    _max_rec="${2:-1000}"
    [ -f "$_log_path" ] || return 0

    _rec_count="$(LC_ALL=C grep -c '^- \*\*' "$_log_path" 2>/dev/null || true)"
    [ -n "$_rec_count" ] || _rec_count=0
    if [ "$_rec_count" -gt "$_max_rec" ]; then
        _to_skip=$((_rec_count - _max_rec))
        _log_tmp="$(_wiki_mktemp_in "$(dirname -- "$_log_path")" ".trim")" || return 1
        if LC_ALL=C awk -v to_skip="$_to_skip" '
            BEGIN { skipped = 0 }
            /^- \*\*/ {
                if (skipped < to_skip) {
                    skipped++
                    next
                }
            }
            { print }
        ' "$_log_path" > "$_log_tmp"; then
            _wiki_atomic_write "$_log_path" "$_log_tmp" 0644 || { rm -f "$_log_tmp"; return 1; }
        else
            rm -f "$_log_tmp"
            return 1
        fi
    fi
    return 0
}

# -----------------------------------------------------------------------------
# append_wiki_log_entry
# Summary: Appends an ISO-8601 UTC audit record line to .rnex/wiki/log.md
#          and trims the log file to maintain at most RNEX_WIKI_LOG_MAX_RECORDS
#          (default: 1000), cutting oldest records first while preserving header.
# @param $1: action_name - Operation name ("ingest" or "lint").
# @param $2: details     - Human-readable operation summary or document action.
# @returns: 0 on success.
# @sideEffects: Creates, appends to, and prunes $RNEX_WIKI_LOG_FILE.
# -----------------------------------------------------------------------------
append_wiki_log_entry() {
    _action="$(sanitize_single_line_text "$1")"
    _details="$(sanitize_single_line_text "$2")"
    mkdir -p "$RNEX_WIKI_ROOT"
    _assert_wiki_target_safe "$RNEX_WIKI_LOG_FILE" || {
        printf 'Error [wiki]: Refusing unsafe log target: %s\n' "$RNEX_WIKI_LOG_FILE" >&2
        return 1
    }
    _awl_log_dir="$(dirname -- "$RNEX_WIKI_LOG_FILE")"
    _awl_log_tmp="$(_wiki_mktemp_in "$_awl_log_dir" ".log")" || return 1
    if [ -f "$RNEX_WIKI_LOG_FILE" ]; then
        cat "$RNEX_WIKI_LOG_FILE" > "$_awl_log_tmp" || { rm -f "$_awl_log_tmp"; return 1; }
    else
        cat <<'EOF' > "$_awl_log_tmp" || { rm -f "$_awl_log_tmp"; return 1; }
# Wiki Operational Log

EOF
    fi
    _utc_date="$(get_iso_utc_date)"
    printf -- '- **%s** | `%s` | %s\n' "$_utc_date" "$_action" "$_details" >> "$_awl_log_tmp" || { rm -f "$_awl_log_tmp"; return 1; }
    _wiki_atomic_write "$RNEX_WIKI_LOG_FILE" "$_awl_log_tmp" 0644 || { rm -f "$_awl_log_tmp"; return 1; }
    trim_wiki_log_records "$RNEX_WIKI_LOG_FILE" "${RNEX_WIKI_LOG_MAX_RECORDS:-1000}" || return 1
    return 0
}

# -----------------------------------------------------------------------------
# is_wiki_meta_file
# Summary: Returns 0 if the given filename basename is the configured wiki root
#          router (indexFile) or audit log (logFile), or default index.md/log.md.
# -----------------------------------------------------------------------------
is_wiki_meta_file() {
    _iwmf_base="$1"
    _iwmf_idx="$(basename "${RNEX_WIKI_INDEX_FILE:-index.md}")"
    _iwmf_log="$(basename "${RNEX_WIKI_LOG_FILE:-log.md}")"
    [ "$_iwmf_base" = "$_iwmf_idx" ] || [ "$_iwmf_base" = "$_iwmf_log" ] || \
    [ "$_iwmf_base" = "index.md" ] || [ "$_iwmf_base" = "log.md" ]
}

# -----------------------------------------------------------------------------
# compile_root_index_router
# Summary: Deterministically compiles .rnex/wiki/index.md from all existing
#          leaf shards (repo-nexus*.md and repos-*.md) inside $RNEX_WIKI_ROOT.
#          Guarantees line count <= RNEX_WIKI_BTREE_MAX_ROOT_LINES.
# @returns: 0 on success.
# @sideEffects: Writes $RNEX_WIKI_INDEX_FILE atomically.
# -----------------------------------------------------------------------------
compile_root_index_router() {
    ensure_baseline_flat_shards
    _idx_tmp="$(_wiki_mktemp_in "$(dirname -- "$RNEX_WIKI_INDEX_FILE")" ".idx")" || return 1
    cat <<'EOF' > "$_idx_tmp"
# Wiki Index

## 1. Repo Nexus Shards (`repo-nexus*.md`)

| Shard | Entries |
| :--- | :--- |
EOF

    _found_nexus=0
    for _shard in "${RNEX_WIKI_ROOT}"/repo-nexus*.md; do
        [ -f "$_shard" ] || continue
        _found_nexus=1
        _bname="$(basename "$_shard")"
        _cnt="$(LC_ALL=C grep -c '^- \*\*' "$_shard" 2>/dev/null || true)"
        [ -n "$_cnt" ] || _cnt=0
        printf '| [%s](%s) | %s |\n' "$_bname" "$_bname" "$_cnt" >> "$_idx_tmp"
    done
    if [ "$_found_nexus" -eq 0 ]; then
        printf '| *(none)* | 0 |\n' >> "$_idx_tmp"
    fi

    cat <<'EOF' >> "$_idx_tmp"

## 2. Member Repository Shards (`repos-*.md`)

| Shard | Entries |
| :--- | :--- |
EOF

    _found_repos=0
    for _shard in "${RNEX_WIKI_ROOT}"/repos-*.md; do
        [ -f "$_shard" ] || continue
        _found_repos=1
        _bname="$(basename "$_shard")"
        _cnt="$(LC_ALL=C grep -c '^- \*\*' "$_shard" 2>/dev/null || true)"
        [ -n "$_cnt" ] || _cnt=0
        printf '| [%s](%s) | %s |\n' "$_bname" "$_bname" "$_cnt" >> "$_idx_tmp"
    done
    if [ "$_found_repos" -eq 0 ]; then
        printf '| *(none)* | 0 |\n' >> "$_idx_tmp"
    fi

    _wiki_atomic_write "$RNEX_WIKI_INDEX_FILE" "$_idx_tmp" 0644 || { rm -f "$_idx_tmp"; return 1; }
    return 0
}

# -----------------------------------------------------------------------------
# _resolve_existing_doc_target
# Summary: Resolves a relative link path against a base directory inside the
#          workspace root, probing exact path, `.md` suffix, and `/README.md`.
# @param $1: ws_root   - Absolute workspace root path.
# @param $2: base_dir  - Workspace-relative base directory (or empty for root).
# @param $3: cand_path - Candidate relative target path.
# @returns: Existing workspace-relative target path on stdout and 0; 1 if missing.
# @pure (Read-only existence check)
# -----------------------------------------------------------------------------
_resolve_existing_doc_target() {
    _red_ws="$1"; _red_base="$2"; _red_cand="$3"
    _red_norm="$(normalize_relative_path "$_red_base" "$_red_cand")" || return 1
    _red_ws_canon="$(cd -P -- "$_red_ws" 2>/dev/null && pwd -P)" || return 1
    if _wiki_assert_contained_file "$_red_ws" "${_red_ws}/${_red_norm}"; then
        printf '%s\n' "$_red_norm"
        return 0
    elif [ -d "${_red_ws}/${_red_norm}" ] && [ ! -L "${_red_ws}/${_red_norm}" ]; then
        _red_d_canon="$(cd -P -- "${_red_ws}/${_red_norm}" 2>/dev/null && pwd -P || true)"
        case "$_red_d_canon" in
            "${_red_ws_canon}"/?*)
                printf '%s\n' "$_red_norm"
                return 0
                ;;
        esac
    fi
    if _wiki_assert_contained_file "$_red_ws" "${_red_ws}/${_red_norm}.md"; then
        printf '%s.md\n' "$_red_norm"
        return 0
    elif _wiki_assert_contained_file "$_red_ws" "${_red_ws}/${_red_norm}/README.md"; then
        printf '%s/README.md\n' "$_red_norm"
        return 0
    fi
    return 1
}

# -----------------------------------------------------------------------------
# rewrite_markdown_links_in_summary
# Summary: Resolves and rewrites relative Markdown links, anchors, and wikilinks
#          inside an extracted documentation summary line so they point accurately
#          from the destination wiki shard back to the workspace target, or
#          strips them down to plain text if the target cannot be resolved
#          or if "strip" mode is selected.
# @param $1: raw_summary     - Unsanitized single-line summary string.
# @param $2: source_rel_path - Workspace-relative path to source file (e.g., "docs/guide.md").
# @param $3: workspace_root  - Absolute path to workspace root.
# @param $4: up_prefix       - Upward prefix from wiki directory to workspace root (e.g., "../../").
# @param $5: mode            - Link strategy: "rewrite" (default) or "strip"/"delete".
# @param $6: from_wiki       - "1" if input is already from a wiki shard, "0" otherwise.
# @returns: Rewritten or stripped summary string on stdout.
# @sideEffects: Verifies target file existence via [ -e ... ] against workspace root.
# -----------------------------------------------------------------------------
rewrite_markdown_links_in_summary() {
    _raw_sum="$1"
    _source_rel="$2"
    _ws_root="$3"
    _up_prefix="${4:-../../}"
    _mode="${5:-rewrite}"
    _from_wiki="${6:-0}"

    [ -n "$_raw_sum" ] || return 0

    case "$_source_rel" in
        */*) _source_dir="${_source_rel%/*}" ;;
        *)   _source_dir="" ;;
    esac

    _out=""

    _tokens="$(printf '%s\n' "$_raw_sum" | LC_ALL=C awk '
        BEGIN { RS = ""; FS = "\n" }
        function emit(type, a, b) {
            gsub(/\t/, " ", a)
            gsub(/\t/, " ", b)
            printf "%s\t%s\t%s\n", type, a, b
        }
        {
            str = $0
            while (match(str, /!\[[^][]+\]\([^()]+\)/)) {
                alt_txt = substr(str, RSTART + 2, RLENGTH - 2)
                sub(/\]\([^()]*\)$/, "", alt_txt)
                str = substr(str, 1, RSTART - 1) alt_txt substr(str, RSTART + RLENGTH)
            }
            rem = str
            while (rem != "") {
                p = index(rem, "[")
                if (p == 0) {
                    emit("T", rem, "")
                    break
                }
                is_img = 0
                if (p > 1 && substr(rem, p - 1, 1) == "!") {
                    before = substr(rem, 1, p - 2)
                    is_img = 1
                } else {
                    before = substr(rem, 1, p - 1)
                }
                if (before != "") {
                    emit("T", before, "")
                }
                rem = substr(rem, p)

                if (substr(rem, 1, 2) == "[[") {
                    p2 = index(rem, "]]")
                    if (p2 > 0) {
                        content = substr(rem, 3, p2 - 3)
                        p3 = index(content, "|")
                        if (p3 > 0) {
                            target = substr(content, 1, p3 - 1)
                            label = substr(content, p3 + 1)
                        } else {
                            target = content
                            label = content
                        }
                        emit("W", target, label)
                        rem = substr(rem, p2 + 2)
                        continue
                    }
                }

                p_close = index(substr(rem, 2), "]")
                if (p_close > 0 && substr(rem, 1 + p_close, 2) == "](") {
                    text = substr(rem, 2, p_close - 1)
                    if (index(text, "[") == 0) {
                        p3 = index(substr(rem, 1 + p_close + 2), ")")
                        if (p3 > 0) {
                            target = substr(rem, 1 + p_close + 2, p3 - 1)
                            if (is_img) {
                                emit("I", text, target)
                            } else {
                                emit("L", text, target)
                            }
                            rem = substr(rem, 1 + p_close + 2 + p3)
                            continue
                        }
                    }
                }

                if (is_img) {
                    emit("T", "![", "")
                } else {
                    emit("T", "[", "")
                }
                rem = substr(rem, 2)
            }
        }
    ')"

    _tab="$(printf '\t')"
    while IFS= read -r _tok_line; do
        [ -n "$_tok_line" ] || continue
        _type="${_tok_line%%"$_tab"*}"
        _tok_rest="${_tok_line#*"$_tab"}"
        _a="${_tok_rest%%"$_tab"*}"
        _b="${_tok_rest#*"$_tab"}"
        case "$_type" in
            T|I)
                _out="${_out}${_a}"
                ;;
            W)
                _w_target="$_a"
                _w_label="$_b"
                case "$_w_target" in
                    ''|*..*|/*|*\\*)
                        _out="${_out}${_w_label}"
                        ;;
                    *)
                        if [ "$_mode" = "strip" ] || [ "$_mode" = "delete" ] || [ "$_mode" = "unlink" ]; then
                            _out="${_out}${_w_label}"
                        elif [ -f "${_ws_root}/${RNEX_WIKI_REL_DIR:-.rnex/wiki}/${_w_target}.md" ]; then
                            _out="${_out}[[${_w_target}|${_w_label}]]"
                        elif _wiki_assert_contained_file "$_ws_root" "${_ws_root}/${_w_target}.md"; then
                            _out="${_out}[${_w_label}](${_up_prefix}${_w_target}.md)"
                        else
                            _out="${_out}${_w_label}"
                        fi
                        ;;
                esac
                ;;
            L)
                _text="$_a"
                _target="$_b"

                if [ -z "$_target" ]; then
                    _out="${_out}${_text}"
                    continue
                fi

                if [ "$_mode" = "strip" ] || [ "$_mode" = "delete" ] || [ "$_mode" = "unlink" ]; then
                    case "$_target" in
                        http://*|https://*|mailto:*|ftp://*|//*)
                            _out="${_out}[${_text}](${_target})"
                            ;;
                        *)
                            _out="${_out}${_text}"
                            ;;
                    esac
                    continue
                fi

                case "$_target" in
                    http://*|https://*|mailto:*|ftp://*|//*)
                        _out="${_out}[${_text}](${_target})"
                        ;;
                    \#*)
                        _out="${_out}[${_text}](${_up_prefix}${_source_rel}${_target})"
                        ;;
                    *)
                        _target_path="${_target%%[#?]*}"
                        _target_extra="${_target#"$_target_path"}"
                        _resolved=""

                        if [ "$_from_wiki" = "1" ]; then
                            case "$_target_path" in
                                "${_up_prefix}"*)
                                    _resolved="$(_resolve_existing_doc_target "$_ws_root" "" "${_target_path#"$_up_prefix"}" || true)"
                                    ;;
                            esac
                        fi

                        if [ -z "$_resolved" ]; then
                            _resolved="$(_resolve_existing_doc_target "$_ws_root" "$_source_dir" "$_target_path" || true)"
                        fi

                        if [ -z "$_resolved" ] && [ "$_from_wiki" != "1" ]; then
                            case "$_target_path" in
                                "${_up_prefix}"*)
                                    _resolved="$(_resolve_existing_doc_target "$_ws_root" "" "${_target_path#"$_up_prefix"}" || true)"
                                    ;;
                            esac
                        fi

                        if [ -n "$_resolved" ]; then
                            _out="${_out}[${_text}](${_up_prefix}${_resolved}${_target_extra})"
                        else
                            _out="${_out}${_text}"
                        fi
                        ;;
                esac
                ;;
        esac
    done <<EOF
$_tokens
EOF

    printf '%s\n' "$_out"
    return 0
}

# -----------------------------------------------------------------------------
# resolve_target_btree_shard_file
# Summary: Resolves the appropriate destination shard file for a document based
#          on the base shard ID, document title, and document path. If the base
#          shard has been split into sub-shards, matches the entry's composite
#          sort key against available range/prefix sub-shards.
# @param $1: shard_id - Base shard identifier (e.g. "repos-test-repo-packages").
# @param $2: title    - Document title string.
# @param $3: path     - Optional workspace-relative path tie-breaker.
# @returns: Absolute file path to target shard on stdout.
# @pure
# -----------------------------------------------------------------------------
resolve_target_btree_shard_file() {
    _s_id="$1"
    _doc_title="$2"
    _doc_path="${3:-}"
    _base_file="${RNEX_WIKI_ROOT}/${_s_id}.md"

    # Find existing sub-shard files whose canonical base shard ID equals $_s_id
    _cand_files=""
    for _f in "${RNEX_WIKI_ROOT}/${_s_id}-"*.md; do
        [ -f "$_f" ] || continue
        _f_sid="$(basename "$_f" .md)"
        _f_base="$(derive_base_id_for_shard "$_f_sid")"
        if [ "$_f_base" = "$_s_id" ]; then
            _cand_files="${_cand_files}${_f}
"
        fi
    done

    if [ -z "$_cand_files" ]; then
        printf '%s\n' "$_base_file"
        return 0
    fi

    printf '%s' "$_cand_files" | LC_ALL=C \
        _RTBS_SID="$_s_id" _RTBS_TITLE="$_doc_title" _RTBS_PATH="$_doc_path" _RTBS_DEF="$_base_file" \
        awk "
        ${RNEX_WIKI_AWK_LIB}
        BEGIN {
            sid = ENVIRON[\"_RTBS_SID\"]
            title = ENVIRON[\"_RTBS_TITLE\"]
            path = ENVIRON[\"_RTBS_PATH\"]
            def_file = ENVIRON[\"_RTBS_DEF\"]
            t = btree_sort_key(title, path)

            prefix = sid \"-\"
            matched_child = \"\"
            max_match_k = -1
        }
        {
            f = \$0
            if (f == \"\" || f == def_file) next
            sub_id = f
            sub(/^.*\//, \"\", sub_id)
            sub(/\.md\$/, \"\", sub_id)
            if (index(sub_id, prefix) != 1) next
            sub_suffix = substr(sub_id, length(prefix) + 1)

            if (!match(sub_suffix, /^[a-z]+-[a-z]+\$/) && !match(sub_suffix, /^[a-z]+\$/)) next

            if (match(sub_suffix, /^[a-z]+-[a-z]+\$/)) {
                dash_pos = index(sub_suffix, \"-\")
                s_part = substr(sub_suffix, 1, dash_pos - 1)
                e_part = substr(sub_suffix, dash_pos + 1)
                if (length(s_part) == length(e_part) && s_part <= e_part) {
                    K = length(s_part)
                    pfx = substr(t, 1, K)
                    while (length(pfx) < K) pfx = pfx \"a\"
                    if ((s_part == \"a\" && pfx < s_part) || (pfx >= s_part && (e_part == \"z\" || pfx <= e_part))) {
                        if (K > max_match_k) {
                            max_match_k = K
                            matched_child = f
                        }
                    }
                }
            } else if (match(sub_suffix, /^[a-z]+\$/)) {
                K = length(sub_suffix)
                pfx = substr(t, 1, K)
                while (length(pfx) < K) pfx = pfx \"a\"
                if (pfx == sub_suffix) {
                    if (K > max_match_k) {
                        max_match_k = K
                        matched_child = f
                    }
                }
            }
        }
        END {
            if (matched_child != \"\") {
                print matched_child
            } else {
                print def_file
            }
        }
    "
    return 0
}

# -----------------------------------------------------------------------------
# derive_base_id_for_shard
# Summary: Identifies the root base shard ID for any wiki shard file, shielding
#          sub-shards from premature truncation and ensuring accurate prefix
#          tracking across arbitrary B-Tree depth.
# @param $1: shard_id - Shard identifier (e.g. "repos-test-repo-packages-n-z").
# @returns: Base shard ID on stdout (e.g. "repos-test-repo-packages").
# @pure
# -----------------------------------------------------------------------------
derive_base_id_for_shard() {
    _sid="$1"
    _shard_path="${RNEX_WIKI_ROOT}/${_sid}.md"

    # 1. Trust validated embedded metadata header first so synthetic or renamed
    #    shards remain bound to their declared base shard (while rejecting forged
    #    cross-prefix headers).
    if [ -f "$_shard_path" ] && [ ! -L "$_shard_path" ]; then
        _meta_base="$(LC_ALL=C sed -n 's/^<!-- base: \(.*\) -->$/\1/p' "$_shard_path" 2>/dev/null | head -n 1)"
        if [ -n "$_meta_base" ] && _validate_wiki_base_id "$_meta_base"; then
            case "$_sid" in
                "$_meta_base"|"${_meta_base}-"*)
                    printf '%s\n' "$_meta_base"
                    return 0
                    ;;
            esac
        fi
    fi

    # 2. Check workspace directory structure (finding longest matching base)
    case "$_sid" in
        repo-nexus)
            printf 'repo-nexus\n'
            return 0
            ;;
        repo-nexus-*)
            _after_rn="${_sid#repo-nexus-}"
            _best_rn_base=""
            for _top_d in "${RNEX_WORKSPACE_ROOT}"/* "${RNEX_WORKSPACE_ROOT}"/.[!.]* "${RNEX_WORKSPACE_ROOT}"/..?*; do
                [ -d "$_top_d" ] || continue
                _top_bname="$(basename "$_top_d")"
                case "$_top_bname" in
                    .git|.rnex|"${RNEX_CFG_REPOS_DIR:-repos}") continue ;;
                esac
                _top_slug="$(normalize_slug_id "$_top_bname" 2>/dev/null)" || continue
                case "$_after_rn" in
                    "${_top_slug}"|"${_top_slug}-"*)
                        _cand_base="repo-nexus-${_top_slug}"
                        if [ "${#_cand_base}" -gt "${#_best_rn_base}" ]; then
                            _best_rn_base="$_cand_base"
                        fi
                        ;;
                esac
            done
            if [ -n "$_best_rn_base" ]; then
                printf '%s\n' "$_best_rn_base"
                return 0
            fi
            ;;
        repos-*)
            _after_rep="${_sid#repos-}"
            _rep_dir="${RNEX_CFG_REPOS_DIR:-repos}"
            _best_rep_base=""
            for _m_dir in "${RNEX_WORKSPACE_ROOT}/${_rep_dir}"/*; do
                [ -d "$_m_dir" ] || continue
                _m_slug="$(normalize_slug_id "$(basename "$_m_dir")" 2>/dev/null)" || continue
                case "$_after_rep" in
                    "${_m_slug}"|"${_m_slug}-"*)
                        _cand_base="repos-${_m_slug}"
                        if [ "${#_cand_base}" -gt "${#_best_rep_base}" ]; then
                            _best_rep_base="$_cand_base"
                        fi
                        for _sub_dir in "$_m_dir"/* "$_m_dir"/.[!.]* "$_m_dir"/..?*; do
                            [ -d "$_sub_dir" ] || continue
                            _sub_bname="$(basename "$_sub_dir")"
                            case "$_sub_bname" in
                                .git|.rnex) continue ;;
                            esac
                            _sub_slug="$(normalize_slug_id "$_sub_bname" 2>/dev/null)" || continue
                            case "$_after_rep" in
                                "${_m_slug}-${_sub_slug}"|"${_m_slug}-${_sub_slug}-"*)
                                    _cand_sub="repos-${_m_slug}-${_sub_slug}"
                                    if [ "${#_cand_sub}" -gt "${#_best_rep_base}" ]; then
                                        _best_rep_base="$_cand_sub"
                                    fi
                                    ;;
                            esac
                        done
                        ;;
                esac
            done
            if [ -n "$_best_rep_base" ]; then
                printf '%s\n' "$_best_rep_base"
                return 0
            fi
            ;;
    esac

    # 3. Fallback: strip valid equal-length alphabetical range suffix (e.g. -a-m, -pa-pm)
    _stripped="$(printf '%s\n' "$_sid" | LC_ALL=C awk '
        {
            s = $0
            if (match(s, /-[a-z]+-[a-z]+$/)) {
                sfx = substr(s, RSTART + 1)
                base = substr(s, 1, RSTART - 1)
                dash = index(sfx, "-")
                sp = substr(sfx, 1, dash - 1)
                ep = substr(sfx, dash + 1)
                if (length(sp) == length(ep) && sp <= ep && base != "repo" && base != "repos") {
                    print base
                    next
                }
            }
            print s
        }
    ')"
    _final_base="${_stripped:-$_sid}"
    _validate_wiki_base_id "$_final_base" || return 1
    printf '%s\n' "$_final_base"
    return 0
}

# -----------------------------------------------------------------------------
# split_oversized_btree_shards
# Summary: Recursively inspects all leaf shards in $RNEX_WIKI_ROOT (excluding
#          index.md and log.md) and subdivides any shard whose record count
#          exceeds RNEX_WIKI_BTREE_SHARD_MAX_ENTRIES into balanced sub-shards.
#          Appends audit entries ("created: ...", "deleted: ...") to log.md.
# @param $1: action_name - Context label for audit log ("ingest" or "lint").
# @returns: Total count of shards split on stdout.
# @sideEffects: Replaces oversized shard files with sub-shards and mutates log.md.
# -----------------------------------------------------------------------------
split_oversized_btree_shards() {
    _action="$1"
    _max_entries="${RNEX_WIKI_BTREE_SHARD_MAX_ENTRIES:-100}"
    _max_iterations=500
    _iteration=0
    _split_occurred=1
    _total_splits=0

    while [ "$_split_occurred" -eq 1 ] && [ "$_iteration" -lt "$_max_iterations" ]; do
        _split_occurred=0
        _iteration=$((_iteration + 1))

        for _shard_cand in "${RNEX_WIKI_ROOT}"/repo-nexus*.md "${RNEX_WIKI_ROOT}"/repos-*.md; do
            [ -f "$_shard_cand" ] || continue
            _s_bname="$(basename "$_shard_cand")"
            is_wiki_meta_file "$_s_bname" && continue

            _cnt="$(LC_ALL=C grep -c '^- \*\*' "$_shard_cand" 2>/dev/null || true)"
            [ -n "$_cnt" ] || _cnt=0
            if [ "$_cnt" -gt "$_max_entries" ]; then
                _s_id="$(basename "$_shard_cand" .md)"
                _base_id="$(derive_base_id_for_shard "$_s_id")"

                _split_tmp_dir="${RNEX_WORKSPACE_ROOT}/.rnex/tmp"
                _entries_all="$(_wiki_mktemp_in "$_split_tmp_dir" ".split_all")" || return 1
                LC_ALL=C grep '^- \*\*' "$_shard_cand" > "$_entries_all" 2>/dev/null || : > "$_entries_all"

                if [ ! -s "$_entries_all" ]; then
                    rm -f "$_entries_all"
                    continue
                fi

                _part1_tmp="$(_wiki_mktemp_in "$_split_tmp_dir" ".split_p1")" || { rm -f "$_entries_all"; return 1; }
                _part2_tmp="$(_wiki_mktemp_in "$_split_tmp_dir" ".split_p2")" || { rm -f "$_entries_all" "$_part1_tmp"; return 1; }

                _child_names="$(LC_ALL=C awk \
                    -v shard_id="$_s_id" \
                    -v base_id="$_base_id" \
                    -v part1_file="$_part1_tmp" \
                    -v part2_file="$_part2_tmp" "
                    ${RNEX_WIKI_AWK_LIB}
                    BEGIN {
                        alpha = \"abcdefghijklmnopqrstuvwxyz\"
                        lines_count = 0
                    }
                    {
                        lines_count++
                        lines[lines_count] = \$0
                        titles[lines_count] = get_title(\$0)
                        paths[lines_count] = get_path(\$0)
                    }
                    END {
                        if (lines_count == 0) exit 0

                        for (i = 1; i <= lines_count; i++) {
                            keys[i] = btree_sort_key(titles[i], (paths[i] != \"\" ? paths[i] : (\"item\" i)))
                        }

                        if (shard_id == base_id) {
                            suffix = \"\"
                        } else {
                            suffix = substr(shard_id, length(base_id) + 2)
                        }

                        if (suffix == \"\") {
                            S = \"a\"; E = \"z\"; K = 1
                        } else if (match(suffix, /^[a-z]+-[a-z]+\$/)) {
                            dash_pos = index(suffix, \"-\")
                            s_part = substr(suffix, 1, dash_pos - 1)
                            e_part = substr(suffix, dash_pos + 1)
                            if (length(s_part) == length(e_part)) {
                                S = s_part; E = e_part; K = length(s_part)
                            } else {
                                S = \"a\"; E = \"z\"; K = 1
                            }
                        } else if (match(suffix, /^[a-z]+\$/)) {
                            S = suffix; E = suffix; K = length(suffix)
                        } else {
                            S = \"a\"; E = \"z\"; K = 1
                        }

                        # Align K to the longest common prefix shared by S and E
                        # so cross-prefix ranges (e.g., am-bc) split at K = 1.
                        L = 1
                        while (L <= length(S) && L <= length(E) && substr(S, L, 1) == substr(E, L, 1)) L++
                        if (L <= length(S)) {
                            K = L
                        } else {
                            P = S
                            K = length(S) + 1
                            S = P \"a\"
                            E = P \"z\"
                        }

                        loop_limit = 0
                        while (loop_limit++ < 120) {
                            min_c = \"\"
                            max_c = \"\"
                            for (i = 1; i <= lines_count; i++) {
                                c = substr(keys[i], K, 1)
                                if (c < \"a\" || c > \"z\") c = \"a\"
                                if (min_c == \"\" || c < min_c) min_c = c
                                if (max_c == \"\" || c > max_c) max_c = c
                            }

                            if (min_c == max_c && min_c >= \"a\" && min_c <= \"z\") {
                                P = (K > 1) ? substr(S, 1, K - 1) : \"\"
                                S = P min_c
                                E = P min_c
                                K = K + 1
                                S = S \"a\"
                                E = E \"z\"
                                continue
                            }

                            if (S != E) {
                                P = (K > 1) ? substr(S, 1, K - 1) : \"\"
                                S_k = substr(S, 1, K)
                                E_k = substr(E, 1, K)
                                c_S = substr(S_k, K, 1)
                                c_E = substr(E_k, K, 1)
                                ord_S = index(alpha, c_S)
                                ord_E = index(alpha, c_E)
                                len = ord_E - ord_S + 1
                                if (len >= 2) {
                                    half = int(len / 2)
                                    mid = ord_S + half - 1
                                    c_M1 = substr(alpha, mid, 1)
                                    c_M2 = substr(alpha, mid + 1, 1)

                                    r1_s = S_k
                                    r1_e = P c_M1
                                    r2_s = P c_M2
                                    r2_e = E_k

                                    sfx1 = (r1_s == r1_e) ? r1_s : (r1_s \"-\" r1_e)
                                    sfx2 = (r2_s == r2_e) ? r2_s : (r2_s \"-\" r2_e)

                                    c1_name = base_id \"-\" sfx1
                                    c2_name = base_id \"-\" sfx2

                                    cnt1 = 0
                                    cnt2 = 0
                                    for (i = 1; i <= lines_count; i++) {
                                        pfx = substr(keys[i], 1, K)
                                        while (length(pfx) < K) pfx = pfx \"a\"
                                        if ((r1_s == (P \"a\") && pfx < r1_s) || (pfx <= r1_e)) {
                                            cnt1++
                                        } else {
                                            cnt2++
                                        }
                                    }

                                    if (cnt1 > 0 && cnt2 > 0) {
                                        for (i = 1; i <= lines_count; i++) {
                                            pfx = substr(keys[i], 1, K)
                                            while (length(pfx) < K) pfx = pfx \"a\"
                                            if ((r1_s == (P \"a\") && pfx < r1_s) || (pfx <= r1_e)) {
                                                print lines[i] >> part1_file
                                            } else {
                                                print lines[i] >> part2_file
                                            }
                                        }
                                        printf \"%s|%s\n\", c1_name, c2_name
                                        exit 0
                                    } else if (cnt1 == lines_count) {
                                        S = r1_s; E = r1_e
                                        continue
                                    } else if (cnt2 == lines_count) {
                                        S = r2_s; E = r2_e
                                        continue
                                    } else {
                                        break
                                    }
                                } else {
                                    S = S; E = S
                                }
                            }

                            if (S == E) {
                                P = S
                                K = K + 1
                                S = P \"a\"
                                E = P \"z\"
                                continue
                            }
                        }
                    }
                " "$_entries_all")"

                rm -f "$_entries_all"

                _c1_id="${_child_names%%|*}"
                _c2_id="${_child_names#*|}"

                if [ -z "$_c1_id" ] || [ -z "$_c2_id" ] || [ "$_c1_id" = "$_c2_id" ] || [ "$_c1_id" = "$_s_id" ] || [ "$_c2_id" = "$_s_id" ]; then
                    rm -f "$_part1_tmp" "$_part2_tmp"
                    continue
                fi

                _wrote_any=0

                if [ -n "$_c1_id" ] && [ -s "$_part1_tmp" ]; then
                    _c1_file="${RNEX_WIKI_ROOT}/${_c1_id}.md"
                    _c1_existed=0
                    [ -f "$_c1_file" ] && _c1_existed=1
                    write_btree_shard_entries "$_c1_file" "$_base_id" "$_part1_tmp" "1" || { rm -f "$_part1_tmp" "$_part2_tmp"; return 1; }
                    if [ "$_c1_existed" -eq 1 ]; then
                        append_wiki_log_entry "$_action" "updated: \`${_c1_id}.md\` (split sub-shard)" || { rm -f "$_part1_tmp" "$_part2_tmp"; return 1; }
                    else
                        append_wiki_log_entry "$_action" "created: \`${_c1_id}.md\` (split sub-shard)" || { rm -f "$_part1_tmp" "$_part2_tmp"; return 1; }
                    fi
                    _wrote_any=1
                fi

                if [ -n "$_c2_id" ] && [ -s "$_part2_tmp" ]; then
                    _c2_file="${RNEX_WIKI_ROOT}/${_c2_id}.md"
                    _c2_existed=0
                    [ -f "$_c2_file" ] && _c2_existed=1
                    write_btree_shard_entries "$_c2_file" "$_base_id" "$_part2_tmp" "1" || { rm -f "$_part1_tmp" "$_part2_tmp"; return 1; }
                    if [ "$_c2_existed" -eq 1 ]; then
                        append_wiki_log_entry "$_action" "updated: \`${_c2_id}.md\` (split sub-shard)" || { rm -f "$_part1_tmp" "$_part2_tmp"; return 1; }
                    else
                        append_wiki_log_entry "$_action" "created: \`${_c2_id}.md\` (split sub-shard)" || { rm -f "$_part1_tmp" "$_part2_tmp"; return 1; }
                    fi
                    _wrote_any=1
                fi

                rm -f "$_part1_tmp" "$_part2_tmp"
                if [ "$_wrote_any" -eq 1 ]; then
                    rm -f "$_shard_cand" || return 1
                    append_wiki_log_entry "$_action" "deleted: \`${_s_id}.md\` (split into sub-shards)" || return 1
                    _split_occurred=1
                    _total_splits=$((_total_splits + 1))
                fi
            fi
        done
    done

    printf '%s\n' "$_total_splits"
    return 0
}

# -----------------------------------------------------------------------------
# ingest_missing_sources_into_btree
# Summary: Reads missing workspace-relative source paths from $1, appends only
#          those missing entries into their respective .rnex/wiki/*.md shards,
#          maintains strict LC_ALL=C sort order, and updates .rnex/wiki/index.md.
# @param $1: missing_manifest_file - File containing missing workspace_rel_paths.
# @param $2: source_arg_label      - Optional CLI argument for log attribution.
# @returns: 0 on success.
# @sideEffects: Updates .rnex/wiki/*.md shards, index.md, and log.md.
# -----------------------------------------------------------------------------
ingest_missing_sources_into_btree() {
    _missing_file="$1"
    _arg_label="$2"
    mkdir -p "$RNEX_WIKI_ROOT" || return 1
    ensure_baseline_flat_shards || return 1

    if [ ! -s "$_missing_file" ] && [ -f "$RNEX_WIKI_INDEX_FILE" ]; then
        _pre_splits="$(split_oversized_btree_shards "ingest")" || return 1
        if [ -z "$_pre_splits" ] || [ "$_pre_splits" -eq 0 ]; then
            printf 'Wiki is up to date (0 missing sources to ingest in %s).\n' "$RNEX_WIKI_REL_DIR"
            return 0
        fi
        compile_root_index_router || return 1
        append_wiki_log_entry "ingest" "updated: \`index.md\` (recompiled root router table)" || return 1
        printf 'Ingested 0 missing source(s) into %s (rebalanced %s oversized shard(s)).\n' "$RNEX_WIKI_REL_DIR" "$_pre_splits"
        return 0
    fi

    _up_prefix="$(resolve_wiki_up_prefix)"
    _links_mode="${RNEX_WIKI_RELATIVE_LINKS:-rewrite}"

    _ingested_count=0

    if [ -s "$_missing_file" ]; then
        while IFS= read -r _rel_path <&3; do
            [ -n "$_rel_path" ] || continue

            # Build the canonical entry (skips silently if the file vanished).
            _entry_line="$(build_wiki_entry_line "$_rel_path" "$_up_prefix" "$_links_mode")" || continue

            # Route + merge into the destination shard (DRY shared upsert).
            _upsert_res="$(upsert_wiki_entry_line "$_entry_line")" || return 1
            _target_shard_id="${_upsert_res%%|*}"
            _shard_existed="${_upsert_res#*|}"

            _ingested_count=$((_ingested_count + 1))
            append_wiki_log_entry "ingest" "created: \`${_rel_path}\` (indexed into \`${_target_shard_id}.md\`)" || return 1
            if [ "$_shard_existed" -eq 0 ]; then
                append_wiki_log_entry "ingest" "created: \`${_target_shard_id}.md\` (new shard)" || return 1
            else
                append_wiki_log_entry "ingest" "updated: \`${_target_shard_id}.md\` (appended entry)" || return 1
            fi
        done 3< "$_missing_file"
    fi

    _splits_count="$(split_oversized_btree_shards "ingest")" || return 1

    if [ "$_ingested_count" -gt 0 ] || [ "${_splits_count:-0}" -gt 0 ] || [ ! -f "$RNEX_WIKI_INDEX_FILE" ]; then
        _idx_existed=0
        [ -f "$RNEX_WIKI_INDEX_FILE" ] && _idx_existed=1
        compile_root_index_router || return 1
        if [ "$_idx_existed" -eq 1 ]; then
            append_wiki_log_entry "ingest" "updated: \`index.md\` (recompiled root router table)" || return 1
        else
            append_wiki_log_entry "ingest" "created: \`index.md\` (root router table)" || return 1
        fi
    fi

    _target_desc="${_arg_label:-configured sources}"
    if [ "$_ingested_count" -gt 0 ]; then
        append_wiki_log_entry "ingest" "Ingested ${_ingested_count} missing source(s) from ${_target_desc} into ${RNEX_WIKI_REL_DIR}." || return 1
    fi
    printf 'Ingested %s missing source(s) into %s.\n' "$_ingested_count" "$RNEX_WIKI_REL_DIR"
    return 0
}

# -----------------------------------------------------------------------------
# consolidate_gapped_sub_shards
# Summary: Consolidates gapped sub-shards back into their base shard whenever
#          both a base shard file and one or more of its sub-shards exist
#          simultaneously, allowing split_oversized_btree_shards to rebalance
#          entries into gap-free B-Tree ranges.
# @param $1: action_name - Audit log context label ("ingest" or "lint").
# @returns: Number of sub-shards consolidated on stdout.
# @sideEffects: Merges sub-shard entries into base shard files, removes merged
#               sub-shards, and appends audit records to log.md. Invoke via
#               "$(...)" so working variables stay scoped to a subshell.
# -----------------------------------------------------------------------------
consolidate_gapped_sub_shards() {
    _cg_action="${1:-lint}"
    _cg_count=0

    for _cg_sub in "${RNEX_WIKI_ROOT}"/repo-nexus*.md "${RNEX_WIKI_ROOT}"/repos-*.md; do
        [ -f "$_cg_sub" ] || continue
        _cg_bname="$(basename "$_cg_sub")"
        is_wiki_meta_file "$_cg_bname" && continue
        _cg_sid="${_cg_bname%.md}"
        _cg_base="$(derive_base_id_for_shard "$_cg_sid")"
        [ "$_cg_sid" != "$_cg_base" ] || continue
        _cg_base_file="${RNEX_WIKI_ROOT}/${_cg_base}.md"
        if [ -f "$_cg_base_file" ]; then
            _cg_entries="$(_wiki_mktemp_in "${RNEX_WORKSPACE_ROOT}/.rnex/tmp" ".cg_ent")" || return 1
            LC_ALL=C grep '^- \*\*' "$_cg_sub" > "$_cg_entries" 2>/dev/null || : > "$_cg_entries"
            write_btree_shard_entries "$_cg_base_file" "$_cg_base" "$_cg_entries" "1" || { rm -f "$_cg_entries"; return 1; }
            rm -f "$_cg_entries"
            rm -f "$_cg_sub" || return 1
            _cg_count=$((_cg_count + 1))
            append_wiki_log_entry "$_cg_action" "deleted: \`${_cg_bname}\` (consolidated gapped sub-shard into \`${_cg_base}.md\`)" || return 1
        fi
    done

    printf '%s\n' "$_cg_count"
    return 0
}

# -----------------------------------------------------------------------------
# remove_wiki_entries_for_paths
# Summary: Removes all catalog entry lines (`- **...`) whose workspace-relative
#          path appears in $1 from every leaf shard in $RNEX_WIKI_ROOT. Preserves
#          shard headers so subsequent upserts into the same shard do not cause
#          spurious shard deletion/creation churn.
# @param $1: paths_file - File containing workspace-relative paths (one per line).
# @returns: 0 on success.
# @sideEffects: Rewrites any leaf shard that contained one or more target paths.
# -----------------------------------------------------------------------------
remove_wiki_entries_for_paths() {
    _rwe_paths_file="$1"
    [ -s "$_rwe_paths_file" ] || return 0

    for _rwe_shard in "${RNEX_WIKI_ROOT}"/repo-nexus*.md "${RNEX_WIKI_ROOT}"/repos-*.md; do
        [ -f "$_rwe_shard" ] || continue
        _rwe_bname="$(basename "$_rwe_shard")"
        is_wiki_meta_file "$_rwe_bname" && continue

        _rwe_tmp="$(_wiki_mktemp_in "$RNEX_WIKI_ROOT" ".rwe")" || return 1
        _rwe_removed="$(LC_ALL=C awk \
            -v targets_file="$_rwe_paths_file" \
            -v out_file="$_rwe_tmp" "
            ${RNEX_WIKI_AWK_LIB}
            BEGIN {
                while ((getline p < targets_file) > 0) {
                    gsub(/\r/, \"\", p)
                    if (p != \"\") drop[p] = 1
                }
                close(targets_file)
                removed = 0
            }
            /^- \*\*/ {
                rel = get_rel_path(\$0)
                if (rel != \"\" && (rel in drop)) {
                    removed++
                    next
                }
            }
            { print \$0 > out_file }
            END { print removed }
        " "$_rwe_shard")" || { rm -f "$_rwe_tmp"; return 1; }

        if [ -n "$_rwe_removed" ] && [ "$_rwe_removed" -gt 0 ]; then
            _wiki_atomic_write "$_rwe_shard" "$_rwe_tmp" 0644 || { rm -f "$_rwe_tmp"; return 1; }
        else
            rm -f "$_rwe_tmp"
        fi
    done

    return 0
}

# -----------------------------------------------------------------------------
# touch_base_shard_if_siblings_exist
# Summary: When a sub-shard becomes empty and is removed while sibling
#          sub-shards still exist for the same base shard, creates the empty
#          base shard header so consolidate_gapped_sub_shards merges siblings
#          into a gap-free B-Tree partition.
# @param $1: base_shard_id - Canonical base shard identifier.
# @returns: 0 on completion.
# @sideEffects: May create ${RNEX_WIKI_ROOT}/${base_shard_id}.md header file.
# -----------------------------------------------------------------------------
touch_base_shard_if_siblings_exist() {
    _tbs_base="$1"
    _validate_wiki_base_id "$_tbs_base" || return 1
    for _tbs_sib in "${RNEX_WIKI_ROOT}/${_tbs_base}-"*.md; do
        if [ -f "$_tbs_sib" ] && [ ! -L "$_tbs_sib" ]; then
            _tbs_base_file="${RNEX_WIKI_ROOT}/${_tbs_base}.md"
            _assert_wiki_target_safe "$_tbs_base_file" || return 1
            if [ ! -f "$_tbs_base_file" ]; then
                _tbs_tmp="$(_wiki_mktemp_in "$RNEX_WIKI_ROOT" ".tmp.tbs")" || return 1
                printf '# Wiki Index Shard: %s\n<!-- base: %s -->\n\n' \
                    "$_tbs_base" "$_tbs_base" > "$_tbs_tmp" || { rm -f "$_tbs_tmp"; return 1; }
                _wiki_atomic_write "$_tbs_base_file" "$_tbs_tmp" 0644 || { rm -f "$_tbs_tmp"; return 1; }
            fi
            break
        fi
    done
    return 0
}

# -----------------------------------------------------------------------------
# prune_empty_btree_shards
# Summary: Removes leaf shards that have zero remaining catalog entries after
#          entry removals or re-routing. If a deleted shard was a sub-shard and
#          sibling sub-shards still exist for the same base shard, touches the
#          base shard header so consolidate_gapped_sub_shards merges siblings
#          back into a gap-free B-Tree partition. Always preserves baseline
#          flat shards via ensure_baseline_flat_shards.
# @param $1: action_name - Audit log context label ("ingest" or "lint").
# @returns: Number of empty shards removed on stdout.
# @sideEffects: Deletes empty shard files and logs removals to log.md.
# -----------------------------------------------------------------------------
prune_empty_btree_shards() {
    _pes_action="${1:-ingest}"
    _pes_removed=0

    for _pes_shard in "${RNEX_WIKI_ROOT}"/repo-nexus*.md "${RNEX_WIKI_ROOT}"/repos-*.md; do
        [ -f "$_pes_shard" ] || continue
        _pes_bname="$(basename "$_pes_shard")"
        if is_wiki_meta_file "$_pes_bname" || [ "$_pes_bname" = "repo-nexus.md" ]; then
            continue
        fi

        _pes_cnt="$(LC_ALL=C grep -c '^- \*\*' "$_pes_shard" 2>/dev/null || true)"
        [ -n "$_pes_cnt" ] || _pes_cnt=0
        if [ "$_pes_cnt" -eq 0 ]; then
            _pes_sid="${_pes_bname%.md}"
            _pes_base="$(derive_base_id_for_shard "$_pes_sid")" || return 1
            rm -f "$_pes_shard" || return 1
            _pes_removed=$((_pes_removed + 1))
            append_wiki_log_entry "$_pes_action" "deleted: \`${_pes_bname}\` (empty shard pruned)" || return 1

            if [ "$_pes_sid" != "$_pes_base" ]; then
                touch_base_shard_if_siblings_exist "$_pes_base" || return 1
            fi
        fi
    done

    ensure_baseline_flat_shards || return 1
    printf '%s\n' "$_pes_removed"
    return 0
}

# -----------------------------------------------------------------------------
# force_reingest_sources_into_btree
# Summary: Implements `rnex plugin llm-wiki ingest --force` (-f). Rebuilds
#          catalog entries from authoritative workspace files for all candidate
#          paths in $1:
#            - Missing sources are inserted and logged as `created:`.
#            - Existing sources whose canonical entry line or target shard
#              differs from the current shard state are removed from all shards,
#              re-inserted into their resolved destination shard, and logged as
#              `updated:`.
#            - Existing sources that are already up to date in their canonical
#              shard are skipped with zero file or log mutations.
# @pattern Strategy (paired with ingest_missing_sources_into_btree)
# @param $1: candidates_manifest_file - File containing candidate workspace_rel_paths.
# @param $2: arg_label                - Optional CLI source argument label for logs.
# @returns: 0 on success.
# @sideEffects: Updates .rnex/wiki/*.md shards, index.md, and log.md when
#               additions or updates occur.
# -----------------------------------------------------------------------------
force_reingest_sources_into_btree() {
    _fr_cand_file="$1"
    _fr_arg_label="$2"
    mkdir -p "$RNEX_WIKI_ROOT" || return 1
    ensure_baseline_flat_shards || return 1

    _fr_up_prefix="$(resolve_wiki_up_prefix)"
    _fr_links_mode="${RNEX_WIKI_RELATIVE_LINKS:-rewrite}"

    # 1. Snapshot existing catalog entries across all leaf shards in a single
    #    pass: "<rel_path>\t<shard_id>\t<entry_line>".
    _fr_tmp_dir="${RNEX_WORKSPACE_ROOT}/.rnex/tmp"
    _fr_existing_map="$(_wiki_mktemp_in "$_fr_tmp_dir" ".force_exist")" || return 1
    : > "$_fr_existing_map"
    for _fr_shard in "${RNEX_WIKI_ROOT}"/repo-nexus*.md "${RNEX_WIKI_ROOT}"/repos-*.md; do
        [ -f "$_fr_shard" ] || continue
        _fr_bname="$(basename "$_fr_shard")"
        is_wiki_meta_file "$_fr_bname" && continue
        _fr_sid="${_fr_bname%.md}"
        LC_ALL=C awk -v sid="$_fr_sid" "
            ${RNEX_WIKI_AWK_LIB}
            /^- \*\*/ {
                rel = get_rel_path(\$0)
                if (rel != \"\") printf \"%s\t%s\t%s\n\", rel, sid, \$0
            }
        " "$_fr_shard" >> "$_fr_existing_map" || { rm -f "$_fr_existing_map"; return 1; }
    done

    _fr_remove_paths="$(_wiki_mktemp_in "$_fr_tmp_dir" ".force_rm")" || { rm -f "$_fr_existing_map"; return 1; }
    _fr_update_lines="$(_wiki_mktemp_in "$_fr_tmp_dir" ".force_upd")" || { rm -f "$_fr_existing_map" "$_fr_remove_paths"; return 1; }
    _fr_create_lines="$(_wiki_mktemp_in "$_fr_tmp_dir" ".force_new")" || { rm -f "$_fr_existing_map" "$_fr_remove_paths" "$_fr_update_lines"; return 1; }
    : > "$_fr_remove_paths"
    : > "$_fr_update_lines"
    : > "$_fr_create_lines"

    # 2. Classify each candidate path as created, updated, or unchanged.
    if [ -s "$_fr_cand_file" ]; then
        while IFS= read -r _fr_rel <&3; do
            [ -n "$_fr_rel" ] || continue
            _fr_new_line="$(build_wiki_entry_line "$_fr_rel" "$_fr_up_prefix" "$_fr_links_mode")" || continue

            _fr_base_id="$(derive_shard_id_for_workspace_path "$_fr_rel")"
            _fr_title="$(extract_entry_title "$_fr_new_line")"
            _fr_exp_shard_file="$(resolve_target_btree_shard_file "$_fr_base_id" "$_fr_title" "$_fr_rel")"
            _fr_exp_sid="$(basename "$_fr_exp_shard_file" .md)"

            # Check existing occurrences of $_fr_rel in $_fr_existing_map (ENVIRON avoids awk -v escape injection)
            _fr_status="$(LC_ALL=C \
                _FR_REL="$_fr_rel" _FR_EXP_SID="$_fr_exp_sid" _FR_NEW_LINE="$_fr_new_line" \
                awk -F '\t' '
                BEGIN {
                    rel = ENVIRON["_FR_REL"]
                    exp_sid = ENVIRON["_FR_EXP_SID"]
                    new_line = ENVIRON["_FR_NEW_LINE"]
                    count = 0; exact = 0
                }
                $1 == rel {
                    count++
                    line = substr($0, length($1) + length($2) + 3)
                    if ($2 == exp_sid && line == new_line) exact = 1
                }
                END {
                    if (count == 0) print "create"
                    else if (count == 1 && exact == 1) print "unchanged"
                    else print "update"
                }
            ' "$_fr_existing_map")"

            case "$_fr_status" in
                create)
                    printf '%s\t%s\n' "$_fr_rel" "$_fr_new_line" >> "$_fr_create_lines"
                    ;;
                update)
                    printf '%s\n' "$_fr_rel" >> "$_fr_remove_paths"
                    printf '%s\t%s\n' "$_fr_rel" "$_fr_new_line" >> "$_fr_update_lines"
                    ;;
            esac
        done 3< "$_fr_cand_file"
    fi
    rm -f "$_fr_existing_map"

    _fr_created_count=0
    _fr_updated_count=0

    # 3. Remove outdated entry lines across all shards before re-inserting,
    #    because a title change can route the entry to a different sub-shard.
    if [ -s "$_fr_remove_paths" ]; then
        remove_wiki_entries_for_paths "$_fr_remove_paths" || { rm -f "$_fr_remove_paths" "$_fr_create_lines" "$_fr_update_lines"; return 1; }
    fi
    rm -f "$_fr_remove_paths"

    # 4. Insert newly created entries.
    if [ -s "$_fr_create_lines" ]; then
        _fr_loop_err=0
        while IFS="$(printf '\t')" read -r _fr_c_rel _fr_c_line <&3; do
            [ -n "$_fr_c_rel" ] || continue
            _fr_up_res="$(upsert_wiki_entry_line "$_fr_c_line")" || { _fr_loop_err=1; break; }
            _fr_t_sid="${_fr_up_res%%|*}"
            _fr_t_existed="${_fr_up_res#*|}"
            _fr_created_count=$((_fr_created_count + 1))
            append_wiki_log_entry "ingest" "created: \`${_fr_c_rel}\` (indexed into \`${_fr_t_sid}.md\`)" || { _fr_loop_err=1; break; }
            if [ "$_fr_t_existed" -eq 0 ]; then
                append_wiki_log_entry "ingest" "created: \`${_fr_t_sid}.md\` (new shard)" || { _fr_loop_err=1; break; }
            else
                append_wiki_log_entry "ingest" "updated: \`${_fr_t_sid}.md\` (appended entry)" || { _fr_loop_err=1; break; }
            fi
        done 3< "$_fr_create_lines"
        if [ "$_fr_loop_err" -ne 0 ]; then
            rm -f "$_fr_create_lines" "$_fr_update_lines"
            return 1
        fi
    fi
    rm -f "$_fr_create_lines"

    # 5. Re-insert updated entries into their canonical shards.
    if [ -s "$_fr_update_lines" ]; then
        _fr_loop_err=0
        while IFS="$(printf '\t')" read -r _fr_u_rel _fr_u_line <&3; do
            [ -n "$_fr_u_rel" ] || continue
            _fr_up_res="$(upsert_wiki_entry_line "$_fr_u_line")" || { _fr_loop_err=1; break; }
            _fr_t_sid="${_fr_up_res%%|*}"
            _fr_t_existed="${_fr_up_res#*|}"
            _fr_updated_count=$((_fr_updated_count + 1))
            append_wiki_log_entry "ingest" "updated: \`${_fr_u_rel}\` (re-indexed into \`${_fr_t_sid}.md\`)" || { _fr_loop_err=1; break; }
            if [ "$_fr_t_existed" -eq 0 ]; then
                append_wiki_log_entry "ingest" "created: \`${_fr_t_sid}.md\` (new shard)" || { _fr_loop_err=1; break; }
            else
                append_wiki_log_entry "ingest" "updated: \`${_fr_t_sid}.md\` (updated entry)" || { _fr_loop_err=1; break; }
            fi
        done 3< "$_fr_update_lines"
        if [ "$_fr_loop_err" -ne 0 ]; then
            rm -f "$_fr_update_lines"
            return 1
        fi
    fi
    rm -f "$_fr_update_lines"

    # 6. Prune empty shards, consolidate gapped sub-shards, and split oversized shards.
    _fr_pruned=0
    _fr_consolidated=0
    if [ "$_fr_updated_count" -gt 0 ]; then
        _fr_pruned="$(prune_empty_btree_shards "ingest")" || return 1
        _fr_consolidated="$(consolidate_gapped_sub_shards "ingest")" || return 1
    fi
    _fr_splits="$(split_oversized_btree_shards "ingest")" || return 1

    _fr_total_changes=$((_fr_created_count + _fr_updated_count))

    # 7. Fast exit when nothing changed and index.md is already in place.
    if [ "$_fr_total_changes" -eq 0 ] && [ "${_fr_pruned:-0}" -eq 0 ] && [ "${_fr_consolidated:-0}" -eq 0 ] && [ "${_fr_splits:-0}" -eq 0 ] && [ -f "$RNEX_WIKI_INDEX_FILE" ]; then
        printf 'Wiki is up to date (0 sources changed in %s).\n' "$RNEX_WIKI_REL_DIR"
        return 0
    fi

    # 8. Recompile root router index.md and record summary log entry.
    _fr_idx_existed=0
    [ -f "$RNEX_WIKI_INDEX_FILE" ] && _fr_idx_existed=1
    compile_root_index_router || return 1
    if [ "$_fr_idx_existed" -eq 1 ]; then
        append_wiki_log_entry "ingest" "updated: \`index.md\` (recompiled root router table)" || return 1
    else
        append_wiki_log_entry "ingest" "created: \`index.md\` (root router table)" || return 1
    fi

    _fr_target_desc="${_fr_arg_label:-configured sources}"
    if [ "$_fr_total_changes" -gt 0 ]; then
        append_wiki_log_entry "ingest" "Force-ingested ${_fr_total_changes} source(s) (${_fr_created_count} created, ${_fr_updated_count} updated) from ${_fr_target_desc} into ${RNEX_WIKI_REL_DIR}." || return 1
    fi
    printf 'Ingested %s source(s) (%s created, %s updated) into %s.\n' \
        "$_fr_total_changes" "$_fr_created_count" "$_fr_updated_count" "$RNEX_WIKI_REL_DIR"
    return 0
}
