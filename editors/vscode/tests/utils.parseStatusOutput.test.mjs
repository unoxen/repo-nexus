import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';

const require = createRequire(import.meta.url);
const {
  parseVersionOutput,
  parseStatusOutput,
  parseLocalDisabledRepos,
  parseRepoCustomPaths,
} = require('../.test-dist/utils/parseStatusOutput.js');

describe('utils/parseStatusOutput', () => {
  it('parses rnex --version output', () => {
    assert.equal(parseVersionOutput('rnex 0.10.20\n'), '0.10.20');
    assert.equal(parseVersionOutput('\x1b[32mrnex 1.2.3\x1b[0m\n'), '1.2.3');
  });

  it('parses full rnex status output including ANSI codes, repos, and plugins', () => {
    const sample = [
      '\x1b[0;34mRepo Nexus Workspace Status\x1b[0m',
      '\x1b[1mConfiguration:\x1b[0m',
      '  \x1b[0;32m●\x1b[0m Repo Config:   /ws/rnex.yaml \x1b[2m(loaded)\x1b[0m',
      '  \x1b[0;32m●\x1b[0m Local Config:  /ws/.local.rnex.yaml \x1b[2m(loaded, overrides repo config)\x1b[0m',
      '  \x1b[2m●\x1b[0m Repos Dir:     /ws/repos',
      '  \x1b[1;33m!\x1b[0m Sync Stamp:    workspace out of sync with configuration (run "rnex sync")',
      '\x1b[1mActive Plugins:\x1b[0m',
      '  \x1b[0;32m●\x1b[0m vscode             \x1b[2m(v0.10.20)\x1b[0m - Generate VS Code workspace',
      '    \x1b[2mScoped directory: .rnex/plugins/vscode\x1b[0m',
      '  \x1b[2m○\x1b[0m claude             \x1b[2m[disabled locally]\x1b[0m',
      '  \x1b[0;31m✗\x1b[0m custom-missing     \x1b[0;31mMISSING\x1b[0m',
      '\x1b[1mMember Repositories:\x1b[0m',
      '  \x1b[0;32m●\x1b[0m backend            \x1b[0;36m[main]\x1b[0m - git@github.com:org/backend.git',
      '  \x1b[0;32m●\x1b[0m contracts          \x1b[0;36m[v2]\x1b[0m \x1b[1;33m[readonly]\x1b[0m - git@github.com:org/contracts.git',
      '  \x1b[0;31m✗\x1b[0m frontend           \x1b[0;31m[missing — run "rnex clone"]\x1b[0m - https://github.com/org/frontend.git',
      '  \x1b[2m○\x1b[0m legacy             \x1b[2m[disabled]\x1b[0m - git@github.com:org/legacy.git',
    ].join('\n');

    const parsed = parseStatusOutput(sample, '/ws');
    assert.equal(parsed.manifestPath, '/ws/rnex.yaml');
    assert.equal(parsed.localManifestExists, true);
    assert.equal(parsed.reposDir, '/ws/repos');
    assert.equal(parsed.syncOutOfDate, true);
    assert.equal(parsed.plugins.length, 3);
    assert.equal(parsed.plugins[0].scopedDir, '.rnex/plugins/vscode');
    assert.equal(parsed.plugins[1].disabledLocally, true);
    assert.equal(parsed.plugins[2].missing, true);
    assert.deepEqual(
      parsed.repos.map((r) => ({ name: r.name, state: r.state, branch: r.branch, readonly: r.readonly })),
      [
        { name: 'backend', state: 'cloned', branch: 'main', readonly: false },
        { name: 'contracts', state: 'cloned', branch: 'v2', readonly: true },
        { name: 'frontend', state: 'uncloned', branch: undefined, readonly: false },
        { name: 'legacy', state: 'disabled', branch: undefined, readonly: false },
      ],
    );
  });

  it('parses local disabled repos, custom paths, missing AI context, and redacts URL credentials', () => {
    const disabled = parseLocalDisabledRepos('repos:\n  legacy:\n    enabled: false\n  active-one:\n    enabled: true\n');
    assert.equal(disabled.has('legacy'), true);
    assert.equal(disabled.has('active-one'), false);

    const customPaths = parseRepoCustomPaths('repos:\n  custom-svc:\n    path: services/custom-svc\n');
    const statusOut = [
      'Configuration:',
      '  ● Repo Config:   /ws/rnex.yaml (loaded)',
      '  ● Repos Dir:     alt-repos',
      'Workspace AI Context (Routing):',
      '  ✗ .rnex/ai-instructions.md (compiled AI instructions — MISSING; run "rnex sync" to create)',
      'Member Repositories:',
      '  ● custom-svc [main] - https://user:pw@example.invalid/org/custom.git',
    ].join('\n');

    const parsed = parseStatusOutput(statusOut, '/ws', customPaths);
    assert.equal(parsed.missingAiContext, true);
    assert.equal(parsed.repos[0].localPath, '/ws/services/custom-svc');
    assert.equal(parsed.repos[0].url, 'https://***@example.invalid/org/custom.git');
  });
});
