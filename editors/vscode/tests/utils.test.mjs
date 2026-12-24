import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import { loadSrcModule } from './helpers/testHarness.mjs';

const { createDebounced } = loadSrcModule('utils/debounce.ts');
const {
  validateCliPath,
  validateRepoName,
  validateGitUrl,
  validateBranchName,
  validateCliArgs,
  stripAnsi,
  sanitizeForLog,
  redactUrlCredentials,
} = loadSrcModule('utils/sanitizeCliArg.ts');
const {
  parseVersionOutput,
  parseStatusOutput,
  parseLocalDisabledRepos,
  parseRepoCustomPaths,
} = loadSrcModule('utils/parseStatusOutput.ts');
const {
  formatStatusBarPresentation,
  formatRepoDescription,
  getRepoContextValue,
} = loadSrcModule('helpers/formatStatusBadge.ts');
const { resolveWorkspaceRoot } = loadSrcModule('helpers/resolveWorkspaceRoot.ts');
const { DEFAULT_CONFIG } = loadSrcModule('config/ConfigService.ts');

describe('utils/debounce', () => {
  it('coalesces rapid calls and supports cancel/flush', async () => {
    const calls = [];
    const fn = createDebounced((val) => calls.push(val), 25);

    fn('a');
    fn('b');
    fn('c');
    assert.deepEqual(calls, []);

    await new Promise((r) => setTimeout(r, 45));
    assert.deepEqual(calls, ['c']);

    fn('d');
    fn.cancel();
    await new Promise((r) => setTimeout(r, 45));
    assert.deepEqual(calls, ['c']);

    fn('e');
    fn.flush();
    assert.deepEqual(calls, ['c', 'e']);
  });
});

describe('utils/sanitizeCliArg', () => {
  it('validates cliPath and rejects traversal and shell metacharacters', () => {
    assert.equal(validateCliPath('rnex'), 'rnex');
    assert.equal(validateCliPath(' /usr/local/bin/rnex '), '/usr/local/bin/rnex');

    assert.throws(() => validateCliPath(''), /must not be empty/);
    assert.throws(() => validateCliPath('rnex; rm -rf /'), /shell metacharacters/);
    assert.throws(() => validateCliPath('rnex | cat'), /shell metacharacters/);
    assert.throws(() => validateCliPath('$(whoami)'), /shell metacharacters/);
    assert.throws(() => validateCliPath('../bin/rnex'), /traversal/);
    assert.throws(() => validateCliPath('./rnex'), /relative paths with separators/);
    assert.throws(() => validateCliPath('bin/rnex'), /relative paths with separators/);
    assert.throws(() => validateCliPath('rnex\x00evil'), /control characters/);
  });

  it('validates repo names matching rnex safe identifier rules', () => {
    assert.equal(validateRepoName('backend-api'), 'backend-api');
    assert.equal(validateRepoName('service_v2.0'), 'service_v2.0');

    assert.throws(() => validateRepoName(''), /must not be empty/);
    assert.throws(() => validateRepoName('-leading-dash'), /Invalid repository name/);
    assert.throws(() => validateRepoName('../escape'), /Invalid repository name/);
    assert.throws(() => validateRepoName('a/b'), /Invalid repository name/);
    assert.throws(() => validateRepoName('a..b'), /Invalid repository name/);
  });

  it('validates Git URLs and rejects option injection and traversal', () => {
    assert.equal(
      validateGitUrl('git@github.com:org/repo.git'),
      'git@github.com:org/repo.git',
    );
    assert.equal(
      validateGitUrl('https://github.com/org/repo.git'),
      'https://github.com/org/repo.git',
    );
    assert.equal(validateGitUrl('/tmp/local-repo'), '/tmp/local-repo');

    assert.throws(() => validateGitUrl('--upload-pack=evil'), /must not start with "-"/);
    assert.throws(() => validateGitUrl('https://github.com/org/repo extra'), /whitespace/);
    assert.throws(() => validateGitUrl('../escape/repo'), /traversal/);
    assert.throws(() => validateGitUrl('not a url'), /whitespace/);
  });

  it('validates branch names and cli args', () => {
    assert.equal(validateBranchName('feature/vscode-ext'), 'feature/vscode-ext');
    assert.throws(() => validateBranchName('-bad'), /Invalid Git branch/);
    assert.throws(() => validateBranchName('a..b'), /Invalid Git branch/);

    assert.deepEqual(validateCliArgs(['status']), ['status']);
    assert.throws(() => validateCliArgs(['ok', 'bad\0arg']), /null bytes/);
  });

  it('strips ANSI and redacts secrets from logs', () => {
    assert.equal(stripAnsi('\x1b[0;32m[✓]\x1b[0m OK'), '[✓] OK');
    const safe = sanitizeForLog(
      'Cloning https://alice:s3cr3t@github.com/org/repo.git with Bearer eyJabc.def GITHUB_TOKEN=ghp_12345',
    );
    assert.doesNotMatch(safe, /s3cr3t/);
    assert.doesNotMatch(safe, /eyJabc/);
    assert.doesNotMatch(safe, /ghp_12345/);
    assert.match(safe, /https:\/\/\*\*\*@github\.com/);
    assert.match(safe, /Bearer \[REDACTED\]/);
    assert.match(safe, /GITHUB_TOKEN=\[REDACTED\]/);
    assert.equal(
      redactUrlCredentials('https://alice:secret@github.com/org/repo.git'),
      'https://***@github.com/org/repo.git',
    );
  });
});

describe('utils/parseStatusOutput', () => {
  it('parses rnex --version output', () => {
    assert.equal(parseVersionOutput('rnex 0.10.20\n'), '0.10.20');
    assert.equal(parseVersionOutput('\x1b[32mrnex 1.2.3\x1b[0m\n'), '1.2.3');
  });

  it('parses full rnex status output including ANSI codes, repos, and plugins', () => {
    const sample = [
      '',
      '\x1b[0;34mRepo Nexus Workspace Status\x1b[0m',
      '============================',
      '',
      '\x1b[1mConfiguration:\x1b[0m',
      '  \x1b[0;32m●\x1b[0m Repo Config:   /ws/rnex.yaml \x1b[2m(loaded)\x1b[0m',
      '  \x1b[0;32m●\x1b[0m Local Config:  /ws/.local.rnex.yaml \x1b[2m(loaded, overrides repo config)\x1b[0m',
      '  \x1b[2m●\x1b[0m Repos Dir:     /ws/repos',
      '  \x1b[1;33m!\x1b[0m Sync Stamp:    workspace out of sync with configuration (run "rnex sync")',
      '',
      '\x1b[1mActive Plugins:\x1b[0m',
      '  \x1b[0;32m●\x1b[0m vscode             \x1b[2m(v0.10.20)\x1b[0m - Generate VS Code workspace',
      '    \x1b[2mScoped directory: .rnex/plugins/vscode\x1b[0m',
      '  \x1b[2m○\x1b[0m claude             \x1b[2m[disabled locally]\x1b[0m',
      '  \x1b[0;31m✗\x1b[0m custom-missing     \x1b[0;31mMISSING\x1b[0m',
      '',
      '\x1b[1mMember Repositories:\x1b[0m',
      '  \x1b[0;32m●\x1b[0m backend            \x1b[0;36m[main]\x1b[0m - git@github.com:org/backend.git',
      '  \x1b[0;32m●\x1b[0m contracts          \x1b[0;36m[v2]\x1b[0m \x1b[1;33m[readonly]\x1b[0m - git@github.com:org/contracts.git',
      '  \x1b[0;31m✗\x1b[0m frontend           \x1b[0;31m[missing — run "rnex clone"]\x1b[0m - https://github.com/org/frontend.git',
      '  \x1b[2m○\x1b[0m legacy             \x1b[2m[disabled]\x1b[0m - git@github.com:org/legacy.git',
      '',
    ].join('\n');

    const parsed = parseStatusOutput(sample, '/ws');
    assert.equal(parsed.manifestPath, '/ws/rnex.yaml');
    assert.equal(parsed.localManifestExists, true);
    assert.equal(parsed.reposDir, '/ws/repos');
    assert.equal(parsed.syncOutOfDate, true);

    assert.equal(parsed.plugins.length, 3);
    assert.equal(parsed.plugins[0].name, 'vscode');
    assert.equal(parsed.plugins[0].version, '0.10.20');
    assert.equal(parsed.plugins[0].scopedDir, '.rnex/plugins/vscode');
    assert.equal(parsed.plugins[1].disabledLocally, true);
    assert.equal(parsed.plugins[2].missing, true);

    assert.equal(parsed.repos.length, 4);
    assert.deepEqual(
      parsed.repos.map((r) => ({
        name: r.name,
        state: r.state,
        branch: r.branch,
        readonly: r.readonly,
      })),
      [
        { name: 'backend', state: 'cloned', branch: 'main', readonly: false },
        { name: 'contracts', state: 'cloned', branch: 'v2', readonly: true },
        { name: 'frontend', state: 'uncloned', branch: undefined, readonly: false },
        { name: 'legacy', state: 'disabled', branch: undefined, readonly: false },
      ],
    );
  });

  it('parses locally disabled repos from .local.rnex.yaml', () => {
    const yaml = `
repos:
  legacy:
    enabled: false
  active-one:
    enabled: true
plugins:
  claude:
    enabled: false
`;
    const disabled = parseLocalDisabledRepos(yaml);
    assert.equal(disabled.has('legacy'), true);
    assert.equal(disabled.has('active-one'), false);
    assert.equal(disabled.has('claude'), false);
  });

  it('resolves custom repo paths, relative reposDir, missing AI context, and redacts parsed URLs', () => {
    const sharedYaml = `
repos:
  custom-svc:
    path: services/custom-svc
`;
    const customPaths = parseRepoCustomPaths(sharedYaml);
    assert.equal(customPaths.get('custom-svc'), 'services/custom-svc');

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

describe('helpers/formatStatusBadge & resolveWorkspaceRoot', () => {
  it('formats all 6 status bar states accurately', () => {
    const base = {
      localManifestExists: false,
      syncOutOfDate: false,
      repos: [],
      plugins: [],
      contextFiles: [],
      counts: { total: 4, active: 4, cloned: 4, uncloned: 0, disabled: 0, dirty: 0 },
      updatedAt: 0,
    };

    assert.equal(
      formatStatusBarPresentation({ ...base, state: 'no-workspace' }, DEFAULT_CONFIG).visible,
      false,
    );
    assert.equal(
      formatStatusBarPresentation({ ...base, state: 'cli-missing' }, DEFAULT_CONFIG).text,
      '$(warning) rnex: CLI missing',
    );
    assert.equal(
      formatStatusBarPresentation({ ...base, state: 'refreshing' }, DEFAULT_CONFIG).text,
      '$(sync~spin) rnex: syncing...',
    );
    assert.equal(
      formatStatusBarPresentation({ ...base, state: 'healthy' }, DEFAULT_CONFIG).text,
      '$(repo) rnex: 4/4 synced',
    );
    assert.equal(
      formatStatusBarPresentation(
        {
          ...base,
          state: 'healthy',
          counts: { total: 4, active: 3, cloned: 3, uncloned: 0, disabled: 1, dirty: 0 },
        },
        DEFAULT_CONFIG,
      ).text,
      '$(repo) rnex: 3/3 synced',
    );
    assert.equal(
      formatStatusBarPresentation(
        {
          ...base,
          state: 'attention',
          plugins: [{ name: 'missing-p', enabled: true, disabledLocally: false, missing: true }],
          counts: { total: 4, active: 4, cloned: 4, uncloned: 0, disabled: 0, dirty: 0 },
        },
        DEFAULT_CONFIG,
      ).text,
      '$(repo-force-push) rnex: 4/4 (missing plugin)',
    );
    assert.equal(
      formatStatusBarPresentation(
        {
          ...base,
          state: 'attention',
          counts: { total: 4, active: 4, cloned: 3, uncloned: 1, disabled: 0, dirty: 1 },
        },
        DEFAULT_CONFIG,
      ).text,
      '$(repo-force-push) rnex: 3/4 (1 uncloned, 1 dirty)',
    );
    assert.equal(
      formatStatusBarPresentation({ ...base, state: 'error', errorMessage: 'boom' }, DEFAULT_CONFIG)
        .text,
      '$(error) rnex: error',
    );
  });

  it('formats repo descriptions and context values', () => {
    const dirtyRepo = {
      name: 'api',
      state: 'dirty',
      enabled: true,
      disabledLocally: false,
      cloned: true,
      dirty: true,
      readonly: true,
      branch: 'main',
    };
    assert.equal(formatRepoDescription(dirtyRepo), 'dirty · main · readonly');
    assert.equal(getRepoContextValue(dirtyRepo), 'rnexRepo.dirty');

    const localDisabled = {
      name: 'legacy',
      state: 'disabled',
      enabled: false,
      disabledLocally: true,
      cloned: false,
      dirty: false,
      readonly: false,
    };
    assert.equal(formatRepoDescription(localDisabled), 'disabled (local)');
    assert.equal(getRepoContextValue(localDisabled), 'rnexRepo.disabled');
  });

  it('resolves workspace root directly or from parent directory', async () => {
    const files = new Set(['/projects/nexus/rnex.yaml']);
    const fakeFs = { exists: async (p) => files.has(p) };

    const direct = await resolveWorkspaceRoot(['/projects/nexus'], fakeFs);
    assert.deepEqual(direct, {
      workspaceRoot: '/projects/nexus',
      manifestPath: '/projects/nexus/rnex.yaml',
    });

    const nested = await resolveWorkspaceRoot(['/projects/nexus/repos/backend'], fakeFs);
    assert.deepEqual(nested, {
      workspaceRoot: '/projects/nexus',
      manifestPath: '/projects/nexus/rnex.yaml',
    });

    const missing = await resolveWorkspaceRoot(['/tmp/unrelated'], fakeFs);
    assert.equal(missing, undefined);

    const localOnlyFiles = new Set(['/tmp/local-only/.local.rnex.yaml']);
    assert.equal(
      await resolveWorkspaceRoot(['/tmp/local-only'], { exists: async (p) => localOnlyFiles.has(p) }),
      undefined,
    );
  });
});
