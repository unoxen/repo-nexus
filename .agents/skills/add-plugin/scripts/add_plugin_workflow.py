"""Reusable Repo Nexus (`rnex`) plugin authoring, docs, and verification workflow.

Execute with `run_workflow(ScriptPath=".agents/skills/add-plugin/scripts/add_plugin_workflow.py", Args={...})`.
See `.agents/skills/add-plugin/SKILL.md` for full parameter schema and examples.
"""

import json
import os
import re

DEFAULT_HOOKS_EVENTS = (
    "sessionStart:SessionStart SessionStart:SessionStart "
    "sessionEnd:SessionEnd SessionEnd:SessionEnd "
    "userPromptSubmit:UserPromptSubmit UserPromptSubmit:UserPromptSubmit "
    "preToolUse:PreToolUse PreToolUse:PreToolUse "
    "postToolUse:PostToolUse PostToolUse:PostToolUse "
    "stop:Stop Stop:Stop"
)

SAFE_PLUGIN_NAME_RE = re.compile(r"^[a-z0-9][a-z0-9._-]*$")


def _validate_rel_path(label, value):
    if not isinstance(value, str) or not value.strip():
        raise ValueError(f"'{label}' must be a non-empty relative path string.")
    if "\n" in value or "\r" in value:
        raise ValueError(f"'{label}' must not contain newlines: {value!r}")
    if value.startswith("/") or value in (".", "..") or "/../" in f"/{value}/":
        raise ValueError(f"'{label}' must be a safe workspace-relative path without traversal: {value!r}")
    return value.strip()


def _read_repo_version():
    with open("package.json", "r", encoding="utf-8") as fh:
        data = json.load(fh)
    version = data.get("version", "").strip()
    if not version:
        raise RuntimeError("Could not read 'version' from package.json")
    return version


def _require_str(cfg, key):
    val = cfg.get(key)
    if not isinstance(val, str) or not val.strip():
        raise ValueError(f"Missing required string arg '{key}'.")
    return val.strip()


def _validate_args(cfg):
    if not isinstance(cfg, dict):
        raise ValueError("Workflow Args must be a JSON object.")

    name = _require_str(cfg, "name")
    if not SAFE_PLUGIN_NAME_RE.match(name) or ".." in name:
        raise ValueError(
            f"Invalid plugin name {name!r}: must match ^[a-z0-9][a-z0-9._-]*$ without '..'."
        )

    display_name = _require_str(cfg, "display_name")
    description = _require_str(cfg, "description")

    category = cfg.get("category", "ai-provider")
    if category not in ("ai-provider", "functional"):
        raise ValueError(f"Invalid category {category!r}: expected 'ai-provider' or 'functional'.")

    overwrite = bool(cfg.get("overwrite", False))
    if not overwrite and os.path.exists(os.path.join("plugins", name)):
        raise ValueError(
            f"Plugin directory 'plugins/{name}' already exists. Pass overwrite=true to update it."
        )

    author = str(cfg.get("author", "unoxen")).strip() or "unoxen"
    homepage = str(cfg.get("homepage", "https://github.com/unoxen/repo-nexus")).strip()

    instruction_file = cfg.get("instruction_file")
    skill_dir = cfg.get("skill_dir")
    hooks_file = cfg.get("hooks_file")
    hooks_mode = cfg.get("hooks_mode", "standalone")
    hooks_style = cfg.get("hooks_style", "envelope")
    hooks_version = cfg.get("hooks_version")
    hooks_events = cfg.get("hooks_events", DEFAULT_HOOKS_EVENTS)
    ignore_file = cfg.get("ignore_file")
    ignore_comment = cfg.get("ignore_comment")
    ignore_message = cfg.get("ignore_message")
    frontmatter_instruction_file = cfg.get("frontmatter_instruction_file")

    if category == "ai-provider":
        instruction_file = _validate_rel_path("instruction_file", instruction_file)
        if instruction_file == "AGENTS.md":
            raise ValueError(
                "instruction_file must NOT be 'AGENTS.md': lib/ai.sh cleans disabled plugins' "
                "instruction_file, which would break the core AGENTS.md fallback."
            )
        skill_dir = _validate_rel_path("skill_dir", skill_dir)
    else:
        if instruction_file:
            instruction_file = _validate_rel_path("instruction_file", instruction_file)
            if instruction_file == "AGENTS.md":
                raise ValueError("instruction_file must NOT be 'AGENTS.md'.")
        if skill_dir:
            skill_dir = _validate_rel_path("skill_dir", skill_dir)

    if hooks_file:
        hooks_file = _validate_rel_path("hooks_file", hooks_file)
        if hooks_mode not in ("standalone", "merge_settings"):
            raise ValueError(f"Invalid hooks_mode {hooks_mode!r}: expected 'standalone' or 'merge_settings'.")
        if hooks_style not in ("envelope", "flat", "dual_command"):
            raise ValueError(f"Invalid hooks_style {hooks_style!r}: expected 'envelope', 'flat', or 'dual_command'.")
        if hooks_version is not None and not str(hooks_version).strip():
            hooks_version = None

    if ignore_file:
        ignore_file = _validate_rel_path("ignore_file", ignore_file)
    if frontmatter_instruction_file:
        frontmatter_instruction_file = _validate_rel_path(
            "frontmatter_instruction_file", frontmatter_instruction_file
        )

    return {
        "name": name,
        "display_name": display_name,
        "description": description,
        "category": category,
        "author": author,
        "homepage": homepage,
        "version": _read_repo_version(),
        "instruction_file": instruction_file,
        "skill_dir": skill_dir,
        "hooks_file": hooks_file,
        "hooks_mode": hooks_mode,
        "hooks_style": hooks_style,
        "hooks_version": hooks_version,
        "hooks_events": hooks_events,
        "ignore_file": ignore_file,
        "ignore_comment": ignore_comment,
        "ignore_message": ignore_message,
        "frontmatter_instruction_file": frontmatter_instruction_file,
        "spec": str(cfg.get("spec", "")).strip(),
        "config_defaults": cfg.get("config_defaults") or {},
        "config_descriptions": cfg.get("config_descriptions") or {},
        "extra_notes": str(cfg.get("extra_notes", "")).strip(),
        "update_docs": bool(cfg.get("update_docs", True)),
        "run_full_tests": bool(cfg.get("run_full_tests", True)),
        "overwrite": overwrite,
    }


def _build_manifest_yaml(p):
    lines = [
        f"name: {p['name']}",
        f"version: {p['version']}",
        f"description: {p['description']}",
        f"author: {p['author']}",
        f"homepage: {p['homepage']}",
    ]
    if p["instruction_file"]:
        lines.append(f"instruction_file: {p['instruction_file']}")
    if p["skill_dir"]:
        lines.append(f"skill_dir: {p['skill_dir']}")
    if p["hooks_file"]:
        lines.append(f"hooks_file: {p['hooks_file']}")
        lines.append(f"hooks_mode: {p['hooks_mode']}")
        lines.append(f"hooks_style: {p['hooks_style']}")
        if p["hooks_version"] is not None:
            lines.append(f"hooks_version: {p['hooks_version']}")
        lines.append(f'hooks_events: "{p["hooks_events"]}"')
    if p["ignore_file"]:
        lines.append(f"ignore_file: {p['ignore_file']}")
        if p["ignore_comment"]:
            lines.append(f'ignore_comment: "{p["ignore_comment"]}"')
        if p["ignore_message"]:
            lines.append(f'ignore_message: "{p["ignore_message"]}"')

    lines.append("")
    if p["category"] == "ai-provider":
        lines.append("config_defaults:")
        lines.append("  skills: true")
        for k, v in p["config_defaults"].items():
            if k != "skills":
                lines.append(f"  {k}: {json.dumps(v) if isinstance(v, (bool, int, float)) else v}")
        lines.append("")
        lines.append("config_descriptions:")
        lines.append('  skills: "true|false        (generate user skills in {skill_dir})"')
        if p["hooks_file"]:
            lines.append('  hooks: "event map         (configure AI provider lifecycle hooks, e.g. SessionStart)"')
        for k, v in p["config_descriptions"].items():
            if k not in ("skills", "hooks"):
                lines.append(f'  {k}: "{v}"')
        lines.append("")
        lines.append("instructions:")
        lines.append(
            f"  - instructions/rnex-{p['name']}-integration.md: "
            f".rnex/plugins/{p['name']}/instructions/rnex-{p['name']}-integration.md"
        )
    else:
        if p["config_defaults"]:
            lines.append("config_defaults:")
            for k, v in p["config_defaults"].items():
                lines.append(f"  {k}: {json.dumps(v) if isinstance(v, (bool, int, float)) else v}")
            lines.append("")
        if p["config_descriptions"]:
            lines.append("config_descriptions:")
            for k, v in p["config_descriptions"].items():
                lines.append(f'  {k}: "{v}"')
            lines.append("")
    return "\n".join(lines)


def _skill_pointer_format(skill_dir):
    if not skill_dir:
        return ""
    if "rules" in skill_dir:
        return f"{skill_dir}/rnex-<name>.md"
    return f"{skill_dir}/rnex-<name>/SKILL.md"


def _build_plugin_prompt(p):
    name = p["name"]
    display = p["display_name"]
    manifest_yaml = _build_manifest_yaml(p)
    extra_block = f"\nAdditional requirements / notes:\n{p['extra_notes']}\n" if p["extra_notes"] else ""

    if p["category"] == "ai-provider":
        skill_fmt = _skill_pointer_format(p["skill_dir"])
        hooks_note = (
            f"Opt-in lifecycle hooks projected into `{p['hooks_file']}` "
            f"(`hooks_mode: {p['hooks_mode']}`, `hooks_style: {p['hooks_style']}`)."
            if p["hooks_file"]
            else "No lifecycle hooks file declared."
        )
        frontmatter_note = (
            f"This provider also requires a frontmatter-guided instruction file `{p['frontmatter_instruction_file']}`: "
            "inspect `plugins/cursor/hooks/after_sync.sh` and `plugins/cursor/hooks/before_plugin_disable.sh` and mirror that pattern."
            if p["frontmatter_instruction_file"]
            else "Do NOT add a `hooks/` directory or `plugin.sh` — use Repo Nexus's single manifest-driven provider interface (`lib/sdk/provider.sh`)."
        )
        return f"""You are the Plugin Author for Repo Nexus (`rnex`).
Create ONLY files under `plugins/{name}/` (do NOT touch `rnex`, `lib/`, `docs/`, `templates/`, or `README.md`).
First read `plugins/codex/plugin.yaml`, `plugins/codex/instructions/rnex-codex-integration.md`, `plugins/codex/README.md`, `plugins/codex/tests/test_plugin.sh`, and `plugins/copilot/README.md` for exact style parity, then create the plugin files below with LF line endings:

1. `plugins/{name}/plugin.yaml`:
```yaml
{manifest_yaml}
```
{frontmatter_note}

2. `plugins/{name}/instructions/rnex-{name}-integration.md`:
Follow `plugins/codex/instructions/rnex-codex-integration.md`:
- Heading: `# {display} Integration for Repo Nexus`
- Explain that the workspace has the Repo Nexus `{name}` plugin enabled.
- Operating Principles:
  - **{display} Instructions (`{p['instruction_file']}`)**: Synthesizes workspace routing protocol between `<!-- REPO-NEXUS:START -->` and `<!-- REPO-NEXUS:END -->`, preserving any manual user instructions outside those markers.
  - **User Skills (`{skill_fmt}`)**: Zero-logic user skill pointers linking directly to core skills (`.rnex/skills/`) and active plugins' skills (`.rnex/plugins/<name>/skills/`).
  - **Decoupled Cross-Plugin Discovery**: The `{name}` provider discovers and registers user skills from whatever Repo Nexus plugins are currently active.

3. `plugins/{name}/README.md`:
Follow `plugins/codex/README.md` and `plugins/copilot/README.md`:
- Capabilities: Instructions Integration (`{p['instruction_file']}`), User Skills Generation (`{skill_fmt}`), {hooks_note}
- Usage (`rnex plugin enable {name}`, `rnex.yaml` / `.local.rnex.yaml` snippet)
- Options table (`skills`, {"`hooks`, " if p['hooks_file'] else ""}`enabled`).

4. `plugins/{name}/tests/test_plugin.sh` (must be `chmod +x`):
Follow `plugins/codex/tests/test_plugin.sh` and `plugins/copilot/tests/test_plugin.sh` strictly:
- Pure POSIX `/bin/sh` with `#!/bin/sh` and `# shellcheck shell=sh`. Zero bashisms.
- Completely self-contained: MUST NOT source `lib/`, `test_helper.sh`, or any other plugin.
- Implement `_t_finish` writing `$TEST_METRICS_FILE` identically to `plugins/codex/tests/test_plugin.sh`.
- Test 1: verify `name={name}`, `instruction_file={p['instruction_file']}`, `skill_dir={p['skill_dir']}`{f", hooks_file={p['hooks_file']}, hooks_mode={p['hooks_mode']}, hooks_style={p['hooks_style']}" if p['hooks_file'] else ""}{f", hooks_version={p['hooks_version']}" if p['hooks_version'] is not None else ""}{f", ignore_file={p['ignore_file']}" if p['ignore_file'] else ""}, `config_defaults.skills: true` present, and no deprecated keys (`^(plugin_id|skills_dir|instructions_file|extra_ignore):`).
- Test 2: verify `instructions/rnex-{name}-integration.md` exists and is non-empty, `plugin.yaml` references it, and neither file contains CRLF (`\\r`).
{extra_block}
Run `sh plugins/{name}/tests/test_plugin.sh` and `sh scripts/check-test-isolation.sh --strict` to confirm the new plugin tests pass.
Return the list of created files and a concise summary via `finish`.
"""

    spec_block = p["spec"] or "Implement the functional plugin following CONTRIBUTION.md and existing plugins (`plugins/vscode/`, `plugins/llm-wiki/`)."
    return f"""You are the Plugin Author for Repo Nexus (`rnex`).
Create ONLY files under `plugins/{name}/` (do NOT touch `rnex`, `lib/`, `docs/`, `templates/`, or `README.md`).
First read `CONTRIBUTION.md`, `plugins/vscode/plugin.yaml`, `plugins/vscode/plugin.sh`, `plugins/vscode/tests/test_plugin.sh`, and `plugins/llm-wiki/plugin.yaml` to match all Repo Nexus plugin contracts.

Target plugin:
- Name: `{name}` (`{display}`)
- Version: `{p['version']}` (matches `package.json`)
- Description: `{p['description']}`
- Author: `{p['author']}`
- Homepage: `{p['homepage']}`

Base manifest starter:
```yaml
{manifest_yaml}
```

Specification:
{spec_block}
{extra_block}

Strict requirements:
- Pure POSIX `/bin/sh` (`#!/bin/sh` + `# shellcheck shell=sh`) for all `.sh` files; zero bashisms, zero external runtime dependencies (no Python/Node.js in plugin runtime scripts).
- LF line endings on all files; `chmod +x` on `tests/test_plugin.sh` and any executable `plugin.sh`, `commands/*.sh`, `hooks/*.sh`.
- Self-contained `plugins/{name}/tests/test_plugin.sh` that writes `$TEST_METRICS_FILE` in `_t_finish` and NEVER imports `lib/`, `test_helper.sh`, or other plugins.
- Create `plugins/{name}/README.md` documenting capabilities, usage, and configuration options.
- Verify with `sh plugins/{name}/tests/test_plugin.sh` and `sh scripts/check-test-isolation.sh --strict`.

Return the list of created files and a concise summary via `finish`.
"""


def _build_docs_prompt(p):
    name = p["name"]
    display = p["display_name"]
    category = p["category"]
    instr = p["instruction_file"]
    skill_dir = p["skill_dir"]
    hooks_file = p["hooks_file"]
    skill_fmt = _skill_pointer_format(skill_dir)
    sidebar_label = f"{display} ({instr})" if instr else display
    extra_block = f"\nAdditional notes:\n{p['extra_notes']}\n" if p["extra_notes"] else ""

    provider_updates = ""
    if category == "ai-provider":
        provider_updates = f"""
3. `docs/documentation/plugin-ecosystem.md`:
   - In the "User Skills" bullet, include `{name}` in the provider plugins list and `{skill_dir}/` in the matching skill/rule directories list.
   - In the "Built-In Plugins Catalog" table, add a row for `{name}` linking to `../plugins/{name}`.

4. `docs/documentation/configuration.md`:
   - Under `plugins:` in the YAML example, add a `{name}:` block (`enabled: false`, `skills: true`{", `hooks.SessionStart: [\"rnex sync --quiet\"]`" if hooks_file else ""}).
   - {f"In the `plugins.<name>.hooks` table row description, add `{hooks_file}` to the list of provider manifests." if hooks_file else "Keep `plugins.<name>.hooks` accurate."}

5. `docs/documentation/workspace-lifecycle.md`:
   - In the `rnex init` Options table, add a `--{name}` row (`Enable {display} plugin (`{instr}`, `{skill_dir}/`).`).

6. `docs/documentation/architecture.md`:
   - Under "Non-Destructive Delimited Merging & Permanent Routing", add `{instr}` to the list of developer instruction files.

7. `docs/reference/cli.md`:
   - Under `rnex init`, add `* `--{name}`: Enable {display} plugin (`{instr}`, `{skill_dir}/`).`.

8. `docs/reference/environment.md`:
   - In the workspace layout tree, add `{instr}` alongside the other provider routing files.

9. `docs/faq/general.md`:
   - Add `{name}` to the list of provider plugins in the opt-in AI projection answer.

10. `README.md`:
    - Add `{display}` (or short name matching siblings) to the Plugins Guide summary line.

11. `templates/rnex.example.yaml`:
    - Add a `{name}:` example block under `plugins:` matching sibling disabled providers.

12. `editors/vscode/schemas/rnex.schema.json`:
    - Add `"{name}": {{ "$ref": "#/definitions/aiProviderPlugin" }}` under `properties.plugins.properties`.
"""
    else:
        provider_updates = f"""
3. `docs/documentation/plugin-ecosystem.md`:
   - Add a row for `{name}` in the "Built-In Plugins Catalog" table linking to `../plugins/{name}`.

4. `docs/documentation/configuration.md`:
   - Add a `{name}:` example block under `plugins:` showing its configuration options.

5. `docs/documentation/workspace-lifecycle.md` and `docs/reference/cli.md`:
   - Add `--{name}` under `rnex init` options.

6. `README.md` and `templates/rnex.example.yaml`:
   - Mention `{name}` in the Plugins Guide summary line and add an example block under `plugins:` in `templates/rnex.example.yaml`.
"""

    return f"""You are the Documentation & Template Author for Repo Nexus (`rnex`).
Update ONLY documentation and template files (do NOT touch `plugins/{name}/`, `rnex`, or `lib/`).
Read each target file before editing so every edit matches existing formatting and conventions.

1. Create `docs/plugins/{name}.md` matching sibling guides (`docs/plugins/codex.md` for AI providers, or `docs/plugins/vscode.md` for functional plugins):
   - Frontmatter: `title: {display} Plugin`, `description: {p['description']}`
   - Document capabilities ({f"`{instr}`, `{skill_fmt}`" if category == "ai-provider" else p["description"]}{f", opt-in `{hooks_file}`" if hooks_file else ""}), enabling (`rnex plugin enable {name}`, `--local`, `rnex init --{name}`), configuration options, directory structure, and accurate disabling/pruning behavior (for AI providers: removes generated `{skill_dir}/rnex-*` pointers, removes managed hooks `{hooks_file or 'if configured'}`, removes the managed routing block from `{instr}` while preserving custom user content outside markers and restoring `AGENTS.md` when no other provider plugins remain enabled).

2. `docs/.vitepress/config.mts`:
   - Under `nav` -> `Plugins` items, add `{{ text: '{display}', link: '/plugins/{name}' }}`.
   - Under `sidebar` -> `Plugins` items, add `{{ text: '{sidebar_label}', link: '/plugins/{name}' }}`.
{provider_updates}{extra_block}
Return the list of created/updated files and a concise summary via `finish`.
"""


def _build_verify_prompt(p):
    name = p["name"]
    version = p["version"]
    instr = p["instruction_file"]
    skill_dir = p["skill_dir"]
    hooks_file = p["hooks_file"]
    ignore_file = p["ignore_file"]
    e2e_checks = [
        f"`git init -q` in temp dir, run `RNEX_BIN init -y --{name}`",
        f"Verify `rnex.yaml` exists and `RNEX_BIN plugin info {name}` & `RNEX_BIN plugin list` report `{name}` at version `{version}`",
    ]
    if instr:
        e2e_checks.append(f"Verify `{instr}` exists and contains `REPO-NEXUS:START` and `REPO-NEXUS:END`")
    if skill_dir:
        sample_skill = (
            f"{skill_dir}/rnex-clone-sync.md"
            if "rules" in skill_dir
            else f"{skill_dir}/rnex-clone-sync/SKILL.md"
        )
        e2e_checks.append(f"Verify `{sample_skill}` exists")
    if ignore_file:
        e2e_checks.append(f"Verify `{ignore_file}` exists and contains `!repos/*`")
    if hooks_file:
        e2e_checks.append(
            f"Add `hooks:` -> `SessionStart:` -> `[\"rnex sync --quiet\"]` under `plugins.{name}` in `rnex.yaml`, "
            f"run `RNEX_BIN sync -y`, verify `{hooks_file}` exists and parses cleanly with `python3 -m json.tool`"
        )
    e2e_checks.append(
        f"Run `RNEX_BIN plugin disable {name}` and verify managed artifacts (`{skill_dir or 'plugin scope'}`, "
        f"`{hooks_file or 'hooks'}`, `{instr or 'output'}`) are cleanly removed"
        + (" and `AGENTS.md` is restored" if instr else "")
    )
    if instr:
        e2e_checks.append(
            f"Verify custom `{instr}` preservation: write `# Custom Notes` to `{instr}`, enable `{name}`, "
            f"confirm both `# Custom Notes` and `REPO-NEXUS:START` exist, disable `{name}`, confirm `{instr}` "
            f"retains `# Custom Notes` without `REPO-NEXUS:START`"
        )

    e2e_text = "\n   - ".join(e2e_checks)
    full_test_block = (
        "   - `./tests/test_cli.sh`\n5. VitePress docs build:\n   - `npm run docs:build`"
        if p["run_full_tests"]
        else "   - (Full suite skipped because run_full_tests=false)"
    )

    return f"""You are the Verification Engineer for Repo Nexus (`rnex`).
Run all verification checks below and report exact observed pass/fail output. Do NOT modify project files (only use `/tmp` via `mktemp -d` for E2E checks and clean up afterwards).

Checks to run:
1. Syntax check & ShellCheck availability:
   - Run `sh -n` on all `.sh` files under `plugins/{name}/`.
   - Check `command -v shellcheck`. If installed, run `shellcheck -s sh` on all `.sh` files under `plugins/{name}/`. If not installed, note explicitly that `shellcheck` is not installed on PATH.
2. Test isolation & schema validation:
   - `sh scripts/check-test-isolation.sh --strict`
   - `node editors/vscode/scripts/validate-example-schema.mjs`
3. Plugin & CLI test suites:
   - `sh plugins/{name}/tests/test_plugin.sh`
   - `./tests/test_cli.sh --module plugin-{name}`
{full_test_block}
4. Real E2E `{name}` lifecycle test in a temporary directory (`mktemp -d`, deleted via trap on exit):
   - {e2e_text}
6. Scope check:
   - `git status -s` and `git diff --name-only` — confirm zero edits to `rnex` or `lib/` and no stray temp files.

Return structured JSON via `finish`:
- `passed`: boolean (true only if all required checks pass)
- `summary`: concise summary of observed results
- `issues`: list of strings describing any failures (empty list if none)
"""


def _build_review_prompt(p):
    name = p["name"]
    version = p["version"]
    return f"""You are the Code Reviewer for Repo Nexus (`rnex`).
Inspect `git status -s`, `git diff`, and all files under `plugins/{name}/`{" and `docs/plugins/" + name + ".md`" if p["update_docs"] else ""} against `AGENTS.md`, `CONTRIBUTION.md`, and sibling plugins.

Check:
1. Pure POSIX `/bin/sh` compliance on all `.sh` files under `plugins/{name}/` (zero bashisms, proper quoting, executable bit on `tests/test_plugin.sh`, LF endings, isolated from `lib/` and other plugins).
2. Manifest compliance in `plugins/{name}/plugin.yaml`: `name: {name}`, `version: {version}` (matches `package.json`), no deprecated keys, single manifest-driven provider interface used cleanly without unnecessary boilerplate.
3. Zero modifications to `rnex` or `lib/`.
4. Documentation & template consistency (if `update_docs=True`): accurate paths, accurate disable/cleanup semantics, valid relative links, LF endings.

Return structured JSON via `finish`:
- `passed`: boolean (true if no issues found)
- `summary`: concise review summary
- `issues`: list of strings describing any issues to fix (empty list if none)
"""


RESULT_SCHEMA = {
    "type": "object",
    "properties": {
        "passed": {"type": "boolean"},
        "summary": {"type": "string"},
        "issues": {"type": "array", "items": {"type": "string"}},
    },
    "required": ["passed", "summary", "issues"],
}

AUTHOR_SCHEMA = {
    "type": "object",
    "properties": {
        "files": {"type": "array", "items": {"type": "string"}},
        "summary": {"type": "string"},
    },
    "required": ["files", "summary"],
}

plugin_cfg = _validate_args(args)
plugin_name = plugin_cfg["name"]
log(
    f"Adding Repo Nexus plugin '{plugin_name}' ({plugin_cfg['display_name']}, "
    f"category={plugin_cfg['category']}, version={plugin_cfg['version']})"
)

phase(f"Author plugin '{plugin_name}' and docs")
author_jobs = [("Plugin author", _build_plugin_prompt(plugin_cfg))]
if plugin_cfg["update_docs"]:
    author_jobs.append(("Documentation & template author", _build_docs_prompt(plugin_cfg)))

author_results = await parallel(
    author_jobs,
    lambda item: agent(
        item[1],
        schema=AUTHOR_SCHEMA,
        role=item[0],
    ),
)
for res in author_results:
    log("Authored:", res["summary"], "| Files:", ", ".join(res["files"]))

phase(f"Verify and review plugin '{plugin_name}'")
verify_res, review_res = await parallel(
    [
        ("Verifier", _build_verify_prompt(plugin_cfg)),
        ("Reviewer", _build_review_prompt(plugin_cfg)),
    ],
    lambda item: agent(
        item[1],
        schema=RESULT_SCHEMA,
        role=item[0],
    ),
)
log("Verify passed:", verify_res["passed"], "-", verify_res["summary"])
log("Review passed:", review_res["passed"], "-", review_res["summary"])

all_issues = list(verify_res.get("issues", [])) + list(review_res.get("issues", []))
if not verify_res["passed"] or not review_res["passed"] or all_issues:
    phase(f"Fix and re-verify plugin '{plugin_name}'")
    issues_text = "\n".join(f"- {issue}" for issue in all_issues)
    fix_res = await agent(
        f"""Fix all issues found during verification and review for plugin `{plugin_name}`, then re-run:
- `sh scripts/check-test-isolation.sh --strict`
- `sh plugins/{plugin_name}/tests/test_plugin.sh`
- `./tests/test_cli.sh`
- `npm run docs:build` (if docs were updated)

Do NOT modify `rnex` or `lib/`.

Issues to resolve:
{issues_text}

Verify summary: {verify_res['summary']}
Review summary: {review_res['summary']}
""",
        schema=RESULT_SCHEMA,
        role="Fixer",
    )
    log("Fix passed:", fix_res["passed"], "-", fix_res["summary"])
    if not fix_res["passed"]:
        raise RuntimeError(f"Fixer reported remaining issues: {fix_res['issues']}")

log(f"Workflow complete for plugin '{plugin_name}'.")
