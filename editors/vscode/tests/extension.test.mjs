import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';
import { existsSync, readFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = dirname(fileURLToPath(import.meta.url));
const EXTENSION_ROOT = resolve(__dirname, '..');
const require = createRequire(import.meta.url);

describe('repo-nexus-vscode extension contract', () => {
  it('bundles dist/extension.js and exports activate/deactivate without side effects', () => {
    const bundlePath = resolve(EXTENSION_ROOT, 'dist', 'extension.js');
    assert.equal(existsSync(bundlePath), true, 'dist/extension.js must exist after build');

    const Module = require('node:module');
    const origLoad = Module._load;
    Module._load = function (request, parent, isMain) {
      if (request === 'vscode') return {};
      return origLoad.apply(this, arguments);
    };
    try {
      const ext = require(bundlePath);
      assert.equal(typeof ext.activate, 'function');
      assert.equal(typeof ext.deactivate, 'function');
      const ctx = { subscriptions: [] };
      assert.equal(ext.activate(ctx), undefined);
      assert.equal(ctx.subscriptions.length, 0);
      assert.equal(ext.deactivate(), undefined);
    } finally {
      Module._load = origLoad;
    }
  });

  it('copies root LICENSE and keeps package.json private', () => {
    assert.equal(existsSync(resolve(EXTENSION_ROOT, 'LICENSE')), true, 'LICENSE must be synced by build');
    const pkg = JSON.parse(readFileSync(resolve(EXTENSION_ROOT, 'package.json'), 'utf8'));
    assert.equal(pkg.private, true, 'VS Code extension manifest must be marked private');
  });

  it('excludes sourcemaps and tests from .vscodeignore allowlist', () => {
    const ignoreText = readFileSync(resolve(EXTENSION_ROOT, '.vscodeignore'), 'utf8');
    assert.match(ignoreText, /^\*\*$/m);
    assert.match(ignoreText, /^!dist\/extension\.js$/m);
    assert.match(ignoreText, /^!dist\/extension\.js\.LEGAL\.txt$/m);
    assert.match(ignoreText, /^dist\/\*\*\/\*\.map$/m);
    assert.doesNotMatch(ignoreText, /^!(tests|src)\b/m);
  });
});
