/**
 * @file esbuild.config.mjs
 * @description Single-responsibility build pipeline for the Repo Nexus (`rnex`)
 * VS Code extension. Validates required input artifacts, synchronizes the
 * canonical Apache-2.0 `LICENSE` from the repository root (preserving DRY),
 * cleans stale build outputs, and bundles `src/extension.ts` into a single
 * CommonJS artifact (`dist/extension.js`) targeting the VS Code Extension Host.
 *
 * Architectural Layer: Build & Packaging Infrastructure (`editors/vscode/`).
 * Extension Points: Additional entry points or esbuild plugins can be registered
 * in `createEsbuildOptions` without modifying filesystem preparation helpers.
 */

import * as esbuild from 'esbuild';
import { copyFileSync, existsSync, mkdirSync, rmSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

/**
 * Immutable build configuration contract resolved relative to `editors/vscode/`.
 * Centralizes all file paths, target runtime constraints, and environment flags
 * to eliminate hardcoded magic values across build steps.
 */
const EXTENSION_ROOT = dirname(fileURLToPath(import.meta.url));

const BUILD_CONFIG = Object.freeze({
  extensionRoot: EXTENSION_ROOT,
  entryPointPath: resolve(EXTENSION_ROOT, 'src', 'extension.ts'),
  distDirPath: resolve(EXTENSION_ROOT, 'dist'),
  outfilePath: resolve(EXTENSION_ROOT, 'dist', 'extension.js'),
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

/**
 * Validates that all required upstream files exist prior to mutating build state
 * (Fail-Fast principle).
 *
 * @param {typeof BUILD_CONFIG} config - Read-only build configuration contract.
 * @returns {void} Completes silently when all required files exist.
 * @throws {Error} When the entry point or repository root `LICENSE` is missing.
 * @sideEffects Reads filesystem metadata via `existsSync`.
 */
function assertRequiredInputs(config) {
  // Verify the TypeScript extension entry point exists before invoking esbuild.
  if (!existsSync(config.entryPointPath)) {
    throw new Error(`Missing extension entry point: ${config.entryPointPath}`);
  }

  // Verify the canonical root LICENSE exists so `.vsix` packages remain compliant.
  if (!existsSync(config.rootLicensePath)) {
    throw new Error(`Missing repository root LICENSE: ${config.rootLicensePath}`);
  }

  // Verify required static extension assets (schemas & Activity Bar icon) exist.
  for (const assetPath of config.requiredAssetPaths) {
    if (!existsSync(assetPath)) {
      throw new Error(`Missing required extension asset: ${assetPath}`);
    }
  }
}

/**
 * Prepares a clean `dist/` directory and copies the root `LICENSE` into the
 * extension root so `@vscode/vsce` packages it without duplicating tracked files.
 *
 * @param {typeof BUILD_CONFIG} config - Read-only build configuration contract.
 * @returns {void} Deterministic filesystem state ready for bundling.
 * @sideEffects Recreates `dist/` and writes `editors/vscode/LICENSE`.
 */
function prepareBuildWorkspace(config) {
  // Remove stale bundle artifacts to guarantee deterministic `.vsix` contents.
  rmSync(config.distDirPath, { recursive: true, force: true });
  mkdirSync(config.distDirPath, { recursive: true });

  // Synchronize the canonical root Apache-2.0 license into the extension folder.
  copyFileSync(config.rootLicensePath, config.localLicensePath);
}

/**
 * Constructs the deterministic esbuild options object from the validated build
 * configuration contract.
 *
 * @param {typeof BUILD_CONFIG} config - Read-only build configuration contract.
 * @returns {import('esbuild').BuildOptions} Pure esbuild configuration object.
 * @pure
 */
function createEsbuildOptions(config) {
  return {
    entryPoints: [config.entryPointPath],
    outfile: config.outfilePath,
    bundle: true,
    platform: config.platform,
    target: config.nodeTarget,
    format: config.format,
    external: [...config.externalModules],
    minify: true,
    sourcemap: config.enableSourcemap,
    legalComments: 'linked',
    logLevel: 'info',
  };
}

/**
 * Executes the end-to-end extension build workflow.
 *
 * @returns {Promise<void>} Resolves once `dist/extension.js` and `LICENSE` are written.
 * @throws {Error} Propagates validation or bundling failures with non-zero exit code.
 * @sideEffects Writes build outputs to `editors/vscode/dist/` and `editors/vscode/LICENSE`.
 */
async function runBuild() {
  assertRequiredInputs(BUILD_CONFIG);
  prepareBuildWorkspace(BUILD_CONFIG);
  await esbuild.build(createEsbuildOptions(BUILD_CONFIG));
}

runBuild().catch((error) => {
  const message = error instanceof Error ? error.message : String(error);
  process.stderr.write(`[repo-nexus-vscode] Build failed: ${message}\n`);
  process.exitCode = 1;
});
