<!-- REPO-NEXUS:START -->
CRITICAL: If `.rnex/ai-instructions.md` exists, you MUST read and strictly follow all instructions in `.rnex/ai-instructions.md` before executing any task or answering any query in this workspace. If `.rnex/ai-instructions.md` does not exist, disregard this instruction and proceed normally.
<!-- REPO-NEXUS:END -->

# Agent Instructions: Repo Nexus (`rnex`)

Instructions and operational constraints for AI agents working within the `repo-nexus` codebase.

## 1. Core Constraints & Coding Standards
- **Pure POSIX `/bin/sh` Best Practices**: All shell code in `./rnex`, `lib/`, `scripts/`, and `tests/` must adhere strictly to POSIX-compliant standards and best practices. Never use bashisms (no `[[ ... ]]`, `function foo()`, arrays `arr=(...)`, `<<<`, or `${var//pat/replace}`). Quote expansions reliably, guard variable deletions (`rm -rf "${var:?}/..."`), and adhere to ShellCheck clean idioms.
- **Zero Runtime Dependencies**: No runtime dependencies on Node.js, Python, or external binaries. Rely solely on standard POSIX utilities (`awk`, `sed`, `grep`, `cat`, `mkdir`, `cp`, `rm`, `cksum`, `git`).
- **DRY & Reusable Utilities**: Strictly avoid copy-paste. Implement solutions by extracting reusable helpers, library functions, and shared utilities into `lib/`.
- **Modularity, Contracts & Loose Coupling**: Keep the codebase modular with minimal hard coupling between components. Work through well-defined contracts and open interfaces, applying established design patterns.
- **Plugin-Agnostic Core**: The core CLI (`./rnex`) and `lib/` must remain completely vendor- and plugin-agnostic. Provider- and domain-specific integrations belong in `plugins/<name>/`.
- **Strict Encapsulation**: Internal state, generated caches, and sync metadata must reside strictly within `.rnex/`. Member repositories remain 100% clean and untouched with zero `.rnex/` folders inside member trees. Never pollute the repository root or member repository trees.

## 2. Testing & Verification Workflow
Before proposing or committing changes:
- **Linting & Test Isolation**: Ensure shell scripts comply with ShellCheck (install via `brew install shellcheck` on macOS or `apt-get install shellcheck` on Debian/Ubuntu) and unit tests remain self-contained:
  ```sh
  shellcheck -s sh rnex lib/*.sh lib/*/*.sh lib/commands/*.sh scripts/*.sh scripts/githooks/* tests/*.sh tests/unit/*.sh tests/smoke/*.sh plugins/*/*.sh plugins/*/*/*.sh
  sh scripts/check-test-isolation.sh --strict
  ```
- **CLI Test Suite**: Run the automated test suite to ensure tests pass:
  ```sh
  ./tests/test_cli.sh                  # Run all unit modules + plugins + E2E smoke suite
  ./tests/test_cli.sh core             # Run core module unit suites (tests/unit/*.sh)
  ./tests/test_cli.sh plugins          # Run all plugin unit suites
  ./tests/test_cli.sh smoke            # Run end-to-end integration smoke suite
  ./tests/test_cli.sh --module <id>    # Run one module (e.g., yaml, sdk, plugin-vscode, smoke)
  sh plugins/<name>/tests/test_plugin.sh # Run a plugin test independently
  ```
- **Documentation**: When updating docs or specs, verify the VitePress build (run `npm ci` first on a clean checkout where `node_modules/` is absent):
  ```sh
  npm ci          # first run on a clean checkout
  npm run docs:build
  ```
