#!/usr/bin/env node
/**
 * Shared VS Code extension VSIX verification & packaging script used by
 * vscode-ci.yml and vscode-release.yml to prevent drift between CI and release.
 */
import { execFileSync } from 'node:child_process';
import { existsSync, readdirSync, readFileSync, rmSync } from 'node:fs';
import { createRequire } from 'node:module';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = dirname(fileURLToPath(import.meta.url));
const extRoot = resolve(__dirname, '..');
const isPrerelease = process.argv.includes('--pre-release') || process.env.IS_PRERELEASE === 'true';
const expectedVsix = process.env.EXPECTED_VSIX || '';

// 1. Inspect files included by vsce allowlist before packaging
const manifestFilesRaw = execFileSync(
  'npx',
  ['--no-install', '@vscode/vsce', 'ls'],
  { cwd: extRoot, encoding: 'utf8' },
);
const manifestFiles = manifestFilesRaw
  .split(/\r?\n/)
  .map((line) => line.trim())
  .filter(Boolean);

for (const file of manifestFiles) {
  if (/^(node_modules|src|tests|scripts|\.test-dist)\/|\.map$|\.vsix$/.test(file)) {
    console.error(`Forbidden entry detected in VSIX allowlist: ${file}`);
    process.exit(1);
  }
}

const requiredFiles = [
  'package.json',
  'dist/extension.js',
  'LICENSE',
  'schemas/rnex.schema.json',
  'schemas/local.rnex.schema.json',
  'media/rnex-activity.svg',
];
for (const req of requiredFiles) {
  if (!manifestFiles.includes(req)) {
    console.error(`Required VSIX entry missing: ${req}`);
    process.exit(1);
  }
}

// 2. Clean stale VSIX files and package cleanly
for (const entry of readdirSync(extRoot)) {
  if (entry.endsWith('.vsix')) {
    rmSync(resolve(extRoot, entry), { force: true });
  }
}

const pkgArgs = ['--no-install', '@vscode/vsce', 'package', '--no-dependencies'];
if (isPrerelease) {
  pkgArgs.push('--pre-release');
}
execFileSync('npx', pkgArgs, { cwd: extRoot, stdio: 'inherit' });

const pkgJson = JSON.parse(readFileSync(resolve(extRoot, 'package.json'), 'utf8'));
const targetVsix = expectedVsix || `${pkgJson.name}-${pkgJson.version}.vsix`;
if (!existsSync(resolve(extRoot, targetVsix))) {
  console.error(`Expected VSIX artifact "${targetVsix}" was not produced.`);
  process.exit(1);
}

// 3. Bundle load smoke check with empty vscode mock
const require = createRequire(import.meta.url);
const Module = require('node:module');
const origLoad = Module._load;
Module._load = function (request) {
  if (request === 'vscode') return {};
  return origLoad.apply(this, arguments);
};
try {
  const ext = require(resolve(extRoot, 'dist', 'extension.js'));
  if (typeof ext.activate !== 'function' || typeof ext.deactivate !== 'function') {
    throw new Error('Bundled dist/extension.js must export activate() and deactivate()');
  }
} finally {
  Module._load = origLoad;
}

console.log(`Verified VSIX allowlist, packaged ${targetVsix}, and smoke-tested bundle exports.`);
