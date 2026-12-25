import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';

const require = createRequire(import.meta.url);
const Module = require('node:module');

const statusBarItems = [];
const mockVscode = {
  StatusBarAlignment: { Left: 1 },
  ThemeColor: class ThemeColor { constructor(id) { this.id = id; } },
  window: {
    createStatusBarItem: () => {
      const item = { text: '', tooltip: '', command: '', visible: false, disposed: false, show() { this.visible = true; }, hide() { this.visible = false; }, dispose() { this.disposed = true; } };
      statusBarItems.push(item);
      return item;
    },
  },
};

const origLoad = Module._load;
Module._load = (req, p, m) => (req === 'vscode' ? mockVscode : origLoad(req, p, m));
const { StatusBarController } = require('../.test-dist/views/StatusBarController.js');
Module._load = origLoad;

describe('views/StatusBarController', () => {
  it('renders status presentation, severity background, and reacts to snapshot updates', () => {
    let listener;
    let snap = {
      state: 'attention',
      syncOutOfDate: false,
      plugins: [],
      counts: { total: 2, active: 2, cloned: 1, uncloned: 1, disabled: 0, dirty: 1 },
    };
    const bar = new StatusBarController(
      { getSnapshot: () => snap, onDidChange: (fn) => { listener = fn; return { dispose() {} }; } },
      { getConfig: () => ({ statusEnabled: true, showCounts: true }), onDidChange: () => ({ dispose() {} }) },
    );

    const item = statusBarItems[0];
    assert.equal(item.visible, true);
    assert.equal(item.text, '$(repo-force-push) rnex: 1/2 (1 uncloned, 1 dirty)');
    assert.equal(item.backgroundColor.id, 'statusBarItem.warningBackground');

    snap = { state: 'no-workspace', syncOutOfDate: false, plugins: [], counts: snap.counts };
    listener(snap);
    assert.equal(item.visible, false);

    bar.dispose();
    assert.equal(item.disposed, true);
  });
});
