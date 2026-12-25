import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';

const require = createRequire(import.meta.url);
const Module = require('node:module');

function createMockVscode() {
  const registered = new Map();
  const warnings = [];
  const errors = [];
  return {
    registered,
    warnings,
    errors,
    commands: {
      registerCommand: (id, fn) => { registered.set(id, fn); return { dispose: () => registered.delete(id) }; },
      executeCommand: async (id, ...args) => registered.get(id)?.(...args),
    },
    window: {
      showWarningMessage: async (msg, ...items) => { warnings.push({ msg, items }); return undefined; },
      showErrorMessage: async (msg, ...items) => { errors.push({ msg, items }); return undefined; },
    },
  };
}

const mockVscode = createMockVscode();
const origLoad = Module._load;
Module._load = (req, p, m) => (req === 'vscode' ? mockVscode : origLoad(req, p, m));
const { CommandRegistry } = require('../.test-dist/services/CommandRegistry.js');
Module._load = origLoad;

describe('services/CommandRegistry', () => {
  it('wraps command errors deterministically, redacts secrets, enforces trust, and registers openOutput', async () => {
    let shown = 0;
    const logger = { debug() {}, info() {}, warn() {}, error() {}, appendRaw() {}, show() { shown += 1; }, setLevel() {} };
    const cfgSvc = { getConfig: () => ({ revealOutputOnRun: 'onError' }) };
    let trusted = true;
    const registry = new CommandRegistry(logger, cfgSvc, () => trusted);

    registry.registerOpenOutput('rnex.openOutput');
    await mockVscode.commands.executeCommand('rnex.openOutput');
    assert.equal(shown, 1);

    registry.register({ id: 'rnex.init', execute: () => { throw Object.assign(new Error('No ws'), { code: 'RNEX_WORKSPACE_NOT_FOUND' }); } });
    registry.register({ id: 'rnex.sync', execute: () => { throw Object.assign(new Error('bad'), { code: 'RNEX_CLI_EXECUTION_FAILED', command: 'rnex repo add https://alice:pw99@host/r.git', exitCode: 2, stderr: 'bad' }); } });
    registry.register({ id: 'test.cliMissing', execute: () => { throw Object.assign(new Error('missing'), { code: 'RNEX_CLI_NOT_FOUND', cliPath: 'rnex' }); } });

    await mockVscode.commands.executeCommand('rnex.init');
    assert.deepEqual(mockVscode.warnings.at(-1).items, ['Open Folder']);

    await mockVscode.commands.executeCommand('rnex.sync');
    assert.doesNotMatch(mockVscode.errors.at(-1).msg, /pw99/);
    assert.equal(shown, 2);

    await mockVscode.commands.executeCommand('test.cliMissing');
    assert.equal(mockVscode.errors.length, 2);

    trusted = false;
    await mockVscode.commands.executeCommand('rnex.sync');
    assert.match(mockVscode.warnings.at(-1).msg, /Restricted Mode/);

    registry.dispose();
  });
});
