/**
 * @file esbuild.config.mjs
 * @description Build pipeline for Repo Nexus (`rnex`) VS Code extension.
 * Supports `--test` to compile `src/**\/*.ts` cleanly into `.test-dist/` for fast
 * isolated unit tests, or default production bundling into `dist/extension.js`.
 */

import * as esbuild from 'esbuild';
import { copyFileSync, existsSync, mkdirSync, readdirSync, rmSync, statSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const EXTENSION_ROOT = dirname(fileURLToPath(import.meta.url));
const IS_TEST_BUILD = process.argv.includes('--test');

const BUILD_CONFIG = Object.freeze({
  extensionRoot: EXTENSION_ROOT,
  srcDirPath: resolve(EXTENSION_ROOT, 'src'),
  entryPointPath: resolve(EXTENSION_ROOT, 'src', 'extension.ts'),
  distDirPath: resolve(EXTENSION_ROOT, 'dist'),
  outfilePath: resolve(EXTENSION_ROOT, 'dist', 'extension.js'),
  testDistDirPath: resolve(EXTENSION_ROOT, '.test-dist'),
  rootLicensePath: resolve(EXTENSION_ROOT, '..', '..', 'LICENSE'),
  localLicensePath: resolve(EXTENSION_ROOT, 'LICENSE'),
  requiredAssetPaths: Object.freeze([
    resolve(EXTENSION_ROOT, 'schemas', 'rnex.schema.json'),
    resolve(EXTENSION_ROOT, 'schemas', 'local.rnex.schema.json'),
    resolve(EXTENSION_ROOT, 'media', 'rnex-activity.svg'),
  ]),
  nodeTarget: 'node20',
  platform: 'node',
  format: 'cjs',
  externalModules: Object.freeze(['vscode']),
  enableSourcemap: process.env.RNEX_VSCODE_SOURCEMAP === '1',
});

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

function assertRequiredInputs(config) {
  if (!existsSync(config.entryPointPath)) {
    throw new Error(`Missing extension entry point: ${config.entryPointPath}`);
  }
  if (!existsSync(config.rootLicensePath)) {
    throw new Error(`Missing repository root LICENSE: ${config.rootLicensePath}`);
  }
  for (const assetPath of config.requiredAssetPaths) {
    if (!existsSync(assetPath)) {
      throw new Error(`Missing required extension asset: ${assetPath}`);
    }
  }
}

async function runBuild() {
  if (IS_TEST_BUILD) {
    rmSync(BUILD_CONFIG.testDistDirPath, { recursive: true, force: true });
    await esbuild.build({
      entryPoints: collectTsFiles(BUILD_CONFIG.srcDirPath),
      outdir: BUILD_CONFIG.testDistDirPath,
      outbase: BUILD_CONFIG.srcDirPath,
      bundle: false,
      platform: BUILD_CONFIG.platform,
      target: BUILD_CONFIG.nodeTarget,
      format: BUILD_CONFIG.format,
      logLevel: 'silent',
    });
    return;
  }

  assertRequiredInputs(BUILD_CONFIG);
  rmSync(BUILD_CONFIG.distDirPath, { recursive: true, force: true });
  mkdirSync(BUILD_CONFIG.distDirPath, { recursive: true });
  copyFileSync(BUILD_CONFIG.rootLicensePath, BUILD_CONFIG.localLicensePath);

  await esbuild.build({
    entryPoints: [BUILD_CONFIG.entryPointPath],
    outfile: BUILD_CONFIG.outfilePath,
    bundle: true,
    platform: BUILD_CONFIG.platform,
    target: BUILD_CONFIG.nodeTarget,
    format: BUILD_CONFIG.format,
    external: [...BUILD_CONFIG.externalModules],
    minify: true,
    sourcemap: BUILD_CONFIG.enableSourcemap,
    legalComments: 'linked',
    logLevel: 'info',
  });
}

runBuild().catch((error) => {
  const message = error instanceof Error ? error.message : String(error);
  process.stderr.write(`[repo-nexus-vscode] Build failed: ${message}\n`);
  process.exitCode = 1;
});
