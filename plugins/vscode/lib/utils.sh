#!/bin/sh
# shellcheck shell=sh
# ==============================================================================
# File: plugins/vscode/lib/utils.sh
# Architectural Layer: Pure General Utilities (utils/ — Zero Domain Dependencies)
# Single Responsibility:
#   Provide stateless, deterministic, dependency-free POSIX utilities for:
#     1. RFC 8259 JSON string escaping (OWASP A03 injection prevention).
#     2. Strict allowlist/path-safety validation and filename normalization for
#        `.code-workspace` target names (OWASP A01/A03 path traversal guard).
#     3. Strict Fail-Fast boolean configuration parsing and normalization.
#
# Design Patterns & Principles:
#   - Single Responsibility Principle (SRP): One exported utility per atomic
#     data transformation or validation concern.
#   - Zero Domain Dependencies: Operates in complete isolation without sourcing
#     any rnex core library, reading configuration files, or mutating state.
#   - Functional Purity: 100% pure, deterministic, and side-effect free.
#
# Extension Points:
#   Add new dependency-free string, JSON, or validation primitives here when
#   reusable across multiple VS Code plugin helpers.
#
# Standards: Pure POSIX Shell (/bin/sh), OWASP Top 10 A01/A03, RFC 8259.
# ==============================================================================

# Guard against redundant multiple inclusion in subshells or helper chains
if [ "${RNEX_VSCODE_UTILS_SH_SOURCED:-0}" = "1" ]; then
  # shellcheck disable=SC2317
  return 0 2>/dev/null || exit 0
fi
RNEX_VSCODE_UTILS_SH_SOURCED=1

# Default workspace file extension constant (single source of truth for utils)
VSCODE_UTIL_WORKSPACE_EXT=".code-workspace"

# ==============================================================================
# vscode_json_escape
# ==============================================================================
# Escapes an arbitrary string for safe embedding inside a double-quoted RFC 8259
# JSON string literal (OWASP A03 JSON Injection Prevention).
#
# Escapes:
#   - Backslash (`\`)        -> `\\`
#   - Double quote (`"`)     -> `\"`
#   - Backspace (`0x08`)     -> `\b`
#   - Horizontal tab (`0x09`)-> `\t`
#   - Line feed (`0x0A`)     -> `\n`
#   - Form feed (`0x0C`)     -> `\f`
#   - Carriage return (`0x0D`)-> `\r`
#   - Remaining ASCII control chars (`0x01`..`0x1F`) -> `\u00XX`
#
# Passes raw input via ENVIRON (rather than `awk -v` or pipes) so literal
# backslashes, leading hyphens, `%` sequences, and trailing newlines are
# preserved with 100% byte-level fidelity across BSD and GNU awk.
#
# @param $1 raw_str (string) - Arbitrary input string to escape (may be empty).
# @returns Escaped JSON literal body (without enclosing double quotes) on stdout.
# @pure Strictly pure, stateless, zero external dependencies, zero side effects.
# ==============================================================================
vscode_json_escape() {
  # Short-circuit empty input without spawning an external awk process
  if [ $# -lt 1 ] || [ -z "$1" ]; then
    return 0
  fi

  # Iterate byte-by-byte in LC_ALL=C so UTF-8 multibyte bytes (>= 0x80) pass
  # through intact while ASCII control characters, quotes, and backslashes escape.
  # shellcheck disable=SC2016
  LC_ALL=C _VJE_RAW="$1" awk '
    BEGIN {
      dq = "\""
      bs = "\\"
      for (i = 1; i <= 31; i++) {
        ch = sprintf("%c", i)
        if (i == 8)       esc[ch] = bs "b"
        else if (i == 9)  esc[ch] = bs "t"
        else if (i == 10) esc[ch] = bs "n"
        else if (i == 12) esc[ch] = bs "f"
        else if (i == 13) esc[ch] = bs "r"
        else              esc[ch] = sprintf("\\u%04x", i)
      }
      esc[dq] = bs dq
      esc[bs] = bs bs

      raw = ENVIRON["_VJE_RAW"]
      len = length(raw)
      out = ""
      for (i = 1; i <= len; i++) {
        c = substr(raw, i, 1)
        out = out ((c in esc) ? esc[c] : c)
      }
      printf "%s", out
    }
  ' </dev/null
}

# ==============================================================================
# vscode_validate_workspace_name
# ==============================================================================
# Validates a candidate VS Code workspace name against a strict OWASP A01/A03
# ASCII allowlist so the resulting `<name>.code-workspace` file is guaranteed
# to remain strictly inside the workspace root directory.
#
# Validation Rules:
#   - Must be non-empty.
#   - Must start with an ASCII alphanumeric character `[A-Za-z0-9]` (rejects
#     leading dots `.hidden` / `.code-workspace`, leading `-`, and whitespace).
#   - Must contain ONLY `[A-Za-z0-9._-]` (rejects `/`, `\`, spaces, tabs,
#     newlines, shell metacharacters, and control characters).
#   - Must NOT contain `..` path traversal sequences or end with a trailing `.`.
#
# @param $1 candidate_name (string) - Base name or `<name>.code-workspace`.
# @returns Exit status 0 if valid; exit status 1 if invalid (zero output).
# @pure Strictly pure predicate, zero side effects.
# ==============================================================================
vscode_validate_workspace_name() {
  # Reject missing or empty workspace name
  [ $# -ge 1 ] && [ -n "$1" ] || return 1

  # Enforce strict ASCII allowlist and reject traversal/dot-edge patterns
  case "$1" in
    [!ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789]*)
      return 1
      ;;
    *[!ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._-]*)
      return 1
      ;;
    *..*|*.)
      return 1
      ;;
  esac

  return 0
}

# ==============================================================================
# vscode_normalize_workspace_filename
# ==============================================================================
# Validates a candidate workspace name via `vscode_validate_workspace_name` and
# normalizes it to `<name>.code-workspace` without duplicating the extension
# when already present.
#
# @param $1 candidate_name (string) - Workspace base name or full filename.
# @returns Normalized `<name>.code-workspace` on stdout (exit 0); nothing (exit 1) if invalid.
# @pure Strictly pure transformation, zero side effects.
# ==============================================================================
vscode_normalize_workspace_filename() {
  [ $# -ge 1 ] || return 1
  vscode_validate_workspace_name "$1" || return 1

  case "$1" in
    *"$VSCODE_UTIL_WORKSPACE_EXT")
      # Ensure base stem before `.code-workspace` is also non-empty and valid
      _vnwf_stem="${1%"$VSCODE_UTIL_WORKSPACE_EXT"}"
      vscode_validate_workspace_name "$_vnwf_stem" || return 1
      printf '%s' "$1"
      ;;
    *)
      printf '%s%s' "$1" "$VSCODE_UTIL_WORKSPACE_EXT"
      ;;
  esac
  return 0
}

# ==============================================================================
# vscode_parse_bool
# ==============================================================================
# Deterministically validates and normalizes a boolean configuration value
# according to YAML 1.2 strict boolean semantics (`true` / `false`,
# case-insensitive) with Fail-Fast rejection of any unrecognized value.
#
# Valid Inputs:
#   - `true`, `True`, `TRUE`   -> prints `true`, exits 0
#   - `false`, `False`, `FALSE`-> prints `false`, exits 0
#
# Invalid Inputs:
#   - Empty strings, numeric tokens, arbitrary words (e.g., `maybe`, `2`, `yes`)
#     -> prints nothing, exits 1
#
# @param $1 raw_bool (string) - Raw configuration value to validate.
# @returns Normalized `"true"` or `"false"` on stdout (exit 0); exit 1 if invalid.
# @throws Returns non-zero (1) on any non-boolean input (Fail-Fast contract).
# @pure Strictly pure, stateless, zero side effects.
# ==============================================================================
vscode_parse_bool() {
  [ $# -ge 1 ] && [ -n "$1" ] || return 1

  # Normalize ASCII case without altering surrounding characters so whitespace/
  # control bytes fail strict validation rather than silently coercing.
  _vpb_lc="$(printf '%s' "$1" | LC_ALL=C tr '[:upper:]' '[:lower:]')"
  case "$_vpb_lc" in
    true)
      printf 'true'
      return 0
      ;;
    false)
      printf 'false'
      return 0
      ;;
    *)
      return 1
      ;;
  esac
}
