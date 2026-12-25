import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, readFileSync, rmSync } from 'node:fs';
import { createRequire } from 'node:module';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

const require = createRequire(import.meta.url);
const Module = require('node:module');

const openedDocs = [];
const executedCmds = [];
const terminals = [];
const mockVscode = {
  Uri: { file: (fsPath) => ({ fsPath, scheme: 'file' }) },
  commands: { executeCommand: async (id, arg) => { executedCmds.push({ id, arg }); } },
  window: {
    showTextDocument: async (doc) => { openedDocs.push(doc.uri.fsPath); },
    createTerminal: (opts) => {
      const term = { ...opts, shown: false, show() { this.shown = true; } };
      terminals.push(term);
      return term;
    },
  },
  workspace: {
    workspaceFolders: [{ uri: { fsPath: '/ws/one' } }],
    openTextDocument: async (uri) => ({ uri }),
    createFileSystemWatcher: () => ({
      onDidChange: () => ({ dispose() {} }),
      onDidCreate: () => ({ dispose() {} }),
      onDidDelete: () => ({ dispose() {} }),
      dispose() {},
    }),
  },
};

const origLoad = Module._load;
Module._load = (req, p, m) => (req === 'vscode' ? mockVscode : origLoad(req, p, m));
const { WorkspaceFsAdapter } = require('../.test-dist/adapters/WorkspaceFsAdapter.js');
Module._load = origLoad;

describe('adapters/WorkspaceFsAdapter', () => {
  it('supports exists, atomic writeFileExclusive (wx), openTextDocument, revealInExplorer, and openInTerminal', async () => {
    const dir = mkdtempSync(join(tmpdir(), 'rnex-wfs-'));
    try {
      const adapter = new WorkspaceFsAdapter();
      assert.deepEqual(adapter.getWorkspaceFolderPaths(), ['/ws/one']);

      const target = join(dir, '.local.rnex.yaml');
      assert.equal(await adapter.exists(target), false);
      assert.equal(await adapter.writeFileExclusive(target, 'first\n'), true);
      assert.equal(await adapter.writeFileExclusive(target, 'overwrite\n'), false);
      assert.equal(readFileSync(target, 'utf8'), 'first\n');

      await adapter.openTextDocument(target);
      await adapter.revealInExplorer(target);
      adapter.openInTerminal('rnex: app', dir);

      assert.deepEqual(openedDocs, [target]);
      assert.equal(executedCmds[0].id, 'revealInExplorer');
      assert.equal(terminals[0].shown, true);
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });
});
