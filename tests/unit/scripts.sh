#!/bin/sh
# shellcheck shell=sh
# ============================================================================
# tests/unit/scripts.sh — Isolated tests for scripts/, githooks/, & repo hygiene
# ============================================================================
set -e

DIR="$(CDPATH='' cd -- "${0%/*}/../.." 2>/dev/null && pwd -P)"
[ -f "$DIR/rnex" ] || DIR="$(CDPATH='' cd -- "$PWD" && pwd -P)"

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

run_test "scripts: ci-cli-changed flags any non-excluded path and skips docs/editors-only changes"
_cc() { printf '%b' "$1" | sh "$DIR/scripts/ci-cli-changed.sh"; }
# lib/yaml/query.sh is the regression case: it previously selected only the yaml module
for _cc_in in 'lib/yaml/query.sh\n' 'plugins/vscode/lib/helpers.sh\n' 'rnex\n' 'Makefile\n' \
              'docs/guide.md\nlib/sdk/provider.sh\n'; do
  _cc_out="$(_cc "$_cc_in")"
  [ "$_cc_out" = "cli_changed=true" ] || {
    fail "ci-cli-changed should flag CLI change for '$_cc_in', got: $_cc_out"; exit 1
  }
done
for _cc_in in 'docs/guide.md\neditors/vscode/src/extension.ts\n' \
              '.github/workflows/vscode-ci.yml\n.gitattributes\n' ''; do
  _cc_out="$(_cc "$_cc_in")"
  [ "$_cc_out" = "cli_changed=false" ] || {
    fail "ci-cli-changed should skip non-CLI paths '$_cc_in', got: $_cc_out"; exit 1
  }
done
_cc_gh="$_T_TMP/gh-out"
printf 'lib/core.sh\n' | sh "$DIR/scripts/ci-cli-changed.sh" --github-output "$_cc_gh" >/dev/null
[ "$(cat "$_cc_gh")" = "cli_changed=true" ] || {
  fail "ci-cli-changed --github-output wrote unexpected content: $(cat "$_cc_gh")"; exit 1
}
if sh "$DIR/scripts/ci-cli-changed.sh" --bogus </dev/null >/dev/null 2>&1; then
  fail "ci-cli-changed should reject unknown options"; exit 1
fi
pass

run_test "scripts: sync-plugin-versions validation and install.sh safety guards"
_vws="$_T_TMP/ver-ws"; mkdir -p "$_vws/plugins/p1" "$_vws/scripts"
cp "$DIR/scripts/sync-plugin-versions.sh" "$_vws/scripts/sync-plugin-versions.sh"
printf '{\n  "name": "repo-nexus",\n  "version": "1.2.3"\n}\n' > "$_vws/package.json"
printf 'name: p1\nversion: 0.1.0\n' > "$_vws/plugins/p1/plugin.yaml"
sh "$_vws/scripts/sync-plugin-versions.sh" >/dev/null
grep -q 'version: 1.2.3' "$_vws/plugins/p1/plugin.yaml" || { fail "sync-plugin-versions failed"; exit 1; }

printf '{\n  "name": "repo-nexus",\n  "version": "bad"\n}\n' > "$_vws/package.json"
if sh "$_vws/scripts/sync-plugin-versions.sh" >/dev/null 2>&1; then
  fail "sync-plugin-versions should reject invalid semver"; exit 1
fi

_inst_home="$_T_TMP/inst-home"; mkdir -p "$_inst_home"
if _inst_err="$(HOME="$_inst_home" RNEX_INSTALL_DIR=/usr RNEX_BIN_DIR="$_T_TMP/inst-bin" RNEX_INSTALL_SRC_DIR="$DIR" sh "$DIR/scripts/install.sh" 2>&1)"; then
  fail "install.sh should reject unsafe RNEX_INSTALL_DIR /usr"; exit 1
fi
printf '%s\n' "$_inst_err" | grep -q 'Refusing unsafe INSTALL_DIR' || {
  fail "install.sh rejected /usr for unexpected reason: $_inst_err"; exit 1
}

_inst_prefix="$_T_TMP/safe-install"
_inst_bin="$_T_TMP/safe-bin"
HOME="$_inst_home" RNEX_INSTALL_DIR="$_inst_prefix" RNEX_BIN_DIR="$_inst_bin" RNEX_INSTALL_SRC_DIR="$DIR" sh "$DIR/scripts/install.sh" >/dev/null
[ -x "$_inst_prefix/rnex" ] && [ -x "$_inst_bin/rnex" ] || {
  fail "install.sh local isolated install failed"; exit 1
}
pass

run_test "scripts: maintainer pre-commit skips docs, bumps CLI edits, and guards unstaged version files"
_gws="$_T_TMP/git-ws"
mkdir -p "$_gws/scripts/githooks" "$_gws/lib" "$_gws/docs"
cp "$DIR/scripts/sync-plugin-versions.sh" "$_gws/scripts/"
cp "$DIR/scripts/githooks/pre-commit" "$_gws/.git_hook_pc" 2>/dev/null || true
git init -q "$_gws"
git -C "$_gws" config user.email "ci@example.com"
git -C "$_gws" config user.name "CI"
printf '{\n  "name": "repo-nexus",\n  "version": "1.0.0"\n}\n' > "$_gws/package.json"
printf '# doc\n' > "$_gws/docs/a.md"
printf '#!/bin/sh\n' > "$_gws/lib/a.sh"
git -C "$_gws" add . && GIT_AUTHOR_DATE="@1700000001 +0000" git -C "$_gws" commit -q -m "init"
cp "$DIR/scripts/githooks/pre-commit" "$_gws/.git/hooks/pre-commit"
chmod +x "$_gws/.git/hooks/pre-commit"

# Docs-only commit must NOT bump version
printf '# updated\n' > "$_gws/docs/a.md"
git -C "$_gws" add docs/a.md && GIT_AUTHOR_DATE="@1700000002 +0000" git -C "$_gws" commit -q -m "docs: edit"
grep -q '"1.0.0"' "$_gws/package.json" || { fail "pre-commit bumped version on docs-only change"; exit 1; }

# Core lib commit bumps patch version
printf 'x=1\n' > "$_gws/lib/a.sh"
git -C "$_gws" add lib/a.sh && GIT_AUTHOR_DATE="@1700000003 +0000" git -C "$_gws" commit -q -m "feat: update lib"
grep -q '"1.0.1"' "$_gws/package.json" || { fail "pre-commit did not bump version on lib/ edit"; exit 1; }

# Unstaged edits in package.json must abort pre-commit safely
printf '{\n  "name": "repo-nexus",\n  "version": "9.9.9"\n}\n' > "$_gws/package.json"
printf 'x=2\n' > "$_gws/lib/a.sh"
git -C "$_gws" add lib/a.sh
if GIT_AUTHOR_DATE="@1700000004 +0000" git -C "$_gws" commit -q -m "should fail" 2>/dev/null; then
  fail "pre-commit should abort when package.json has unstaged changes"; exit 1
fi
pass

run_test "scripts: packaging hygiene, Linguist attributes, and terminology check"
node -e '
  const pkg = JSON.parse(require("fs").readFileSync(process.argv[1], "utf8"));
  const files = pkg.files || [];
  if (!files.includes("rnex") || !files.includes("lib/") || !files.includes("plugins/")) process.exit(1);
  if (files.some((f) => /^(docs|editors|tests)\b/.test(f))) process.exit(2);
' "$DIR/package.json" || { fail "package.json files allowlist violated"; exit 1; }
grep -q 'editors/\*\* -linguist-detectable' "$DIR/.gitattributes" || { fail ".gitattributes missing -linguist-detectable rule"; exit 1; }
if grep -rnwi 'companion' "$DIR/rnex" "$DIR/lib" "$DIR/plugins" "$DIR/README.md" 2>/dev/null; then
  fail "Forbidden terminology found"; exit 1
fi
pass

_t_finish
