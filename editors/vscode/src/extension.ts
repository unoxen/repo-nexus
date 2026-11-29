/**
 * @file src/extension.ts
 * @description Extension Host lifecycle entry point (Composition Root) for the
 * Repo Nexus (`rnex`) VS Code extension.
 *
 * Single Responsibility: Manages VS Code extension activation and deactivation
 * lifecycle hooks. Currently operates as a minimal, zero-side-effect shell to
 * validate dual-track isolation, strict TypeScript compilation, bundling, and
 * `.vsix` packaging prior to registering commands, CLI adapters, or UI views.
 *
 * Architectural Layer: Application Entry Point / Composition Root.
 * Extension Points: Future command controllers, workspace watchers, and tree
 * view providers will be wired into `context.subscriptions` inside `activate`.
 */

import type * as vscode from 'vscode';

/**
 * Invoked by the VS Code Extension Host when the extension is activated.
 *
 * @param _context - Scoped extension lifecycle context provided by VS Code for
 *   registering disposables, state storage, and extension metadata.
 * @returns Deterministic void completion with zero runtime side effects.
 * @pure
 */
export function activate(_context: vscode.ExtensionContext): void {
  // Intentional no-op stub for the isolated extension shell (Unit 2).
  // Disposables and domain adapters will be registered here in subsequent units.
}

/**
 * Invoked by the VS Code Extension Host prior to unloading the extension.
 *
 * @returns Deterministic void completion with zero runtime side effects.
 * @pure
 */
export function deactivate(): void {
  // Intentional no-op cleanup hook; all resources will be managed via Disposables.
}
