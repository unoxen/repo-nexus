import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';

const require = createRequire(import.meta.url);
const Module = require('node:module');

class EventEmitter {
  constructor() { this._l = new Set(); this.event = (fn) => { this._l.add(fn); return { dispose: () => this._l.delete(fn) }; }; }
  fire(d) { for (const fn of this._l) fn(d); }
  dispose() { this._l.clear(); }
}
class ThemeIcon { constructor(id, color) { this.id = id; this.color = color; } }
class ThemeColor { constructor(id) { this.id = id; } }
class TreeItem { constructor(label, collapsibleState) { this.label = label; this.collapsibleState = collapsibleState; } }

const mockVscode = {
  EventEmitter, ThemeIcon, ThemeColor, TreeItem,
  TreeItemCollapsibleState: { None: 0, Expanded: 2 },
  Uri: { file: (fsPath) => ({ fsPath, scheme: 'file' }) },
};

const origLoad = Module._load;
Module._load = (req, p, m) => (req === 'vscode' ? mockVscode : origLoad(req, p, m));
const { MemberReposTreeProvider, PluginsContextTreeProvider } = require('../.test-dist/views/NexusTreeProvider.js');
Module._load = origLoad;

describe('views/NexusTreeProvider', () => {
  it('renders repo items with redacted tooltips and context/plugin tree groups', () => {
    const snap = {
      state: 'attention',
      workspaceRoot: '/ws',
      repos: [
        {
          name: 'backend', state: 'dirty', enabled: true, disabledLocally: false, cloned: true,
          dirty: true, readonly: false, branch: 'main', localPath: '/ws/repos/backend',
          url: 'https://bob:s3cr3t_pw@example.invalid/org/svc.git',
        },
        { name: 'frontend', state: 'uncloned', enabled: true, disabledLocally: false, cloned: false, dirty: false, readonly: false },
      ],
      plugins: [{ name: 'vscode', enabled: true, disabledLocally: false, missing: false, version: '0.10.20' }],
      contextFiles: [{ relativePath: '.rnex/ai-instructions.md', label: 'Compiled AI Instructions', exists: true }],
    };
    const statusSvc = { getSnapshot: () => snap, onDidChange: () => ({ dispose() {} }) };

    const repoTree = new MemberReposTreeProvider(statusSvc);
    const nodes = repoTree.getChildren();
    assert.equal(nodes.length, 2);
    const item = repoTree.getTreeItem(nodes[0]);
    assert.equal(item.label, 'backend');
    assert.equal(item.contextValue, 'rnexRepo.dirty');
    assert.doesNotMatch(item.tooltip, /s3cr3t_pw/);
    assert.match(item.tooltip, /https:\/\/\*\*\*@example\.invalid/);

    const ctxTree = new PluginsContextTreeProvider(statusSvc);
    const groups = ctxTree.getChildren();
    assert.equal(groups.length, 2);
    const ctxItems = ctxTree.getChildren(groups[0]);
    assert.equal(ctxTree.getTreeItem(ctxItems[0]).command.command, 'vscode.open');

    repoTree.dispose();
    ctxTree.dispose();
  });
});
