#!/bin/sh
# shellcheck shell=sh
# ==============================================================================
# File: plugins/vscode/tests/test_plugin.sh
# Architectural Layer: Quality Assurance / Standard Plugin Test Entrypoint
# Single Responsibility:
#   Standard plugin test entrypoint discovered by `tests/test_cli.sh`
#   (`plugins/*/tests/test_plugin.sh`); delegates to `test_vscode.sh`.
# ==============================================================================
set -e

if [ -n "${DIR:-}" ] && [ -f "$DIR/plugins/vscode/tests/test_vscode.sh" ]; then
  _vp_test_dir="$DIR/plugins/vscode/tests"
else
  _vp_test_dir="$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd -P)"
fi
# shellcheck source=plugins/vscode/tests/test_vscode.sh
. "$_vp_test_dir/test_vscode.sh"
