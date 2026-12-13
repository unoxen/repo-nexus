#!/bin/sh
# shellcheck shell=sh
# shellcheck disable=SC2016
# =============================================================================
# File: plugins/llm-wiki/lib/utils.sh
# Architectural Layer: Pure General Utilities (utils/ — Zero Domain Dependencies)
# Single Responsibility: Provide stateless, deterministic, dependency-free
# string, slug, path normalization, globstar matching, relative link prefix
# calculation, markdown sanitization, catalog entry parsing, shared AWK
# functions, ISO-8601 UTC date retrieval, and atomic file sorting.
#
# Design Patterns & Principles:
#   - Single Responsibility Principle (SRP): Each utility function addresses
#     one atomic data transformation or string manipulation task.
#   - Don't Repeat Yourself (DRY): Exports RNEX_WIKI_AWK_LIB containing shared
#     AWK functions reused across B-Tree routing, shard splitting, and linting.
#   - Functional Purity: All utilities are strictly pure and side-effect free,
#     except for get_iso_utc_date (reads system clock) and atomic_sort_unique_file
#     (atomic filesystem sort operation).
#   - Zero Domain Dependencies: Operates in complete isolation without reading
#     global configuration files or mutating workspace state.
#
# Standards: Pure POSIX Shell (/bin/sh), OWASP ASVS A03 Input Sanitization.
# =============================================================================

# Guard against redundant multiple inclusion in subshells or helper chains
if [ "${RNEX_LLM_WIKI_UTILS_SH_SOURCED:-0}" = "1" ]; then
    # shellcheck disable=SC2317
    return 0 2>/dev/null || exit 0
fi
RNEX_LLM_WIKI_UTILS_SH_SOURCED=1

# -----------------------------------------------------------------------------
# Shared AWK Library Contract (RNEX_WIKI_AWK_LIB)
# Summary: Reusable POSIX AWK function definitions for B-Tree key normalization,
#          catalog entry title/path extraction, slug normalization, and base
#          shard derivation. Injected into AWK invocations to prevent duplication.
# -----------------------------------------------------------------------------
# shellcheck disable=SC2089
RNEX_WIKI_AWK_LIB='
function clean_alpha_key(str,   res, i, c, d) {
    res = ""
    for (i = 1; i <= length(str); i++) {
        c = substr(str, i, 1)
        if (c >= "a" && c <= "z") {
            res = res c
        } else if (c >= "A" && c <= "Z") {
            res = res tolower(c)
        } else if (c >= "0" && c <= "9") {
            d = c + 0
            if (d == 0) res = res "zero"
            else if (d == 1) res = res "one"
            else if (d == 2) res = res "two"
            else if (d == 3) res = res "three"
            else if (d == 4) res = res "four"
            else if (d == 5) res = res "five"
            else if (d == 6) res = res "six"
            else if (d == 7) res = res "seven"
            else if (d == 8) res = res "eight"
            else if (d == 9) res = res "nine"
        }
    }
    return res
}
function get_title(line,   m) {
    if (match(line, /^- \*\*\[[^]]+\]/)) {
        m = substr(line, 6)
        sub(/\].*$/, "", m)
        return m
    } else if (match(line, /^- \*\*[^*]+\*\*/)) {
        m = substr(line, 5)
        sub(/\*\*.*$/, "", m)
        return m
    }
    return ""
}
function get_rel_path(line,   m) {
    if (match(line, /\*\* \(`[^`]+`\)/)) {
        m = substr(line, RSTART + 5, RLENGTH - 7)
        return m
    } else if (match(line, /\(`[^`]+`\)/)) {
        m = substr(line, RSTART + 2, RLENGTH - 4)
        return m
    }
    return ""
}
function get_path(line,   m) {
    m = get_rel_path(line)
    if (m != "") return m
    if (match(line, /\]\([^)]+\)/)) {
        m = substr(line, RSTART + 2, RLENGTH - 3)
        return m
    }
    return ""
}
function normalize_slug(s,   r) {
    r = tolower(s)
    gsub(/[^a-z0-9._-]+/, "-", r)
    gsub(/--+/, "-", r)
    gsub(/^-+|-+$/, "", r)
    return (r != "") ? r : "unknown"
}
function expected_base_shard(rel_path, rdir,   rest, n, parts) {
    if (rel_path == "") return ""
    sub(/\/$/, "", rdir)
    if (index(rel_path, rdir "/") == 1) {
        rest = substr(rel_path, length(rdir) + 2)
        n = split(rest, parts, "/")
        if (n >= 3) {
            return "repos-" normalize_slug(parts[1]) "-" normalize_slug(parts[2])
        } else {
            return "repos-" normalize_slug(parts[1])
        }
    } else if (index(rel_path, "/") > 0) {
        n = split(rel_path, parts, "/")
        return "repo-nexus-" normalize_slug(parts[1])
    } else {
        return "repo-nexus"
    }
}
function is_utf8_cont(b) {
    return (b >= "\200" && b <= "\277")
}
function sanitize_utf8(str,   out, i, n, b1, b2, b3, b4) {
    out = ""
    n = length(str)
    i = 1
    while (i <= n) {
        b1 = substr(str, i, 1)
        if (b1 < "\200") {
            out = out b1
            i++
        } else if (b1 >= "\302" && b1 <= "\337" && (i + 1) <= n) {
            b2 = substr(str, i + 1, 1)
            if (is_utf8_cont(b2)) {
                out = out b1 b2
                i += 2
            } else {
                i++
            }
        } else if (b1 >= "\340" && b1 <= "\357" && (i + 2) <= n) {
            b2 = substr(str, i + 1, 1)
            b3 = substr(str, i + 2, 1)
            if (is_utf8_cont(b2) && is_utf8_cont(b3)) {
                out = out b1 b2 b3
                i += 3
            } else {
                i++
            }
        } else if (b1 >= "\360" && b1 <= "\364" && (i + 3) <= n) {
            b2 = substr(str, i + 1, 1)
            b3 = substr(str, i + 2, 1)
            b4 = substr(str, i + 3, 1)
            if (is_utf8_cont(b2) && is_utf8_cont(b3) && is_utf8_cont(b4)) {
                out = out b1 b2 b3 b4
                i += 4
            } else {
                i++
            }
        } else {
            i++
        }
    }
    return out
}
'
# shellcheck disable=SC2090
export RNEX_WIKI_AWK_LIB

# -----------------------------------------------------------------------------
# get_iso_utc_date
# Summary: Returns the current UTC date formatted strictly in ISO-8601
#          representation (YYYY-MM-DD).
# @returns: 10-character ISO-8601 date string on stdout.
# @pure (Deterministic with respect to system clock at invocation time)
# -----------------------------------------------------------------------------
get_iso_utc_date() {
    date -u +"%Y-%m-%d"
}

# -----------------------------------------------------------------------------
# normalize_slug_id
# Summary: Converts an arbitrary string or file stem into a canonical lowercase
#          alphanumeric slug (a-z, 0-9, period, underscore, hyphen) suitable for
#          deterministic B-Tree shard file names or entry keys.
# @param $1: raw_identifier - Input title, filename, or token string.
# @returns: Canonical slug on stdout; returns 1 if resulting slug is empty.
# @pure
# -----------------------------------------------------------------------------
normalize_slug_id() {
    _slug="$(printf '%s' "$1" \
        | LC_ALL=C tr '[:upper:]' '[:lower:]' \
        | LC_ALL=C sed 's/[^a-z0-9._-]/-/g; s/--*/-/g; s/^-//; s/-$//')"
    if [ -z "$_slug" ]; then
        return 1
    fi
    printf '%s\n' "$_slug"
    return 0
}

# -----------------------------------------------------------------------------
# normalize_workspace_rel_path
# Summary: Normalizes an absolute or relative path to a safe, canonical
#          workspace-relative file path by stripping leading "./", redundant
#          slashes, and Windows CR characters.
#          Rejects path traversal ("..") and absolute paths outside the root.
# @param $1: workspace_root - Absolute workspace root path.
# @param $2: target_path    - Absolute or workspace-relative file path.
# @returns: Clean workspace-relative path on stdout, or 1 if outside root or invalid.
# @throws: Returns 1 on invalid path traversal or out-of-boundary access (OWASP A03).
# @pure
# -----------------------------------------------------------------------------
normalize_workspace_rel_path() {
    _ws_root="${1%/}"
    _raw_path="$(printf '%s' "$2" | LC_ALL=C tr -d '\r')"

    case "$_raw_path" in
        "${_ws_root}/"*)
            _rel="${_raw_path#"${_ws_root}/"}"
            ;;
        /*)
            # Absolute path outside workspace root is rejected (OWASP A03)
            return 1
            ;;
        *)
            _rel="$_raw_path"
            ;;
    esac

    # Strip leading "./", collapse redundant slashes, and strip trailing slash
    _rel="$(printf '%s' "$_rel" | LC_ALL=C sed 's#^\./##; s#///*#/#g; s#/$##')"
    case "$_rel" in
        ''|*..*|/*)
            return 1
            ;;
    esac
    printf '%s\n' "$_rel"
    return 0
}

# -----------------------------------------------------------------------------
# match_globstar_path
# Summary: Evaluates whether a workspace-relative candidate path matches a
#          POSIX glob or recursive globstar (**) pattern (including leading
#          "**/...", trailing ".../**", and multi-globstar ".../**/.../**").
# @param $1: candidate_path - Workspace-relative file path.
# @param $2: target_pattern - Glob or globstar pattern (e.g., "repos/**/README.md").
# @param $3: workspace_root - Optional workspace root prefix to strip.
# @returns: 0 if the candidate path matches the pattern; 1 otherwise.
# @pure
# -----------------------------------------------------------------------------
match_globstar_path() {
    _candidate_path="$1"
    _target_pat="$2"
    _ws_prefix="${3:-}"

    case "$_target_pat" in
        *[\"\'\	\ ]*)
            _target_pat="$(printf '%s' "$_target_pat" | LC_ALL=C tr -d '"'\''' | LC_ALL=C sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')"
            ;;
    esac

    while [ "${_candidate_path#./}" != "$_candidate_path" ]; do _candidate_path="${_candidate_path#./}"; done
    while [ "${_target_pat#./}" != "$_target_pat" ]; do _target_pat="${_target_pat#./}"; done
    _target_pat="${_target_pat%/}"

    if [ -n "$_ws_prefix" ]; then
        _candidate_path="${_candidate_path#"${_ws_prefix%/}/"}"
    fi

    if [ "$_candidate_path" = "$_target_pat" ] || [ "$_target_pat" = "**" ]; then
        return 0
    fi

    LC_ALL=C _MGP_CAND="$_candidate_path" _MGP_PAT="$_target_pat" awk '
        BEGIN {
            cand = ENVIRON["_MGP_CAND"]
            pat = ENVIRON["_MGP_PAT"]
            n = length(pat)
            re = "^"
            i = 1
            while (i <= n) {
                c = substr(pat, i, 1)
                if (c == "*" && substr(pat, i + 1, 1) == "*") {
                    if (substr(pat, i + 2, 1) == "/") {
                        re = re "(.*/)?"
                        i += 3
                    } else {
                        re = re ".*"
                        i += 2
                    }
                } else if (c == "*") {
                    re = re "[^/]*"
                    i++
                } else if (c == "?") {
                    re = re "[^/]"
                    i++
                } else if (c == "[") {
                    j = i + 1
                    cls_neg = ""
                    if (j <= n && (substr(pat, j, 1) == "!" || substr(pat, j, 1) == "^")) {
                        cls_neg = "^"
                        j++
                    }
                    cls_start = j
                    if (j <= n && substr(pat, j, 1) == "]") {
                        j++
                    }
                    while (j <= n && substr(pat, j, 1) != "]") j++
                    if (j <= n) {
                        re = re "[" cls_neg substr(pat, cls_start, j - cls_start) "]"
                        i = j + 1
                    } else {
                        re = re "\\["
                        i++
                    }
                } else if (index(".+^$(){}|\\", c) > 0) {
                    re = re "\\" c
                    i++
                } else {
                    re = re c
                    i++
                }
            }
            re = re "$"
            exit (cand ~ re) ? 0 : 1
        }
    '
}

# -----------------------------------------------------------------------------
# compute_upward_rel_prefix
# Summary: Computes the upward relative traversal prefix ("../") needed to reach
#          the workspace root from a given workspace-relative directory
#          (e.g., ".rnex/wiki" -> "../../", "wiki" -> "../", "docs/wiki" -> "../../").
# @param $1: wiki_rel_dir - Clean workspace-relative directory path.
# @returns: Upward relative path prefix ending with "/" on stdout.
# @pure
# -----------------------------------------------------------------------------
compute_upward_rel_prefix() {
    _clean_dir="$(printf '%s' "$1" | LC_ALL=C sed 's#^\./##; s#/$##')"
    if [ -z "$_clean_dir" ] || [ "$_clean_dir" = "." ]; then
        return 0
    fi
    printf '%s' "$_clean_dir" | LC_ALL=C awk -F'/' '{
        prefix = ""
        for (i = 1; i <= NF; i++) {
            if ($i != "" && $i != ".") {
                prefix = prefix "../"
            }
        }
        print prefix
    }'
}

# -----------------------------------------------------------------------------
# extract_entry_rel_path
# Summary: Extracts the backtick-enclosed workspace-relative source path from a
#          formatted B-Tree shard catalog entry line.
# @param $1: entry_line - Catalog entry line (`- **[Title](link)** (\`path\`) — ...`).
# @returns: Workspace-relative path string on stdout.
# @pure
# -----------------------------------------------------------------------------
extract_entry_rel_path() {
    printf '%s\n' "$1" | LC_ALL=C awk 'match($0, /\*\* \(`[^`]+`\)/) { print substr($0, RSTART + 5, RLENGTH - 7) }'
}

# -----------------------------------------------------------------------------
# extract_entry_title
# Summary: Extracts the document title from a formatted B-Tree shard catalog
#          entry line, falling back to "untitled" if absent.
# @param $1: entry_line - Catalog entry line (`- **[Title](link)** (\`path\`) — ...`).
# @returns: Extracted title string on stdout.
# @pure
# -----------------------------------------------------------------------------
extract_entry_title() {
    _t="$(printf '%s\n' "$1" | LC_ALL=C sed -n 's/^- \*\*\[\([^]]*\)\].*/\1/p')"
    [ -n "$_t" ] || _t="$(printf '%s\n' "$1" | LC_ALL=C sed -n 's/^- \*\*\([^*]*\)\*\*.*/\1/p')"
    [ -n "$_t" ] || _t="untitled"
    printf '%s\n' "$_t"
}

# -----------------------------------------------------------------------------
# strip_markdown_links
# Summary: Strips Markdown link syntax ([text](target)), image syntax
#          (![alt](target)), and wikilink syntax ([[target|text]] / [[target]])
#          from input text, retaining inner anchor, alt, or label text.
#          Leaves non-link bracketed text untouched.
# @param $1: raw_text - Input string containing Markdown links or text.
# @returns: Plain text with links stripped on stdout.
# @pure
# -----------------------------------------------------------------------------
strip_markdown_links() {
    _raw_str="$1"
    [ -n "$_raw_str" ] || return 0
    printf '%s\n' "$_raw_str" | LC_ALL=C awk '
        function strip_links(str,   out, rem, p, p2, p3, text, is_img, p_close) {
            # First strip markdown image tags ![alt](target) to alt text so nested badges [![alt](img)](url) become [alt](url)
            while (match(str, /!\[[^][]+\]\([^()]+\)/)) {
                text = substr(str, RSTART + 2, RLENGTH - 2)
                sub(/\]\([^()]*\)$/, "", text)
                str = substr(str, 1, RSTART - 1) text substr(str, RSTART + RLENGTH)
            }
            out = ""
            rem = str
            while (rem != "") {
                p = index(rem, "[")
                if (p == 0) {
                    out = out rem
                    break
                }
                is_img = 0
                if (p > 1 && substr(rem, p - 1, 1) == "!") {
                    out = out substr(rem, 1, p - 2)
                    is_img = 1
                } else {
                    out = out substr(rem, 1, p - 1)
                }
                rem = substr(rem, p)

                # Check for wikilink format [[target|label]] or [[target]]
                if (substr(rem, 1, 2) == "[[") {
                    p2 = index(rem, "]]")
                    if (p2 > 0) {
                        text = substr(rem, 3, p2 - 3)
                        p3 = index(text, "|")
                        if (p3 > 0) {
                            text = substr(text, p3 + 1)
                        }
                        out = out text
                        rem = substr(rem, p2 + 2)
                        continue
                    }
                }

                # Check for standard markdown link [text](target) where first ] is immediately followed by (
                p_close = index(substr(rem, 2), "]")
                if (p_close > 0 && substr(rem, 1 + p_close, 2) == "](") {
                    text = substr(rem, 2, p_close - 1)
                    if (index(text, "[") == 0) {
                        p3 = index(substr(rem, 1 + p_close + 2), ")")
                        if (p3 > 0) {
                            out = out text
                            rem = substr(rem, 1 + p_close + 2 + p3)
                            continue
                        }
                    }
                }

                # Standalone bracket not forming a valid link; preserve verbatim
                if (is_img) {
                    out = out "!["
                } else {
                    out = out "["
                }
                rem = substr(rem, 2)
            }
            return out
        }
        {
            print strip_links($0)
        }
    '
}

# -----------------------------------------------------------------------------
# normalize_relative_path
# Summary: Normalizes a relative path target against a base directory into
#          a clean workspace-relative path without filesystem operations.
#          Resolves "." and ".." segments and rejects path traversal above root.
# @param $1: base_dir    - Base directory relative to workspace root (e.g., "docs").
# @param $2: target_path - Target path (e.g., "../api/index.md", "./setup.md").
# @returns: Clean workspace-relative path on stdout, or returns 1 on traversal error.
# @pure
# -----------------------------------------------------------------------------
normalize_relative_path() {
    _base_dir="$1"
    _target_path="$2"
    _res="$(LC_ALL=C _NRP_BASE="$_base_dir" _NRP_TARGET="$_target_path" awk '
        BEGIN {
            base_dir = ENVIRON["_NRP_BASE"]
            target = ENVIRON["_NRP_TARGET"]
            if (substr(target, 1, 1) == "/") {
                combined = substr(target, 2)
            } else if (base_dir != "" && base_dir != ".") {
                combined = base_dir "/" target
            } else {
                combined = target
            }
            gsub(/\/+/, "/", combined)
            sub(/^\//, "", combined)
            sub(/\/$/, "", combined)

            n = split(combined, parts, "/")
            top = 0
            for (i = 1; i <= n; i++) {
                seg = parts[i]
                if (seg == "" || seg == ".") {
                    continue
                } else if (seg == "..") {
                    if (top > 0) {
                        top--
                    } else {
                        exit 1
                    }
                } else {
                    stack[++top] = seg
                }
            }
            res = ""
            for (i = 1; i <= top; i++) {
                res = (i == 1) ? stack[i] : res "/" stack[i]
            }
            print res
        }
    ' 2>/dev/null)" || return 1
    [ -n "$_res" ] || return 1
    printf '%s\n' "$_res"
    return 0
}

# -----------------------------------------------------------------------------
# sanitize_markdown_summary
# Summary: Sanitizes a single-line summary string by stripping control chars,
#          tabs, pipes, and newlines that could corrupt Markdown table or list
#          formatting. Collapses consecutive whitespace and truncates to the
#          configured maximum character length (default: 100) without slicing
#          through unclosed Markdown links or brackets.
# @param $1: raw_text - Input summary string.
# @param $2: max_len  - Optional maximum character length (positive integer, default: 100).
# @returns: Sanitized summary truncated to at most max_len characters on stdout.
# @pure
# -----------------------------------------------------------------------------
sanitize_markdown_summary() {
    [ -n "$1" ] || return 0
    _sms_max="${2:-100}"
    case "$_sms_max" in
        ''|*[!0-9]*|0) _sms_max=100 ;;
    esac
    printf '%s\n' "$1" \
        | LC_ALL=C tr '\t\r\n|' '    ' \
        | LC_ALL=C sed 's/  */ /g; s/^ //; s/ $//' \
        | LC_ALL=C awk -v max_len="$_sms_max" "
            ${RNEX_WIKI_AWK_LIB}
            function safe_truncate(s, m_len,   sub_s, i, ch, p, p_bra, p_open, anchor, pfx_end) {
                s = sanitize_utf8(s)
                if (length(s) <= m_len) return s
                sub_s = sanitize_utf8(substr(s, 1, m_len))
                p = 0
                for (i = length(sub_s); i >= 1; i--) {
                    ch = substr(sub_s, i, 1)
                    if (ch == \"]\") break
                    if (ch == \"[\") { p = i; break }
                }
                if (p > 0) {
                    if (p > 1 && substr(sub_s, p - 1, 1) == \"[\") p--
                    if (p > 1 && substr(sub_s, p - 1, 1) == \"!\") p--
                    if (p > 1) {
                        sub_s = substr(sub_s, 1, p - 1)
                    } else {
                        sub(/^!?\[\[?/, \"\", sub_s)
                    }
                } else {
                    p_bra = 0
                    for (i = length(sub_s); i >= 1; i--) {
                        if (substr(sub_s, i, 1) == \")\") break
                        if (substr(sub_s, i, 2) == \"](\") { p_bra = i; break }
                    }
                    if (p_bra > 0) {
                        p_open = 0
                        for (i = p_bra; i >= 1; i--) {
                            if (substr(sub_s, i, 1) == \"[\") { p_open = i; break }
                        }
                        if (p_open > 0) {
                            anchor = substr(sub_s, p_open + 1, p_bra - p_open - 1)
                            pfx_end = p_open - 1
                            if (pfx_end >= 1 && substr(sub_s, pfx_end, 1) == \"!\") pfx_end--
                            if (pfx_end >= 1) {
                                sub_s = substr(sub_s, 1, pfx_end)
                            } else {
                                sub_s = anchor
                            }
                        }
                    }
                }
                sub(/[[:space:]]+\$/, \"\", sub_s)
                return sub_s
            }
            {
                print safe_truncate(\$0, max_len + 0)
            }
        "
}

# -----------------------------------------------------------------------------
# sanitize_single_line_text
# Summary: Strips tabs, carriage returns, and newlines from a string and collapses
#          consecutive whitespace into a single space, trimming leading/trailing edges.
# @param $1: raw_text - Unsanitized input text.
# @returns: Single-line, whitespace-collapsed string on stdout.
# @pure
# -----------------------------------------------------------------------------
sanitize_single_line_text() {
    printf '%s' "$1" | LC_ALL=C tr '\t\r\n' '   ' | LC_ALL=C sed 's/  */ /g; s/^ //; s/ $//'
}

# -----------------------------------------------------------------------------
# atomic_sort_unique_file
# Summary: Sorts a file in-place using strict byte-order collation (LC_ALL=C)
#          and eliminates duplicate lines atomically via a temporary file.
# @param $1: target_file - File path to sort in place.
# @returns: 0 on success; 1 on failure.
# @sideEffects: Replaces $1 atomically with sorted unique lines.
# -----------------------------------------------------------------------------
atomic_sort_unique_file() {
    _target="$1"
    [ -f "$_target" ] || return 1
    _tmp="${_target}.tmp.$$"
    if LC_ALL=C sort -u "$_target" > "$_tmp"; then
        mv "$_tmp" "$_target"
        return 0
    fi
    rm -f "$_tmp"
    return 1
}

# -----------------------------------------------------------------------------
# acquire_wiki_lock / release_wiki_lock
# Summary: Pure POSIX directory-based mutex serializing concurrent mutating
#          wiki operations (ingest/lint) against the same workspace. Uses atomic
#          mkdir/rmdir with dead-PID stale lock recovery.
# @param $1: lock_dir - Directory path for the lock (kept under .rnex/tmp/).
# @returns: 0 on lock acquisition; 1 on timeout.
# -----------------------------------------------------------------------------
# Verify a workspace file path is a regular non-symlink file whose canonical
# physical parent directory stays strictly inside canonical RNEX_WORKSPACE_ROOT
# (blocking path traversal, external targets, and symlinked ancestor directories).
_wiki_assert_contained_file() {
    _wac_ws="$1"
    _wac_abs="$2"
    [ -n "$_wac_ws" ] && [ -n "$_wac_abs" ] || return 1
    case "/$_wac_abs/" in
        */../*) return 1 ;;
    esac
    [ -f "$_wac_abs" ] && [ ! -L "$_wac_abs" ] || return 1
    _wac_ws_canon="$(cd -P -- "$_wac_ws" 2>/dev/null && pwd -P)" || return 1
    _wac_p_canon="$(cd -P -- "$(dirname -- "$_wac_abs")" 2>/dev/null && pwd -P)" || return 1
    _wac_full="${_wac_p_canon}/$(basename -- "$_wac_abs")"
    case "$_wac_full" in
        "${_wac_ws_canon}"/?*) return 0 ;;
        *) return 1 ;;
    esac
}

acquire_wiki_lock() {
    _awl_dir="$1"
    if command -v rnex_lock_acquire >/dev/null 2>&1; then
        rnex_lock_acquire "$_awl_dir" 30
        return $?
    fi
    mkdir -p "$(dirname -- "$_awl_dir")" || return 1
    _awl_start="$(date +%s 2>/dev/null || printf '0')"
    _awl_attempts=0
    _awl_empty_hits=0
    _awl_dead_pid=""
    _awl_dead_hits=0

    while ! mkdir "$_awl_dir" 2>/dev/null; do
        _awl_attempts=$((_awl_attempts + 1))
        if [ -f "$_awl_dir/pid" ]; then
            _awl_empty_hits=0
            _awl_holder="$(cat "$_awl_dir/pid" 2>/dev/null || true)"
            case "$_awl_holder" in
                *[!0-9]*|'') ;;
                *)
                    _awl_kill_err=""
                    if ! _awl_kill_err="$(kill -0 "$_awl_holder" 2>&1)"; then
                        case "$_awl_kill_err" in
                            *[Pp]erm*|*EPERM*) ;;
                            *)
                                if [ "$_awl_holder" = "$_awl_dead_pid" ]; then
                                    _awl_dead_hits=$((_awl_dead_hits + 1))
                                else
                                    _awl_dead_pid="$_awl_holder"
                                    _awl_dead_hits=1
                                fi
                                if [ "$_awl_dead_hits" -ge 2 ]; then
                                    _awl_claim="${_awl_dir}.reclaim.$$.${_awl_attempts}"
                                    if mv "$_awl_dir" "$_awl_claim" 2>/dev/null; then
                                        _awl_c_pid="$(cat "$_awl_claim/pid" 2>/dev/null || true)"
                                        _awl_c_alive=0
                                        case "$_awl_c_pid" in
                                            *[!0-9]*|'') ;;
                                            *)
                                                _awl_c_err=""
                                                if _awl_c_err="$(kill -0 "$_awl_c_pid" 2>&1)"; then
                                                    _awl_c_alive=1
                                                else
                                                    case "$_awl_c_err" in
                                                        *[Pp]erm*|*EPERM*) _awl_c_alive=1 ;;
                                                    esac
                                                fi
                                                ;;
                                        esac
                                        if [ "$_awl_c_alive" -eq 1 ]; then
                                            if [ ! -e "$_awl_dir" ]; then
                                                mv "$_awl_claim" "$_awl_dir" 2>/dev/null || rm -rf "${_awl_claim:?}"
                                            else
                                                rm -rf "${_awl_claim:?}"
                                            fi
                                        else
                                            rm -rf "${_awl_claim:?}"
                                        fi
                                    fi
                                    _awl_dead_pid=""
                                    _awl_dead_hits=0
                                    continue
                                fi
                                ;;
                        esac
                    fi
                    ;;
            esac
        else
            _awl_dead_pid=""
            _awl_dead_hits=0
            _awl_empty_hits=$((_awl_empty_hits + 1))
            if [ "$_awl_empty_hits" -ge 20 ]; then
                _awl_claim="${_awl_dir}.reclaim.$$.${_awl_attempts}"
                if mv "$_awl_dir" "$_awl_claim" 2>/dev/null; then
                    _awl_c_pid="$(cat "$_awl_claim/pid" 2>/dev/null || true)"
                    _awl_c_alive=0
                    case "$_awl_c_pid" in
                        *[!0-9]*|'') ;;
                        *)
                            _awl_c_err=""
                            if _awl_c_err="$(kill -0 "$_awl_c_pid" 2>&1)"; then
                                _awl_c_alive=1
                            else
                                case "$_awl_c_err" in
                                    *[Pp]erm*|*EPERM*) _awl_c_alive=1 ;;
                                esac
                            fi
                            ;;
                    esac
                    if [ "$_awl_c_alive" -eq 1 ]; then
                        if [ ! -e "$_awl_dir" ]; then
                            mv "$_awl_claim" "$_awl_dir" 2>/dev/null || rm -rf "${_awl_claim:?}"
                        else
                            rm -rf "${_awl_claim:?}"
                        fi
                    else
                        rm -rf "${_awl_claim:?}"
                    fi
                fi
                _awl_empty_hits=0
                continue
            fi
        fi

        _awl_now="$(date +%s 2>/dev/null || printf '0')"
        if [ "$_awl_start" -gt 0 ] && [ "$_awl_now" -ge $((_awl_start + 30)) ]; then
            printf 'Error [lock]: Timed out waiting for wiki lock %s\n' "$_awl_dir" >&2
            return 1
        fi
        if [ "$_awl_attempts" -ge 600 ]; then
            printf 'Error [lock]: Timed out waiting for wiki lock %s\n' "$_awl_dir" >&2
            return 1
        fi
        sleep 0.05 2>/dev/null || sleep 1
    done

    if ! sh -c 'echo "$PPID"' > "$_awl_dir/pid" 2>/dev/null || [ ! -s "$_awl_dir/pid" ]; then
        if ! printf '%s\n' "$$" > "$_awl_dir/pid"; then
            rm -f "$_awl_dir/pid" 2>/dev/null || true
            rmdir "$_awl_dir" 2>/dev/null || true
            return 1
        fi
    fi
    _WIKI_LOCK_OWNER="$(cat "$_awl_dir/pid" 2>/dev/null || true)"
    return 0
}

release_wiki_lock() {
    _rwl_dir="$1"
    if command -v rnex_lock_release >/dev/null 2>&1; then
        rnex_lock_release "$_rwl_dir"
        return $?
    fi
    [ -d "$_rwl_dir" ] || return 0
    _rwl_holder="$(cat "$_rwl_dir/pid" 2>/dev/null || true)"
    if [ -n "${_WIKI_LOCK_OWNER:-}" ] && [ "$_rwl_holder" = "$_WIKI_LOCK_OWNER" ]; then
        rm -f "$_rwl_dir/pid" 2>/dev/null || true
        rmdir "$_rwl_dir" 2>/dev/null || true
    fi
    _WIKI_LOCK_OWNER=""
    return 0
}
