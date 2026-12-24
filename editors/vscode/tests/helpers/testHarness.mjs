import * as esbuild from 'esbuild';
import { mkdtempSync, readdirSync, realpathSync, rmSync, statSync } from 'node:fs';
import { createRequire } from 'node:module';
import { tmpdir } from 'node:os';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = dirname(fileURLToPath(import.meta.url));
export const EXTENSION_ROOT = resolve(__dirname, '..', '..');
const require = createRequire(import.meta.url);
const Module = require('node:module');

function collectTsFiles(dirPath, acc = []) {
  for (const entry of readdirSync(dirPath)) {
    const full = join(dirPath, entry);
    if (statSync(full).isDirectory()) {
      collectTsFiles(full, acc);
    } else if (entry.endsWith('.ts')) {
      acc.push(full);
    }
  }
  return acc;
}

let compiledOutDir;
let lastMockVscode;

function ensureCompiledSrc() {
  if (compiledOutDir) {
    return compiledOutDir;
  }
  const srcRoot = resolve(EXTENSION_ROOT, 'src');
  const outDir = realpathSync(mkdtempSync(join(tmpdir(), 'rnex-vscode-test-')));
  const entryPoints = collectTsFiles(srcRoot);

  esbuild.buildSync({
    entryPoints,
    outdir: outDir,
    outbase: srcRoot,
    bundle: false,
    platform: 'node',
    target: 'node20',
    format: 'cjs',
  });

  compiledOutDir = outDir;
  process.once('exit', () => {
    try {
      rmSync(outDir, { recursive: true, force: true });
    } catch {
      // Best-effort cleanup
    }
  });
  return outDir;
}

/**
 * Loads a compiled TypeScript module under `src/` with an optional injected `vscode` mock,
 * preserving shared module identities (e.g. Error subclasses) across the module graph.
 */
export function loadSrcModule(relSrcPath, mockVscode = {}) {
  const outDir = ensureCompiledSrc();
  const jsRel = relSrcPath.replace(/\.ts$/, '.js');
  const targetPath = resolve(outDir, jsRel);

  // Clear cached modules under outDir only when switching to a different vscode mock instance
  if (mockVscode !== lastMockVscode) {
    lastMockVscode = mockVscode;
    for (const key of Object.keys(require.cache)) {
      if (key.startsWith(outDir)) {
        delete require.cache[key];
      }
    }
  }

  const origLoad = Module._load;
  Module._load = function (request, parent, isMain) {
    if (request === 'vscode') {
      return mockVscode;
    }
    return origLoad.apply(this, arguments);
  };

  try {
    return require(targetPath);
  } finally {
    Module._load = origLoad;
  }
}

export function createMockLogger() {
  const entries = [];
  const rawChunks = [];
  let shown = 0;
  let level = 'info';

  return {
    entries,
    rawChunks,
    get shown() {
      return shown;
    },
    get level() {
      return level;
    },
    debug(msg) {
      entries.push({ level: 'debug', msg });
    },
    info(msg) {
      entries.push({ level: 'info', msg });
    },
    warn(msg) {
      entries.push({ level: 'warn', msg });
    },
    error(msg) {
      entries.push({ level: 'error', msg });
    },
    appendRaw(chunk) {
      rawChunks.push(chunk);
    },
    show() {
      shown += 1;
    },
    setLevel(next) {
      level = next;
    },
  };
}

export function createMockVscode(overrides = {}) {
  const registeredCommands = new Map();
  const executedCommands = [];
  const treeProviders = new Map();
  const statusBarItems = [];
  const infoMessages = [];
  const warningMessages = [];
  const errorMessages = [];
  const terminals = [];
  const clipboardWrites = [];
  const watchers = [];
  const configListeners = [];
  const saveListeners = [];
  const trustListeners = [];
  const folderListeners = [];
  const rawConfig = { ...(overrides.config ?? {}) };
  let trusted = overrides.isTrusted ?? true;

  let inputBoxQueue = [...(overrides.inputBoxResponses ?? [])];
  let quickPickQueue = [...(overrides.quickPickResponses ?? [])];
  let warningResponse = overrides.warningResponse;
  let infoResponse = overrides.infoResponse;
  let errorResponse = overrides.errorResponse;

  class EventEmitter {
    constructor() {
      this._listeners = new Set();
      this.event = (listener) => {
        this._listeners.add(listener);
        return { dispose: () => this._listeners.delete(listener) };
      };
    }
    fire(data) {
      for (const l of this._listeners) {
        l(data);
      }
    }
    dispose() {
      this._listeners.clear();
    }
  }

  class ThemeIcon {
    constructor(id, color) {
      this.id = id;
      this.color = color;
    }
  }

  class ThemeColor {
    constructor(id) {
      this.id = id;
    }
  }

  class TreeItem {
    constructor(label, collapsibleState) {
      this.label = label;
      this.collapsibleState = collapsibleState;
    }
  }

  const vscode = {
    EventEmitter,
    ThemeIcon,
    ThemeColor,
    TreeItem,
    TreeItemCollapsibleState: { None: 0, Collapsed: 1, Expanded: 2 },
    StatusBarAlignment: { Left: 1, Right: 2 },
    ProgressLocation: { Notification: 15 },
    Uri: {
      file(fsPath) {
        return { fsPath, scheme: 'file', toString: () => `file://${fsPath}` };
      },
    },
    env: {
      clipboard: {
        async writeText(text) {
          clipboardWrites.push(text);
        },
      },
    },
    commands: {
      registerCommand(id, handler) {
        registeredCommands.set(id, handler);
        return { dispose: () => registeredCommands.delete(id) };
      },
      async executeCommand(id, ...args) {
        executedCommands.push({ id, args });
        const handler = registeredCommands.get(id);
        if (handler) {
          return handler(...args);
        }
        return undefined;
      },
    },
    window: {
      createOutputChannel(name) {
        const lines = [];
        return {
          name,
          lines,
          append(chunk) {
            lines.push(chunk);
          },
          appendLine(line) {
            lines.push(`${line}\n`);
          },
          show() {},
          dispose() {},
        };
      },
      createStatusBarItem(alignment, priority) {
        const item = {
          alignment,
          priority,
          name: '',
          text: '',
          tooltip: '',
          command: undefined,
          backgroundColor: undefined,
          visible: false,
          disposed: false,
          show() {
            this.visible = true;
          },
          hide() {
            this.visible = false;
          },
          dispose() {
            this.disposed = true;
          },
        };
        statusBarItems.push(item);
        return item;
      },
      registerTreeDataProvider(viewId, provider) {
        treeProviders.set(viewId, provider);
        return { dispose: () => treeProviders.delete(viewId) };
      },
      async showInformationMessage(msg, ...items) {
        infoMessages.push({ msg, items });
        return infoResponse;
      },
      async showWarningMessage(msg, ...items) {
        warningMessages.push({ msg, items });
        return warningResponse;
      },
      async showErrorMessage(msg, ...items) {
        errorMessages.push({ msg, items });
        return errorResponse;
      },
      async showInputBox(opts) {
        const next = inputBoxQueue.shift();
        if (typeof next === 'function') {
          return next(opts);
        }
        return next;
      },
      async showQuickPick(items, opts) {
        const next = quickPickQueue.shift();
        if (typeof next === 'function') {
          return next(items, opts);
        }
        if (typeof next === 'number') {
          return items[next];
        }
        return next;
      },
      async withProgress(_opts, task) {
        const token = {
          isCancellationRequested: false,
          onCancellationRequested: () => ({ dispose() {} }),
        };
        return task({ report() {} }, token);
      },
      createTerminal(opts) {
        const term = {
          ...opts,
          shown: false,
          sentText: [],
          show() {
            this.shown = true;
          },
          sendText(text, addNewLine) {
            this.sentText.push({ text, addNewLine });
          },
          dispose() {},
        };
        terminals.push(term);
        return term;
      },
      async showTextDocument() {
        return {};
      },
    },
    workspace: {
      get isTrusted() {
        return trusted;
      },
      workspaceFolders: (overrides.workspaceFolders ?? []).map((fsPath) => ({
        uri: { fsPath },
      })),
      getConfiguration() {
        return {
          get(key) {
            return rawConfig[key];
          },
        };
      },
      onDidChangeConfiguration(listener) {
        configListeners.push(listener);
        return { dispose() {} };
      },
      onDidGrantWorkspaceTrust(listener) {
        trustListeners.push(listener);
        return {
          dispose() {
            const idx = trustListeners.indexOf(listener);
            if (idx >= 0) trustListeners.splice(idx, 1);
          },
        };
      },
      onDidChangeWorkspaceFolders(listener) {
        folderListeners.push(listener);
        return {
          dispose() {
            const idx = folderListeners.indexOf(listener);
            if (idx >= 0) folderListeners.splice(idx, 1);
          },
        };
      },
      onDidSaveTextDocument(listener) {
        saveListeners.push(listener);
        return { dispose() {} };
      },
      createFileSystemWatcher(glob) {
        const w = {
          glob,
          disposed: false,
          onDidChange: () => ({ dispose() {} }),
          onDidCreate: () => ({ dispose() {} }),
          onDidDelete: () => ({ dispose() {} }),
          dispose() {
            w.disposed = true;
          },
        };
        watchers.push(w);
        return w;
      },
      async openTextDocument(uri) {
        return { uri };
      },
    },
    __state: {
      registeredCommands,
      executedCommands,
      treeProviders,
      statusBarItems,
      infoMessages,
      warningMessages,
      errorMessages,
      terminals,
      clipboardWrites,
      watchers,
      configListeners,
      saveListeners,
      trustListeners,
      folderListeners,
      rawConfig,
      grantTrust() {
        trusted = true;
        for (const l of [...trustListeners]) l();
      },
      setInputBoxQueue(q) {
        inputBoxQueue = [...q];
      },
      setQuickPickQueue(q) {
        quickPickQueue = [...q];
      },
      setWarningResponse(v) {
        warningResponse = v;
      },
      setInfoResponse(v) {
        infoResponse = v;
      },
      setErrorResponse(v) {
        errorResponse = v;
      },
    },
  };

  return vscode;
}
