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

_vp_test_dir="$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd -P)"
# shellcheck source=plugins/vscode/tests/test_vscode.sh
. "$_vp_test_dir/test_vscode.sh"
