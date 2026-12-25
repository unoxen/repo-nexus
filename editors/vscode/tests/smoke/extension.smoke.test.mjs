import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { existsSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { tmpdir } from 'node:os';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const require = createRequire(import.meta.url);
const Module = require('node:module');
const EXTENSION_ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..', '..');

function createSmokeVscode(overrides = {}) {
  const registeredCommands = new Map();
  const executedCommands = [];
  const treeProviders = new Map();
  const statusBarItems = [];
  const warningMessages = [];
  const watchers = [];
  const saveListeners = [];
  const trustListeners = [];
  let trusted = overrides.isTrusted ?? true;
  const rawConfig = { ...(overrides.config ?? {}) };

  return {
    EventEmitter: class EventEmitter {
      constructor() { this._l = new Set(); this.event = (fn) => { this._l.add(fn); return { dispose: () => this._l.delete(fn) }; }; }
      fire(d) { for (const fn of this._l) fn(d); }
      dispose() { this._l.clear(); }
    },
    ThemeIcon: class ThemeIcon { constructor(id) { this.id = id; } },
    ThemeColor: class ThemeColor { constructor(id) { this.id = id; } },
    TreeItem: class TreeItem { constructor(label, s) { this.label = label; this.collapsibleState = s; } },
    TreeItemCollapsibleState: { None: 0, Collapsed: 1, Expanded: 2 },
    StatusBarAlignment: { Left: 1, Right: 2 },
    ProgressLocation: { Notification: 15 },
    Uri: { file: (fsPath) => ({ fsPath, scheme: 'file' }) },
    commands: {
      registerCommand: (id, h) => { registeredCommands.set(id, h); return { dispose: () => registeredCommands.delete(id) }; },
      executeCommand: async (id, ...args) => { executedCommands.push({ id, args }); return registeredCommands.get(id)?.(...args); },
    },
    window: {
      createOutputChannel: () => ({ append() {}, appendLine() {}, show() {}, dispose() {} }),
      createStatusBarItem: () => { const item = { show() { item.visible = true; }, hide() { item.visible = false; }, dispose() {} }; statusBarItems.push(item); return item; },
      registerTreeDataProvider: (id, p) => { treeProviders.set(id, p); return { dispose: () => treeProviders.delete(id) }; },
      showInformationMessage: async () => undefined,
      showWarningMessage: async (msg) => { warningMessages.push(msg); return undefined; },
      showErrorMessage: async () => undefined,
    },
    workspace: {
      get isTrusted() { return trusted; },
      workspaceFolders: (overrides.workspaceFolders ?? []).map((fsPath) => ({ uri: { fsPath } })),
      getConfiguration: () => ({ get: (k) => rawConfig[k] }),
      onDidChangeConfiguration: () => ({ dispose() {} }),
      onDidGrantWorkspaceTrust: (l) => { trustListeners.push(l); return { dispose() {} }; },
      onDidChangeWorkspaceFolders: () => ({ dispose() {} }),
      onDidSaveTextDocument: (l) => { saveListeners.push(l); return { dispose() {} }; },
      createFileSystemWatcher: () => { const w = { onDidChange: () => ({ dispose() {} }), onDidCreate: () => ({ dispose() {} }), onDidDelete: () => ({ dispose() {} }), dispose() {} }; watchers.push(w); return w; },
    },
    __state: {
      registeredCommands, executedCommands, treeProviders, statusBarItems, warningMessages, watchers, saveListeners,
      grantTrust() { trusted = true; for (const l of [...trustListeners]) l(); },
    },
  };
}

function loadDistExtension(mockVscode) {
  const bundlePath = resolve(EXTENSION_ROOT, 'dist', 'extension.js');
  delete require.cache[bundlePath];
  const origLoad = Module._load;
  Module._load = (req, p, m) => (req === 'vscode' ? mockVscode : origLoad(req, p, m));
  try {
    return require(bundlePath);
  } finally {
    Module._load = origLoad;
  }
}

describe('repo-nexus-vscode smoke', () => {
  it('activates dist/extension.js, registers all commands/views/status bar, and enforces Restricted Mode', async () => {
    assert.equal(existsSync(resolve(EXTENSION_ROOT, 'dist', 'extension.js')), true);

    const emptyExt = loadDistExtension({});
    assert.equal(typeof emptyExt.activate, 'function');
    assert.equal(typeof emptyExt.deactivate, 'function');

    const mockVscode = createSmokeVscode({
      isTrusted: false,
      workspaceFolders: ['/tmp/untrusted-ws'],
      config: { 'status.pollIntervalSeconds': 0, 'workspace.autoSyncOnManifestSave': true },
    });
    const ext = loadDistExtension(mockVscode);
    const ctx = { subscriptions: [] };
    ext.activate(ctx);

    for (const cmd of [
      'rnex.init', 'rnex.clone', 'rnex.sync', 'rnex.status',
      'rnex.repo.add', 'rnex.repo.clone', 'rnex.repo.toggleLocal',
      'rnex.repo.openInTerminal', 'rnex.repo.revealInExplorer',
      'rnex.exec', 'rnex.openManifest', 'rnex.openLocalManifest',
      'rnex.openOutput', 'rnex.statusMenu',
    ]) {
      assert.equal(mockVscode.__state.registeredCommands.has(cmd), true, `Missing ${cmd}`);
    }
    assert.equal(mockVscode.__state.watchers.length, 0);

    for (const l of mockVscode.__state.saveListeners) l({ uri: { fsPath: '/tmp/untrusted-ws/rnex.yaml' } });
    assert.equal(mockVscode.__state.executedCommands.some((c) => c.id === 'rnex.sync'), false);

    await mockVscode.commands.executeCommand('rnex.status');
    assert.equal(mockVscode.__state.warningMessages.some((m) => /Restricted Mode/i.test(m)), true);

    mockVscode.__state.grantTrust();
    assert.ok(mockVscode.__state.watchers.length > 0);

    ctx.subscriptions[0].dispose();
    ext.deactivate();
  });

  it('ships valid manifest, JSON schemas, .vscodeignore, and integrates with real ./rnex CLI', () => {
    assert.equal(existsSync(resolve(EXTENSION_ROOT, 'LICENSE')), true);
    assert.equal(existsSync(resolve(EXTENSION_ROOT, 'media', 'rnex-activity.svg')), true);

    const rnexSchema = JSON.parse(readFileSync(resolve(EXTENSION_ROOT, 'schemas', 'rnex.schema.json'), 'utf8'));
    const localSchema = JSON.parse(readFileSync(resolve(EXTENSION_ROOT, 'schemas', 'local.rnex.schema.json'), 'utf8'));
    assert.ok(rnexSchema.definitions.repoEntry.properties.mode);
    assert.ok(rnexSchema.definitions.repoEntry.properties.access);
    assert.ok(localSchema.properties.plugins.properties.vscode.properties.folders);

    const pkg = JSON.parse(readFileSync(resolve(EXTENSION_ROOT, 'package.json'), 'utf8'));
    assert.equal(pkg.private, true);
    assert.equal(pkg.capabilities.untrustedWorkspaces.supported, 'limited');

    const ignoreText = readFileSync(resolve(EXTENSION_ROOT, '.vscodeignore'), 'utf8');
    assert.match(ignoreText, /^!dist\/extension\.js$/m);
    assert.doesNotMatch(ignoreText, /^!(tests|src)\b/m);

    const rnexBin = resolve(EXTENSION_ROOT, '..', '..', 'rnex');
    const ws = mkdtempSync(join(tmpdir(), 'rnex-vs-smoke-'));
    try {
      execFileSync(rnexBin, ['init', '-y'], { cwd: ws, stdio: 'ignore' });
      writeFileSync(join(ws, 'rnex.yaml'), 'reposDir: repos\nrepos:\n  api:\n    url: https://tok@example.invalid/org/api.git\n    enabled: true\nplugins:\n', 'utf8');
      const statusOut = execFileSync(rnexBin, ['status'], { cwd: ws, encoding: 'utf8' });
      assert.match(statusOut, /api/);
    } finally {
      rmSync(ws, { recursive: true, force: true });
    }
  });
});
