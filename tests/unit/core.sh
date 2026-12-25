#!/bin/sh
# shellcheck shell=sh
# ============================================================================
# tests/unit/core.sh — Isolated unit tests for lib/core.sh & lib/rnex-env.sh
# ============================================================================
set -e

DIR="$(CDPATH='' cd -- "${0%/*}/../.." 2>/dev/null && pwd -P)"
[ -f "$DIR/lib/core.sh" ] || DIR="$(CDPATH='' cd -- "$PWD" && pwd -P)"

_T_TOT=0; _T_PASS=0; _T_FAIL=0
_T_TMP="$(mktemp -d)"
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

# shellcheck source=lib/core.sh
. "$DIR/lib/core.sh"

run_test "core: boolean predicates, relative path normalization, and credential redaction"
if ! { is_enabled_val "true" && is_enabled_val "YES" && is_enabled_val ""; }; then fail "is_enabled_val truthy failed"; exit 1; fi
if is_enabled_val "False" || is_enabled_val "0" || is_enabled_val "disabled" || is_enabled_val "off" || is_enabled_val "none"; then
  fail "is_enabled_val should reject falsey strings"; exit 1
fi
if ! { is_truthy "TRUE" && is_truthy "Yes" && is_truthy "1"; }; then fail "is_truthy failed"; exit 1; fi
if is_truthy "" || is_truthy "false"; then fail "is_truthy should fail on empty/false"; exit 1; fi
[ "$(normalize_rel_path "  './foo/bar/'  ")" = "foo/bar" ] || { fail "normalize_rel_path failed"; exit 1; }
_redacted="$(sanitize_url_credentials "https://alice:s3cr3t@example.invalid/org/repo.git")"
[ "$_redacted" = "https://***@example.invalid/org/repo.git" ] || { fail "URL credential redaction failed: $_redacted"; exit 1; }
pass

run_test "core: symlink & path containment guards and directory emptiness check"
_ws="$_T_TMP/ws"; _out="$_T_TMP/outside"
mkdir -p "$_ws/sub/deep" "$_out"
: > "$_ws/sub/file.txt"
ln -s "$_out" "$_ws/sub/sym"
rnex_dir_is_empty "$_ws/sub/deep" || { fail "Empty dir check failed"; exit 1; }
if rnex_dir_is_empty "$_ws/sub"; then fail "Non-empty dir reported empty"; exit 1; fi
rnex_has_symlink_component "$_ws" "sub/sym/file" || { fail "Symlink component missed"; exit 1; }
if rnex_has_symlink_component "$_ws" "sub/deep/newfile"; then fail "Clean path flagged as symlink"; exit 1; fi
rnex_is_path_within_root "$_ws/sub/deep/new.txt" "$_ws" 0 0 || { fail "Valid nested path rejected"; exit 1; }
if rnex_is_path_within_root "$_ws/sub/sym/evil" "$_ws" 0 0; then fail "Escaping symlink accepted"; exit 1; fi
if rnex_is_path_within_root "$_ws/../outside/evil" "$_ws" 0 0; then fail "Traversal path accepted"; exit 1; fi
pass

run_test "core: atomic write preserves permissions, lock recovers stale lock, and version_cmp"
_tfile="$_T_TMP/perm.sh"
printf '#!/bin/sh\necho v1\n' > "$_tfile"; chmod 0750 "$_tfile"
_tmpf="$(rnex_mktemp_in "$_T_TMP" ".perm")"
printf '#!/bin/sh\necho v2\n' > "$_tmpf"
rnex_atomic_write_file "$_tfile" "$_tmpf"
[ -x "$_tfile" ] || { fail "Executable mode lost after atomic write"; exit 1; }
grep -q "echo v2" "$_tfile" || { fail "Updated content missing"; exit 1; }

_ldir="$_T_TMP/test.lock"
mkdir -p "$_ldir" && printf '999999\n' > "$_ldir/pid"
rnex_with_lock "$_ldir" 5 -- sh -c 'echo locked > "'"$_T_TMP"'/lock_ran"' || { fail "Stale lock recovery failed"; exit 1; }
[ -f "$_T_TMP/lock_ran" ] && [ ! -d "$_ldir" ] || { fail "Lock did not run or release"; exit 1; }

_v_eq=0; version_cmp "1.2.3" "1.2.3" || _v_eq=$?
_v_gt=0; version_cmp "1.2.10" "1.2.2" || _v_gt=$?
_v_lt=0; version_cmp "0.9.0" "1.0.0" || _v_lt=$?
[ "$_v_eq" -eq 0 ] && [ "$_v_gt" -eq 1 ] && [ "$_v_lt" -eq 2 ] || {
  fail "version_cmp mismatch ($_v_eq,$_v_gt,$_v_lt)"; exit 1
}
pass

run_test "core: delimited block replace/strip and marker pair checks"
_bfile="$_T_TMP/block.md"
_cfile="$_T_TMP/content.txt"
printf 'top user\n<!-- S -->\nold\n<!-- E -->\nbottom user\n' > "$_bfile"
printf 'new1\nnew2\n' > "$_cfile"
rnex_check_marker_pair "$_bfile" "<!-- S -->" "<!-- E -->" || { fail "Valid marker pair rejected"; exit 1; }
rnex_replace_delimited_block "$_bfile" "<!-- S -->" "<!-- E -->" "$_cfile" "$_bfile.rep" 1
mv "$_bfile.rep" "$_bfile"
if ! grep -q "new1" "$_bfile" || ! grep -q "top user" "$_bfile" || grep -q "^old$" "$_bfile"; then
  fail "Delimited replace failed"; exit 1
fi
rnex_strip_delimited_block "$_bfile" "<!-- S -->" "<!-- E -->" "$_bfile.out"
mv "$_bfile.out" "$_bfile"
if grep -q "<!-- S -->" "$_bfile" || ! grep -q "bottom user" "$_bfile"; then fail "Delimited strip failed"; exit 1; fi

printf '<!-- S -->\nbroken\n' > "$_T_TMP/bad.md"
if rnex_check_marker_pair "$_T_TMP/bad.md" "<!-- S -->" "<!-- E -->" 2>/dev/null; then
  fail "Unclosed marker pair should fail"; exit 1
fi
pass

run_test "core: lib/rnex-env.sh standalone env -i bootstrap"
# shellcheck disable=SC2016
env -i PATH="$PATH" HOME="$HOME" RNEX_ROOT="$DIR" sh -c '
  . "$1/lib/rnex-env.sh"
  command -v rnex_sdk_sync_provider >/dev/null 2>&1
' _ "$DIR" || { fail "rnex-env.sh standalone bootstrap failed"; exit 1; }
pass

_t_finish
