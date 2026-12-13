#!/bin/sh
# shellcheck shell=sh
# ============================================================================
# tests/test_helper.sh — Common test harness and setup utilities
# ============================================================================
set -e

if [ -z "$DIR" ] || [ ! -f "$DIR/rnex" ]; then
  _D="$(cd "$(dirname "$0")" && pwd)"
  while [ "$_D" != "/" ]; do
    if [ -f "$_D/rnex" ] && [ -f "$_D/package.json" ]; then
      DIR="$_D"
      break
    fi
    _D="$(dirname "$_D")"
  done
fi
CLI="$DIR/rnex"

# Isolate test execution from host Git config and ambient RNEX_* variables
export GIT_CONFIG_NOSYSTEM=1
export GIT_CONFIG_GLOBAL=/dev/null
unset RNEX_LIB_DIR RNEX_ROOT RNEX_CONFIG RNEX_IGNORE_HOOKS RNEX_QUIET \
      RNEX_PLUGINS_DIR RNEX_SKILLS_DIR RNEX_INSTALL_DIR RNEX_BIN_DIR \
      NEXUS_DIR WORKSPACE_YAML WORKSPACE_LOCAL_YAML SKIP_VERSION_BUMP SKIP_GIT_TAG

# Configure git identity for test repository commits
export GIT_AUTHOR_NAME="Test Runner"
export GIT_AUTHOR_EMAIL="test@example.com"
export GIT_COMMITTER_NAME="Test Runner"
export GIT_COMMITTER_EMAIL="test@example.com"

# Setup temporary sandbox for testing if not already initialized
if [ -z "$TEST_TMP" ]; then
  TEST_TMP="$(mktemp -d)"
  _STANDALONE_RUN=1
  trap 'rm -rf "${TEST_TMP:?}"' EXIT INT TERM
fi

TEST_WORKSPACE="${TEST_WORKSPACE:-$TEST_TMP/nexus-workspace}"
TEST_REPO="${TEST_REPO:-$TEST_TMP/dummy-repo}"
TEST_OUTSIDE="${TEST_OUTSIDE:-$TEST_TMP/outside-dir}"

PASS="${PASS:-0}"
FAIL="${FAIL:-0}"
TOTAL="${TOTAL:-0}"

run_test() {
  TOTAL=$((TOTAL + 1))
  _desc="$1"
  echo "==> Test $TOTAL: $_desc"
}

pass() {
  PASS=$((PASS + 1))
  echo "  [✓] Passed"
}

fail() {
  FAIL=$((FAIL + 1))
  echo "  [✗] FAILED: $1"
}

# Fail-closed RFC 8259 JSON validator (node -> python3 -> fail hard; never silently skips)
assert_json_valid() {
  _ajv_file="$1"
  [ -f "$_ajv_file" ] || { fail "JSON file missing: $_ajv_file"; return 1; }
  if command -v node >/dev/null 2>&1; then
    node -e 'JSON.parse(require("node:fs").readFileSync(process.argv[1], "utf8"))' "$_ajv_file" >/dev/null 2>&1 && return 0
  elif command -v python3 >/dev/null 2>&1; then
    python3 -c 'import json, sys; json.load(open(sys.argv[1], "r", encoding="utf-8"))' "$_ajv_file" >/dev/null 2>&1 && return 0
  else
    fail "Neither node nor python3 available to validate JSON: $_ajv_file"
    return 1
  fi
  fail "Invalid JSON in $_ajv_file"
  return 1
}

# Verify a JSON-escaped string round-trips back to expected raw text (node -> python3 -> fail)
assert_json_escaped_roundtrip() {
  _ajer_esc="$1"
  _ajer_raw="$2"
  if command -v node >/dev/null 2>&1; then
    node -e 'const got = JSON.parse("\"" + process.argv[1] + "\""); if (got !== process.argv[2]) process.exit(1);' "$_ajer_esc" "$_ajer_raw" >/dev/null 2>&1 && return 0
  elif command -v python3 >/dev/null 2>&1; then
    python3 -c 'import json, sys; assert json.loads("\"" + sys.argv[1] + "\"") == sys.argv[2]' "$_ajer_esc" "$_ajer_raw" >/dev/null 2>&1 && return 0
  else
    fail "Neither node nor python3 available to validate JSON escaping"
    return 1
  fi
  return 1
}

# Deep structural JSON equality check against an expected JSON literal (node -> python3 -> fail)
assert_json_eq() {
  _aje_file="$1"
  _aje_exp="$2"
  [ -f "$_aje_file" ] || { fail "JSON file missing: $_aje_file"; return 1; }
  if command -v node >/dev/null 2>&1; then
    node -e '
      const fs = require("node:fs");
      const assert = require("node:assert/strict");
      assert.deepStrictEqual(JSON.parse(fs.readFileSync(process.argv[1], "utf8")), JSON.parse(process.argv[2]));
    ' "$_aje_file" "$_aje_exp" >/dev/null 2>&1 && return 0
  elif command -v python3 >/dev/null 2>&1; then
    python3 -c 'import json, sys; assert json.load(open(sys.argv[1], "r", encoding="utf-8")) == json.loads(sys.argv[2])' "$_aje_file" "$_aje_exp" >/dev/null 2>&1 && return 0
  else
    fail "Neither node nor python3 available to compare JSON: $_aje_file"
    return 1
  fi
  return 1
}

# Query a nested JSON value by explicit path segments (supports dotted keys and numeric array indices).
# Prints scalar value on stdout and returns 0 if key/index exists; returns 1 if missing.
json_query() {
  _jq_file="$1"
  shift
  [ -f "$_jq_file" ] || return 1
  if command -v node >/dev/null 2>&1; then
    node -e '
      const fs = require("node:fs");
      let cur = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
      for (const seg of process.argv.slice(2)) {
        if (Array.isArray(cur) && /^[0-9]+$/.test(seg)) {
          const idx = Number(seg);
          if (idx < 0 || idx >= cur.length) process.exit(1);
          cur = cur[idx];
        } else if (cur !== null && typeof cur === "object" && Object.prototype.hasOwnProperty.call(cur, seg)) {
          cur = cur[seg];
        } else {
          process.exit(1);
        }
      }
      if (cur === null || typeof cur === "object") process.stdout.write(JSON.stringify(cur));
      else process.stdout.write(String(cur));
    ' "$_jq_file" "$@" 2>/dev/null
  elif command -v python3 >/dev/null 2>&1; then
    python3 -c '
import json, sys
cur = json.load(open(sys.argv[1], "r", encoding="utf-8"))
for seg in sys.argv[2:]:
    if isinstance(cur, list) and seg.isdigit():
        idx = int(seg)
        if idx < 0 or idx >= len(cur):
            sys.exit(1)
        cur = cur[idx]
    elif isinstance(cur, dict) and seg in cur:
        cur = cur[seg]
    else:
        sys.exit(1)
if isinstance(cur, bool):
    sys.stdout.write("true" if cur else "false")
elif cur is None or isinstance(cur, (dict, list)):
    sys.stdout.write(json.dumps(cur))
else:
    sys.stdout.write(str(cur))
' "$_jq_file" "$@" 2>/dev/null
  else
    fail "Neither node nor python3 available to query JSON: $_jq_file"
    return 1
  fi
}

# Print length of array or object at path segments (node -> python3 -> fail)
json_len() {
  _jl_file="$1"
  shift
  [ -f "$_jl_file" ] || return 1
  if command -v node >/dev/null 2>&1; then
    node -e '
      const fs = require("node:fs");
      let cur = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
      for (const seg of process.argv.slice(2)) {
        if (Array.isArray(cur) && /^[0-9]+$/.test(seg)) {
          const idx = Number(seg);
          if (idx < 0 || idx >= cur.length) process.exit(1);
          cur = cur[idx];
        } else if (cur !== null && typeof cur === "object" && Object.prototype.hasOwnProperty.call(cur, seg)) {
          cur = cur[seg];
        } else {
          process.exit(1);
        }
      }
      if (Array.isArray(cur)) process.stdout.write(String(cur.length));
      else if (cur !== null && typeof cur === "object") process.stdout.write(String(Object.keys(cur).length));
      else process.exit(1);
    ' "$_jl_file" "$@" 2>/dev/null
  elif command -v python3 >/dev/null 2>&1; then
    python3 -c '
import json, sys
cur = json.load(open(sys.argv[1], "r", encoding="utf-8"))
for seg in sys.argv[2:]:
    if isinstance(cur, list) and seg.isdigit():
        idx = int(seg)
        if idx < 0 or idx >= len(cur):
            sys.exit(1)
        cur = cur[idx]
    elif isinstance(cur, dict) and seg in cur:
        cur = cur[seg]
    else:
        sys.exit(1)
if isinstance(cur, (list, dict)):
    sys.stdout.write(str(len(cur)))
else:
    sys.exit(1)
' "$_jl_file" "$@" 2>/dev/null
  else
    fail "Neither node nor python3 available to inspect JSON length: $_jl_file"
    return 1
  fi
}

# Set a top-level key in a JSON object file to a JSON literal value (node -> python3 -> fail)
json_set_kv() {
  _jsk_file="$1"
  _jsk_key="$2"
  _jsk_val="$3"
  [ -f "$_jsk_file" ] || { fail "JSON file missing: $_jsk_file"; return 1; }
  if command -v node >/dev/null 2>&1; then
    node -e '
      const fs = require("node:fs");
      const d = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
      d[process.argv[2]] = JSON.parse(process.argv[3]);
      fs.writeFileSync(process.argv[1], JSON.stringify(d, null, 2) + "\n");
    ' "$_jsk_file" "$_jsk_key" "$_jsk_val" || return 1
  elif command -v python3 >/dev/null 2>&1; then
    python3 -c '
import json, sys
with open(sys.argv[1], "r", encoding="utf-8") as f:
    d = json.load(f)
d[sys.argv[2]] = json.loads(sys.argv[3])
with open(sys.argv[1], "w", encoding="utf-8") as f:
    json.dump(d, f, indent=2)
    f.write("\n")
' "$_jsk_file" "$_jsk_key" "$_jsk_val" || return 1
  else
    fail "Neither node nor python3 available to update JSON: $_jsk_file"
    return 1
  fi
}

link_dir_contents() {
  _ldc_src="$1"
  _ldc_dst="$2"
  [ -d "$_ldc_src" ] || return 0
  mkdir -p "$_ldc_dst"
  for _ldc_item in "$_ldc_src"/*; do
    [ -e "$_ldc_item" ] || continue
    _ldc_base="$(basename "$_ldc_item")"
    if [ ! -e "$_ldc_dst/$_ldc_base" ]; then
      cp -R "$_ldc_item" "$_ldc_dst/$_ldc_base"
    fi
  done
}

setup_dummy_repo() {
  if [ ! -d "$TEST_REPO/.git" ]; then
    mkdir -p "$TEST_REPO/src"
    echo 'console.log("hello world");' > "$TEST_REPO/src/app.js"
    git -C "$TEST_REPO" init -q
    git -C "$TEST_REPO" symbolic-ref HEAD refs/heads/master
    git -C "$TEST_REPO" add .
    git -C "$TEST_REPO" commit -m "init" -q
  fi
}

setup_test_workspace() {
  mkdir -p "$TEST_WORKSPACE" "$TEST_OUTSIDE"
  setup_dummy_repo

  if [ ! -f "$TEST_WORKSPACE/rnex" ]; then
    cp "$CLI" "$TEST_WORKSPACE/rnex"
    chmod +x "$TEST_WORKSPACE/rnex"
  fi
  if [ -f "$DIR/package.json" ] && [ ! -f "$TEST_WORKSPACE/package.json" ]; then
    cp "$DIR/package.json" "$TEST_WORKSPACE/package.json"
  fi
  if [ -d "$DIR/lib" ] && [ ! -d "$TEST_WORKSPACE/lib" ]; then
    link_dir_contents "$DIR/lib" "$TEST_WORKSPACE/lib"
  fi
  if [ -d "$DIR/plugins" ] && [ ! -d "$TEST_WORKSPACE/plugins" ]; then
    link_dir_contents "$DIR/plugins" "$TEST_WORKSPACE/plugins"
  fi
  if [ -d "$DIR/skills" ] && [ ! -d "$TEST_WORKSPACE/skills" ]; then
    link_dir_contents "$DIR/skills" "$TEST_WORKSPACE/skills"
  fi
  if [ -d "$DIR/templates" ] && [ ! -d "$TEST_WORKSPACE/templates" ]; then
    link_dir_contents "$DIR/templates" "$TEST_WORKSPACE/templates"
  fi
}

setup_plugin_test_workspace() {
  _plugin_name="$1"
  _ws="${2:-$TEST_WORKSPACE}"
  mkdir -p "$_ws" "$TEST_OUTSIDE"
  setup_dummy_repo

  if [ ! -f "$_ws/rnex" ]; then
    cp "$CLI" "$_ws/rnex"
    chmod +x "$_ws/rnex"
  fi
  if [ -f "$DIR/package.json" ] && [ ! -f "$_ws/package.json" ]; then
    cp "$DIR/package.json" "$_ws/package.json"
  fi
  if [ -d "$DIR/lib" ] && [ ! -d "$_ws/lib" ]; then
    link_dir_contents "$DIR/lib" "$_ws/lib"
  fi
  if [ -d "$DIR/templates" ] && [ ! -d "$_ws/templates" ]; then
    link_dir_contents "$DIR/templates" "$_ws/templates"
  fi
  if [ -d "$DIR/skills" ] && [ ! -d "$_ws/skills" ]; then
    link_dir_contents "$DIR/skills" "$_ws/skills"
  fi
  if [ -n "$_plugin_name" ]; then
    if [ -d "$DIR/plugins/$_plugin_name" ] && [ ! -d "$_ws/plugins/$_plugin_name" ]; then
      mkdir -p "$_ws/plugins"
      cp -R "$DIR/plugins/$_plugin_name" "$_ws/plugins/$_plugin_name"
    fi
  fi
}

report_results() {
  echo ""
  echo "===================================="
  if [ "$FAIL" -eq 0 ] && [ "$PASS" -eq "$TOTAL" ]; then
    echo "  All $TOTAL Automated Tests Passed! ✓"
  else
    echo "  $PASS/$TOTAL passed, $FAIL FAILED"
  fi
  echo "===================================="
  if [ -n "${TEST_METRICS_FILE:-}" ]; then
    printf '%s %s %s\n' "$TOTAL" "$PASS" "$FAIL" > "$TEST_METRICS_FILE"
  fi
  [ "$FAIL" -eq 0 ] && [ "$PASS" -eq "$TOTAL" ] || exit 1
}
