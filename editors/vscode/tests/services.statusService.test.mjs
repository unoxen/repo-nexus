import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';

const require = createRequire(import.meta.url);
const { StatusService } = require('../.test-dist/services/StatusService.js');

const NOOP_LOGGER = { debug() {}, info() {}, warn() {}, error() {}, appendRaw() {}, show() {}, setLevel() {} };

function createFakeConfigService(overrides = {}) {
  const cfg = Object.freeze({
    cliPath: 'rnex', statusEnabled: true, pollIntervalSeconds: 0, showCounts: true,
    execTimeoutSeconds: 120, revealOutputOnRun: 'onError', autoSyncOnManifestSave: false, loggingLevel: 'info',
    ...overrides,
  });
  return { getConfig: () => cfg, reload: () => cfg, onDidChange: () => ({ dispose() {} }) };
}

function createFakeFs(folders, existingPaths = [], files = {}) {
  const existSet = new Set(existingPaths);
  const createdWatchers = [];
  const folderListeners = [];
  return {
    createdWatchers,
    triggerWorkspaceFolderChange: () => { for (const l of folderListeners) l(); },
    getWorkspaceFolderPaths: () => folders,
    exists: async (p) => existSet.has(p),
    readFile: async (p) => files[p] ?? '',
    writeFile: async () => {},
    watch: () => {
      const w = { disposed: false, dispose() { w.disposed = true; } };
      createdWatchers.push(w);
      return w;
    },
    onDidChangeWorkspaceFolders: (l) => { folderListeners.push(l); return { dispose() {} }; },
    openTextDocument: async () => {},
    revealInExplorer: async () => {},
    openInTerminal: () => {},
  };
}

const HEALTHY_STATUS_OUTPUT = [
  'Configuration:',
  '  ● Repo Config:   /ws/rnex.yaml (loaded)',
  '  ○ Local Config:  /ws/.local.rnex.yaml (not found — using repo defaults)',
  '  ● Repos Dir:     /ws/repos',
  '  ✓ Sync Stamp:    workspace synchronized with configuration',
  'Active Plugins:',
  '  ● vscode (v0.10.20) - VS Code workspace',
  'Member Repositories:',
  '  ● backend [main] - git@github.com:org/backend.git',
].join('\n');

describe('services/StatusService', () => {
  it('handles no-workspace, cli-missing, healthy, attention, and error transitions', async () => {
    const noWs = new StatusService(createFakeConfigService(), { checkHealth: async () => ({ available: true, cliPath: 'rnex' }) }, createFakeFs(['/empty']), NOOP_LOGGER);
    assert.equal((await noWs.refresh('t')).state, 'no-workspace');
    noWs.dispose();

    const noCli = new StatusService(createFakeConfigService(), { checkHealth: async () => ({ available: false, cliPath: 'rnex', errorMessage: 'ENOENT' }) }, createFakeFs(['/ws'], ['/ws/rnex.yaml']), NOOP_LOGGER);
    assert.equal((await noCli.refresh('t')).state, 'cli-missing');
    noCli.dispose();

    let dirtyFlag = false;
    const gw = {
      checkHealth: async () => ({ available: true, cliPath: 'rnex', version: '0.10.20' }),
      run: async () => ({ exitCode: 0, stdout: HEALTHY_STATUS_OUTPUT, stderr: '', cancelled: false }),
      checkGitDirty: async () => dirtyFlag,
    };
    const svc = new StatusService(createFakeConfigService(), gw, createFakeFs(['/ws'], ['/ws/rnex.yaml', '/ws/.rnex/ai-instructions.md']), NOOP_LOGGER);
    assert.equal((await svc.refresh('t1')).state, 'healthy');
    dirtyFlag = true;
    const dirtySnap = await svc.refresh('t2');
    assert.equal(dirtySnap.state, 'attention');
    assert.equal(dirtySnap.counts.dirty, 1);
    svc.dispose();

    const errSvc = new StatusService(
      createFakeConfigService(),
      { checkHealth: async () => ({ available: true, cliPath: 'rnex' }), run: async () => ({ exitCode: 1, stdout: '', stderr: 'bad yaml', cancelled: false }) },
      createFakeFs(['/ws'], ['/ws/rnex.yaml']),
      NOOP_LOGGER,
    );
    const errSnap = await errSvc.refresh('err');
    assert.equal(errSnap.state, 'error');
    assert.match(errSnap.errorMessage, /bad yaml/);
    errSvc.dispose();
  });

  it('discards stale in-flight refreshes, resolves custom paths/missingAiContext, and recreates watchers', async () => {
    const dirtyPaths = [];
    const fs = createFakeFs(['/ws'], ['/ws/rnex.yaml', '/ws/.local.rnex.yaml'], {
      '/ws/rnex.yaml': 'repos:\n  api:\n    path: custom/shared-api\n',
      '/ws/.local.rnex.yaml': 'repos:\n  api:\n    path: custom/local-api\n',
    });
    const out = [
      'Configuration:',
      '  ● Repo Config:   /ws/rnex.yaml (loaded)',
      '  ● Local Config:  /ws/.local.rnex.yaml (loaded)',
      '  ● Repos Dir:     /ws/repos',
      '  ✓ Sync Stamp:    workspace synchronized with configuration',
      'Workspace AI Context (Routing):',
      '  ✗ .rnex/ai-instructions.md (compiled AI instructions — MISSING)',
      'Active Plugins:',
      '  ✗ missing-plugin MISSING',
      'Member Repositories:',
      '  ● api [main] - git@github.com:org/api.git',
    ].join('\n');

    let calls = 0;
    let resolveFirst;
    const svc = new StatusService(
      createFakeConfigService(),
      {
        checkHealth: async () => ({ available: true, cliPath: 'rnex', version: '0.10.20' }),
        run: async () => {
          calls += 1;
          if (calls === 1) return new Promise((r) => { resolveFirst = r; });
          return { exitCode: 0, stdout: out, stderr: '', cancelled: false };
        },
        checkGitDirty: async (p) => { dirtyPaths.push(p); return false; },
      },
      fs,
      NOOP_LOGGER,
      { debounceMs: 10 },
    );

    svc.start();
    const initialCount = fs.createdWatchers.length;
    assert.ok(initialCount > 0);
    await new Promise((r) => setTimeout(r, 10));
    const snap = await svc.refresh('second');
    resolveFirst?.({ exitCode: 1, stdout: '', stderr: 'stale', cancelled: false });

    assert.equal(snap.state, 'attention');
    assert.equal(snap.missingAiContext, true);
    assert.deepEqual(dirtyPaths, ['/ws/custom/local-api']);

    fs.triggerWorkspaceFolderChange();
    assert.ok(fs.createdWatchers.slice(0, initialCount).every((w) => w.disposed));
    svc.dispose();
    assert.ok(fs.createdWatchers.every((w) => w.disposed));
  });
});
