import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import { mkdirSync, mkdtempSync, readFileSync, rmSync, symlinkSync, writeFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

const require = createRequire(import.meta.url);
const Module = require('node:module');

function createMockVscode() {
  const infoMessages = [];
  const warningMessages = [];
  let inputBoxQueue = [];
  let quickPickQueue = [];
  let warningResponse;
  return {
    state: {
      infoMessages,
      warningMessages,
      setInputs: (q) => { inputBoxQueue = [...q]; },
      setPicks: (q) => { quickPickQueue = [...q]; },
      setWarningResp: (v) => { warningResponse = v; },
    },
    ProgressLocation: { Notification: 15 },
    commands: { executeCommand: async () => {} },
    env: { clipboard: { writeText: async () => {} } },
    window: {
      showInformationMessage: async (msg, ...items) => { infoMessages.push({ msg, items }); return undefined; },
      showWarningMessage: async (msg, ...items) => { warningMessages.push({ msg, items }); return warningResponse; },
      showErrorMessage: async () => undefined,
      showInputBox: async () => inputBoxQueue.shift(),
      showQuickPick: async (items) => {
        const next = quickPickQueue.shift();
        return typeof next === 'number' ? items[next] : next;
      },
      withProgress: async (_o, task) => task({ report() {} }, { onCancellationRequested: () => ({ dispose() {} }) }),
      createTerminal: () => ({ show() {}, sendText() {} }),
    },
  };
}

const mockVscode = createMockVscode();
const origLoad = Module._load;
Module._load = (req, p, m) => (req === 'vscode' ? mockVscode : origLoad(req, p, m));
const { OperationQueue } = require('../.test-dist/commands/commandHelpers.js');
const { AddRepoCommand } = require('../.test-dist/commands/AddRepoCommand.js');
const { CloneCommand } = require('../.test-dist/commands/CloneCommand.js');
const { ExecCommand } = require('../.test-dist/commands/ExecCommand.js');
const { InitCommand } = require('../.test-dist/commands/InitCommand.js');
const { OpenLocalManifestCommand, OpenManifestCommand } = require('../.test-dist/commands/OpenManifestCommand.js');
const { OpenRepoInTerminalCommand, RevealRepoInExplorerCommand } = require('../.test-dist/commands/RepoItemActionsCommand.js');
const { StatusCommand } = require('../.test-dist/commands/StatusCommand.js');
const { StatusMenuCommand } = require('../.test-dist/commands/StatusMenuCommand.js');
const { SyncCommand } = require('../.test-dist/commands/SyncCommand.js');
const { ToggleLocalRepoCommand } = require('../.test-dist/commands/ToggleLocalRepoCommand.js');
const { InputValidationError } = require('../.test-dist/contracts/types.js');
Module._load = origLoad;

const NOOP_LOGGER = { debug() {}, info() {}, warn() {}, error() {}, appendRaw() {}, show() {}, setLevel() {} };
const STUB_CFG = { getConfig: () => ({ execTimeoutSeconds: 30, revealOutputOnRun: 'onError' }) };

describe('commands (isolated via inline stubs)', () => {
  it('ExecCommand requires modal confirmation before running rnex exec', async () => {
    mockVscode.state.setInputs(['git status -s']);
    mockVscode.state.setWarningResp(undefined);
    const cliCalls = [];
    const gw = { runStreaming: async (args) => { cliCalls.push(args); return { exitCode: 0, stdout: '', stderr: '', cancelled: false }; } };
    const statusSvc = { getSnapshot: () => ({ state: 'healthy', workspaceRoot: '/ws', counts: { cloned: 2 } }), refresh: async () => statusSvc.getSnapshot() };
    const cmd = new ExecCommand(gw, STUB_CFG, statusSvc, { getWorkspaceFolderPaths: () => ['/ws'], exists: async () => true }, NOOP_LOGGER);

    await cmd.execute();
    assert.equal(cliCalls.length, 0);

    mockVscode.state.setInputs(['git status -s']);
    mockVscode.state.setWarningResp('Run');
    await cmd.execute();
    assert.deepEqual(cliCalls, [['exec', '--', 'git status -s']]);
  });

  it('ToggleLocalRepoCommand serializes mutations via OperationQueue and rejects unknown targets', async () => {
    let enabled = true;
    const events = [];
    const gw = {
      run: async (args) => {
        events.push(`start:${args[3]}`);
        await new Promise((r) => setTimeout(r, 15));
        enabled = args[3] === '--enable';
        events.push(`end:${args[3]}`);
        return { exitCode: 0, stdout: '', stderr: '', cancelled: false };
      },
    };
    const makeSnap = () => ({
      state: 'healthy', workspaceRoot: '/ws',
      repos: [{ name: 'backend', state: enabled ? 'cloned' : 'disabled', enabled, disabledLocally: !enabled, cloned: enabled, dirty: false, readonly: false }],
    });
    const statusSvc = { getSnapshot: makeSnap, refresh: async () => makeSnap() };
    const cmd = new ToggleLocalRepoCommand(gw, statusSvc, { getWorkspaceFolderPaths: () => ['/ws'], exists: async () => true }, NOOP_LOGGER, new OperationQueue());

    await Promise.all([
      cmd.execute({ kind: 'repo', repo: makeSnap().repos[0] }),
      cmd.execute({ kind: 'repo', repo: makeSnap().repos[0] }),
    ]);
    assert.deepEqual(events, ['start:--disable', 'end:--disable', 'start:--enable', 'end:--enable']);
    await assert.rejects(() => cmd.execute('nonexistent-repo'), InputValidationError);
  });

  it('RepoItemActionsCommand blocks symlinks escaping workspace root', async () => {
    const base = mkdtempSync(join(tmpdir(), 'rnex-sym-act-'));
    try {
      const ws = join(base, 'ws');
      const outside = join(base, 'outside');
      mkdirSync(join(ws, 'repos'), { recursive: true });
      mkdirSync(outside, { recursive: true });
      writeFileSync(join(ws, 'rnex.yaml'), 'repos: {}\n', 'utf8');
      symlinkSync(outside, join(ws, 'repos', 'escaped'));

      const statusSvc = { getSnapshot: () => ({ state: 'healthy', workspaceRoot: ws, repos: [] }) };
      const fsStub = {
        getWorkspaceFolderPaths: () => [ws], exists: async () => true,
        openInTerminal() { throw new Error('Should not open'); },
        revealInExplorer: async () => { throw new Error('Should not reveal'); },
      };
      const target = { kind: 'repo', repo: { name: 'escaped', cloned: true, localPath: join(ws, 'repos', 'escaped') } };

      await assert.rejects(() => new OpenRepoInTerminalCommand(statusSvc, fsStub).execute(target), InputValidationError);
      await assert.rejects(() => new RevealRepoInExplorerCommand(statusSvc, fsStub).execute(target), InputValidationError);
    } finally {
      rmSync(base, { recursive: true, force: true });
    }
  });

  it('executes AddRepo, Clone, Sync, Init, OpenManifest, Status (with attention reasons), and StatusMenu', async () => {
    const base = mkdtempSync(join(tmpdir(), 'rnex-cmd-cov-'));
    try {
      const ws = join(base, 'ws');
      mkdirSync(ws, { recursive: true });
      writeFileSync(join(ws, 'rnex.yaml'), 'repos: {}\n', 'utf8');
      const localPath = join(ws, '.local.rnex.yaml');
      writeFileSync(localPath, '# preexisting\n', 'utf8');

      const opened = [];
      const fsStub = {
        getWorkspaceFolderPaths: () => [ws],
        exists: async (p) => p === localPath || p === join(ws, 'rnex.yaml'),
        writeFile: async () => {},
        writeFileExclusive: async () => false,
        openTextDocument: async (p) => { opened.push(p); },
      };
      const snap = {
        state: 'attention',
        workspaceRoot: ws,
        manifestPath: join(ws, 'rnex.yaml'),
        syncOutOfDate: false,
        missingAiContext: true,
        plugins: [],
        repos: [],
        counts: { total: 1, active: 1, cloned: 1, uncloned: 0, disabled: 0, dirty: 0 },
      };
      const statusSvc = { getSnapshot: () => snap, setRefreshing() {}, refresh: async () => snap };

      await new OpenLocalManifestCommand(statusSvc, fsStub).execute();
      await new OpenManifestCommand(statusSvc, fsStub).execute();
      assert.equal(readFileSync(localPath, 'utf8'), '# preexisting\n');
      assert.deepEqual(opened, [localPath, join(ws, 'rnex.yaml')]);

      mockVscode.state.setInputs(['https://alice:topsecret@example.invalid/org/svc.git', 'svc', 'main']);
      const ranArgs = [];
      const gw = { runStreaming: async (args) => { ranArgs.push(args); return { exitCode: 0, stdout: '', stderr: '', cancelled: false }; } };
      await new AddRepoCommand(gw, STUB_CFG, statusSvc, fsStub, NOOP_LOGGER).execute();
      await new CloneCommand(gw, STUB_CFG, statusSvc, fsStub, NOOP_LOGGER).execute();
      await new SyncCommand(gw, STUB_CFG, statusSvc, fsStub, NOOP_LOGGER).execute();
      await new InitCommand(gw, STUB_CFG, statusSvc, fsStub, NOOP_LOGGER).execute();
      assert.deepEqual(ranArgs.map((a) => a[0]), ['repo', 'clone', 'sync', 'init']);
      for (const msg of mockVscode.state.infoMessages) assert.doesNotMatch(msg.msg, /topsecret/);

      await new StatusCommand(statusSvc, NOOP_LOGGER).execute();
      assert.match(mockVscode.state.infoMessages.at(-1).msg, /missing AI context/);

      mockVscode.state.setPicks([undefined]);
      await new StatusMenuCommand({ ...statusSvc, getSnapshot: () => ({ ...snap, state: 'no-workspace' }) }, NOOP_LOGGER).execute();
    } finally {
      rmSync(base, { recursive: true, force: true });
    }
  });
});
