import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import { createMockLogger, loadSrcModule } from './helpers/testHarness.mjs';

const { StatusService } = loadSrcModule('services/StatusService.ts');
const { DEFAULT_CONFIG } = loadSrcModule('config/ConfigService.ts');

function createFakeConfigService(overrides = {}) {
  let cfg = Object.freeze({ ...DEFAULT_CONFIG, pollIntervalSeconds: 0, ...overrides });
  const listeners = new Set();
  return {
    getConfig: () => cfg,
    reload: () => cfg,
    onDidChange: (l) => {
      listeners.add(l);
      return { dispose: () => listeners.delete(l) };
    },
    emit(next) {
      cfg = Object.freeze({ ...cfg, ...next });
      for (const l of listeners) l(cfg);
    },
  };
}

function createFakeFs(folders, existingPaths = [], files = {}) {
  const existSet = new Set(existingPaths);
  const watcherHandlers = [];
  const createdWatchers = [];
  const folderListeners = [];
  return {
    watcherHandlers,
    createdWatchers,
    triggerWorkspaceFolderChange: () => {
      for (const l of folderListeners) l();
    },
    getWorkspaceFolderPaths: () => folders,
    exists: async (p) => existSet.has(p),
    readFile: async (p) => files[p] ?? '',
    writeFile: async () => {},
    watch: (_glob, cb) => {
      const w = {
        disposed: false,
        cb,
        dispose() {
          w.disposed = true;
        },
      };
      createdWatchers.push(w);
      watcherHandlers.push(cb);
      return w;
    },
    onDidChangeWorkspaceFolders: (listener) => {
      folderListeners.push(listener);
      return { dispose() {} };
    },
    openTextDocument: async () => {},
    revealInExplorer: async () => {},
    openInTerminal: () => {},
  };
}

const HEALTHY_STATUS_OUTPUT = `
Configuration:
  ● Repo Config:   /ws/rnex.yaml (loaded)
  ○ Local Config:  /ws/.local.rnex.yaml (not found — using repo defaults)
  ● Repos Dir:     /ws/repos
  ✓ Sync Stamp:    workspace synchronized with configuration

Active Plugins:
  ● vscode (v0.10.20) - VS Code workspace
    Scoped directory: .rnex/plugins/vscode

Member Repositories:
  ● backend [main] - git@github.com:org/backend.git
`;

describe('services/StatusService', () => {
  it('transitions to no-workspace when no manifest exists', async () => {
    const fs = createFakeFs(['/empty']);
    const gw = { checkHealth: async () => ({ available: true, cliPath: 'rnex' }) };
    const svc = new StatusService(createFakeConfigService(), gw, fs, createMockLogger());

    const snap = await svc.refresh('test');
    assert.equal(snap.state, 'no-workspace');
    svc.dispose();
  });

  it('transitions to cli-missing when CLI health check fails', async () => {
    const fs = createFakeFs(['/ws'], ['/ws/rnex.yaml']);
    const gw = {
      checkHealth: async () => ({ available: false, cliPath: 'rnex', errorMessage: 'ENOENT' }),
    };
    const svc = new StatusService(createFakeConfigService(), gw, fs, createMockLogger());

    const snap = await svc.refresh('test');
    assert.equal(snap.state, 'cli-missing');
    svc.dispose();
  });

  it('transitions to healthy and attention based on dirty/uncloned/sync state', async () => {
    const fs = createFakeFs(
      ['/ws'],
      ['/ws/rnex.yaml', '/ws/.rnex/ai-instructions.md'],
    );
    let dirtyFlag = false;
    const gw = {
      checkHealth: async () => ({ available: true, cliPath: 'rnex', version: '0.10.20' }),
      run: async () => ({ exitCode: 0, stdout: HEALTHY_STATUS_OUTPUT, stderr: '', cancelled: false }),
      runStreaming: async () => ({ exitCode: 0, stdout: '', stderr: '', cancelled: false }),
      checkGitDirty: async () => dirtyFlag,
    };

    const svc = new StatusService(createFakeConfigService(), gw, fs, createMockLogger());
    const healthy = await svc.refresh('test');
    assert.equal(healthy.state, 'healthy');
    assert.equal(healthy.counts.cloned, 1);
    assert.equal(healthy.counts.dirty, 0);

    dirtyFlag = true;
    const attention = await svc.refresh('test-dirty');
    assert.equal(attention.state, 'attention');
    assert.equal(attention.counts.dirty, 1);
    svc.dispose();
  });

  it('transitions to error on non-zero rnex status exit code', async () => {
    const fs = createFakeFs(['/ws'], ['/ws/rnex.yaml']);
    const gw = {
      checkHealth: async () => ({ available: true, cliPath: 'rnex', version: '0.10.20' }),
      run: async () => ({ exitCode: 1, stdout: '', stderr: 'invalid manifest', cancelled: false }),
      checkGitDirty: async () => false,
    };

    const svc = new StatusService(createFakeConfigService(), gw, fs, createMockLogger());
    const snap = await svc.refresh('test');
    assert.equal(snap.state, 'error');
    assert.match(snap.errorMessage, /invalid manifest/);
    svc.dispose();
  });

  it('cancels and discards stale in-flight refresh results', async () => {
    const fs = createFakeFs(['/ws'], ['/ws/rnex.yaml']);
    let callCount = 0;
    let resolveFirst;
    const gw = {
      checkHealth: async () => ({ available: true, cliPath: 'rnex', version: '0.10.20' }),
      run: async () => {
        callCount += 1;
        if (callCount === 1) {
          return new Promise((resolve) => {
            resolveFirst = resolve;
          });
        }
        return { exitCode: 0, stdout: HEALTHY_STATUS_OUTPUT, stderr: '', cancelled: false };
      },
      checkGitDirty: async () => false,
    };

    const svc = new StatusService(createFakeConfigService(), gw, fs, createMockLogger());
    const firstPromise = svc.refresh('first');
    await new Promise((r) => setTimeout(r, 10));
    const secondSnap = await svc.refresh('second');
    assert.equal(secondSnap.state, 'healthy');

    // Now resolve the stale first request with an error; it must be ignored
    resolveFirst({ exitCode: 1, stdout: '', stderr: 'stale error', cancelled: false });
    await firstPromise;

    assert.equal(svc.getSnapshot().state, 'healthy');
    svc.dispose();
  });

  it('resolves custom repo path overrides, flags missing plugin/AI context as attention, and recreates watchers on folder change', async () => {
    const dirtyCheckedPaths = [];
    const fs = createFakeFs(
      ['/ws'],
      ['/ws/rnex.yaml', '/ws/.local.rnex.yaml'],
      {
        '/ws/rnex.yaml': 'repos:\n  api:\n    path: custom/shared-api\n',
        '/ws/.local.rnex.yaml': 'repos:\n  api:\n    path: custom/local-api\n',
      },
    );
    const statusWithMissingPlugin = `
Configuration:
  ● Repo Config:   /ws/rnex.yaml (loaded)
  ● Local Config:  /ws/.local.rnex.yaml (loaded, overrides repo config)
  ● Repos Dir:     /ws/repos
  ✓ Sync Stamp:    workspace synchronized with configuration

Workspace AI Context (Routing):
  ✗ .rnex/ai-instructions.md (compiled AI instructions — MISSING; run "rnex sync" to create)

Active Plugins:
  ✗ missing-plugin MISSING

Member Repositories:
  ● api [main] - git@github.com:org/api.git
`;
    const gw = {
      checkHealth: async () => ({ available: true, cliPath: 'rnex', version: '0.10.20' }),
      run: async () => ({ exitCode: 0, stdout: statusWithMissingPlugin, stderr: '', cancelled: false }),
      checkGitDirty: async (p) => {
        dirtyCheckedPaths.push(p);
        return false;
      },
    };

    const svc = new StatusService(createFakeConfigService(), gw, fs, createMockLogger(), {
      debounceMs: 10,
    });
    svc.start();
    const initialCount = fs.createdWatchers.length;
    assert.ok(initialCount > 0);

    const snap = await svc.refresh('custom-path-test');
    assert.deepEqual(dirtyCheckedPaths, ['/ws/custom/local-api']);
    assert.equal(snap.repos[0].localPath, '/ws/custom/local-api');
    assert.equal(snap.state, 'attention');

    // Recreate watchers cleanly when workspace folders change
    fs.triggerWorkspaceFolderChange();
    const firstBatch = fs.createdWatchers.slice(0, initialCount);
    assert.ok(firstBatch.every((w) => w.disposed === true));
    assert.ok(fs.createdWatchers.length >= initialCount * 2);

    svc.dispose();
    assert.ok(fs.createdWatchers.every((w) => w.disposed === true));
  });
});
