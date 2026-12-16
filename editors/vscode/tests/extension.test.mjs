import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';
import { existsSync, readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { createMockVscode, EXTENSION_ROOT } from './helpers/testHarness.mjs';

const require = createRequire(import.meta.url);
const Module = require('node:module');

describe('repo-nexus-vscode extension bundle & manifest contract', () => {
  it('loads dist/extension.js with empty vscode mock (CI smoke parity) without throwing', () => {
    const bundlePath = resolve(EXTENSION_ROOT, 'dist', 'extension.js');
    assert.equal(existsSync(bundlePath), true, 'dist/extension.js must exist after build');

    delete require.cache[bundlePath];
    const origLoad = Module._load;
    Module._load = function (request, parent, isMain) {
      if (request === 'vscode') return {};
      return origLoad.apply(this, arguments);
    };
    try {
      const ext = require(bundlePath);
      assert.equal(typeof ext.activate, 'function');
      assert.equal(typeof ext.deactivate, 'function');
    } finally {
      Module._load = origLoad;
    }
  });

  it('activates dist/extension.js registering commands, views, status bar, and cleans up on deactivate', () => {
    const bundlePath = resolve(EXTENSION_ROOT, 'dist', 'extension.js');
    delete require.cache[bundlePath];

    const mockVscode = createMockVscode({
      config: { 'status.pollIntervalSeconds': 0 },
    });
    const origLoad = Module._load;
    Module._load = function (request, parent, isMain) {
      if (request === 'vscode') return mockVscode;
      return origLoad.apply(this, arguments);
    };
    try {
      const ext = require(bundlePath);
      const ctx = { subscriptions: [] };
      ext.activate(ctx);

      assert.ok(ctx.subscriptions.length > 0, 'activate() must register disposables');
      assert.equal(mockVscode.__state.statusBarItems.length, 1);
      assert.equal(mockVscode.__state.treeProviders.has('rnex.reposView'), true);
      assert.equal(mockVscode.__state.treeProviders.has('rnex.pluginsContextView'), true);

      const expectedCommands = [
        'rnex.init',
        'rnex.clone',
        'rnex.sync',
        'rnex.status',
        'rnex.repo.add',
        'rnex.repo.clone',
        'rnex.repo.toggleLocal',
        'rnex.repo.openInTerminal',
        'rnex.repo.revealInExplorer',
        'rnex.exec',
        'rnex.openManifest',
        'rnex.openLocalManifest',
        'rnex.openOutput',
        'rnex.statusMenu',
      ];
      for (const cmd of expectedCommands) {
        assert.equal(
          mockVscode.__state.registeredCommands.has(cmd),
          true,
          `Missing registered command: ${cmd}`,
        );
      }

      ext.deactivate();
    } finally {
      Module._load = origLoad;
    }
  });

  it('ships valid JSON schemas, SVG icon, private manifest, and strict .vscodeignore allowlist', () => {
    assert.equal(existsSync(resolve(EXTENSION_ROOT, 'LICENSE')), true, 'LICENSE must be synced by build');
    assert.equal(existsSync(resolve(EXTENSION_ROOT, 'media', 'rnex-activity.svg')), true);

    const rnexSchema = JSON.parse(
      readFileSync(resolve(EXTENSION_ROOT, 'schemas', 'rnex.schema.json'), 'utf8'),
    );
    const localSchema = JSON.parse(
      readFileSync(resolve(EXTENSION_ROOT, 'schemas', 'local.rnex.schema.json'), 'utf8'),
    );
    assert.equal(rnexSchema.type, 'object');
    assert.equal(localSchema.type, 'object');
    assert.ok(rnexSchema.properties.repos);
    assert.ok(rnexSchema.properties.plugins);
    assert.ok(localSchema.properties.repos);

    const pkg = JSON.parse(readFileSync(resolve(EXTENSION_ROOT, 'package.json'), 'utf8'));
    assert.equal(pkg.private, true, 'VS Code extension manifest must be marked private');
    assert.equal(pkg.publisher, 'unoxen');
    assert.equal(pkg.name, 'repo-nexus-vscode');
    assert.equal(Array.isArray(pkg.contributes.yamlValidation), true);
    assert.equal(pkg.contributes.yamlValidation.length, 2);

    const ignoreText = readFileSync(resolve(EXTENSION_ROOT, '.vscodeignore'), 'utf8');
    assert.match(ignoreText, /^\*\*$/m);
    assert.match(ignoreText, /^!dist\/extension\.js$/m);
    assert.match(ignoreText, /^!dist\/extension\.js\.LEGAL\.txt$/m);
    assert.match(ignoreText, /^!schemas\/rnex\.schema\.json$/m);
    assert.match(ignoreText, /^!schemas\/local\.rnex\.schema\.json$/m);
    assert.match(ignoreText, /^!media\/rnex-activity\.svg$/m);
    assert.match(ignoreText, /^dist\/\*\*\/\*\.map$/m);
    assert.doesNotMatch(ignoreText, /^!(tests|src)\b/m);
  });
});
