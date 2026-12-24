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
    assert.ok(rnexSchema.definitions.vscodePlugin.properties.folders);
    assert.ok(rnexSchema.definitions.repoEntry.properties.mode);
    assert.ok(rnexSchema.definitions.repoEntry.properties.access);
    assert.ok(localSchema.properties.plugins.properties.vscode.properties.folders);

    const repoPattern = new RegExp(rnexSchema.properties.repos.propertyNames.pattern);
    for (const badName of ['.', '..', '-leading', 'foo..bar', 'a/b']) {
      assert.equal(repoPattern.test(badName), false, `Schema must reject repo key "${badName}"`);
    }
    for (const goodName of ['backend-api', 'svc_v2.0', '_internal']) {
      assert.equal(repoPattern.test(goodName), true, `Schema must allow repo key "${goodName}"`);
    }

    // Verify all declared top-level sections & plugin keys in templates/rnex.example.yaml are allowed by rnex.schema.json
    const exampleYaml = readFileSync(
      resolve(EXTENSION_ROOT, '..', '..', 'templates', 'rnex.example.yaml'),
      'utf8',
    );
    const topLevelKeys = new Set();
    const repoKeys = new Set();
    const repoFieldKeys = new Set();
    let curTop = '';
    for (const rawLine of exampleYaml.split(/\r?\n/)) {
      const noComment = rawLine.replace(/#.*$/, '');
      if (!noComment.trim()) continue;
      const indent = rawLine.length - rawLine.trimStart().length;
      const keyMatch = /^([A-Za-z0-9._-]+):/.exec(noComment.trim());
      if (!keyMatch) continue;
      if (indent === 0) {
        curTop = keyMatch[1];
        topLevelKeys.add(curTop);
      } else if (curTop === 'repos' && indent === 2) {
        repoKeys.add(keyMatch[1]);
      } else if (curTop === 'repos' && indent === 4) {
        repoFieldKeys.add(keyMatch[1]);
      }
    }
    for (const k of topLevelKeys) {
      assert.ok(k in rnexSchema.properties, `Template top-level key "${k}" missing from rnex.schema.json`);
    }
    for (const r of repoKeys) {
      assert.equal(repoPattern.test(r), true, `Template repo "${r}" rejected by schema`);
    }
    for (const f of repoFieldKeys) {
      assert.ok(f in rnexSchema.definitions.repoEntry.properties, `Template repo field "${f}" missing from schema`);
    }

    const pkg = JSON.parse(readFileSync(resolve(EXTENSION_ROOT, 'package.json'), 'utf8'));
    assert.equal(pkg.private, true, 'VS Code extension manifest must be marked private');
    assert.equal(pkg.publisher, 'unoxen');
    assert.equal(pkg.name, 'repo-nexus-vscode');
    assert.equal(pkg.capabilities.untrustedWorkspaces.supported, 'limited');
    assert.equal(pkg.contributes.configuration.properties['rnex.cliPath'].scope, 'machine');
    assert.equal(
      pkg.contributes.configuration.properties['rnex.workspace.autoSyncOnManifestSave'].scope,
      'machine',
    );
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

  it('disables CLI monitoring and auto-sync in Restricted Mode until workspace trust is granted', async () => {
    const bundlePath = resolve(EXTENSION_ROOT, 'dist', 'extension.js');
    delete require.cache[bundlePath];

    const mockVscode = createMockVscode({
      isTrusted: false,
      workspaceFolders: ['/tmp/untrusted-ws'],
      config: { 'status.pollIntervalSeconds': 0, 'workspace.autoSyncOnManifestSave': true },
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

      // No filesystem watchers should start in Restricted Mode
      assert.equal(mockVscode.__state.watchers.length, 0);
      assert.equal(
        mockVscode.__state.executedCommands.some(
          (c) => c.id === 'setContext' && c.args[0] === 'rnex.untrusted' && c.args[1] === true,
        ),
        true,
      );

      // Saving a manifest in Restricted Mode must never trigger rnex.sync
      for (const listener of mockVscode.__state.saveListeners) {
        listener({ uri: { fsPath: '/tmp/untrusted-ws/rnex.yaml' } });
      }
      assert.equal(
        mockVscode.__state.executedCommands.some((c) => c.id === 'rnex.sync'),
        false,
      );

      // Attempting CLI status while untrusted is blocked with WorkspaceUntrustedError warning
      await mockVscode.commands.executeCommand('rnex.status');
      assert.equal(
        mockVscode.__state.warningMessages.some((m) => /Restricted Mode/i.test(m.msg)),
        true,
      );

      // Granting trust starts status watchers and clears untrusted context
      mockVscode.__state.grantTrust();
      assert.ok(mockVscode.__state.watchers.length > 0);
      assert.equal(
        mockVscode.__state.executedCommands.some(
          (c) => c.id === 'setContext' && c.args[0] === 'rnex.untrusted' && c.args[1] === false,
        ),
        true,
      );

      // Both subscription disposal and explicit deactivate() remain idempotent
      ctx.subscriptions[0].dispose();
      ext.deactivate();
    } finally {
      Module._load = origLoad;
    }
  });
});
