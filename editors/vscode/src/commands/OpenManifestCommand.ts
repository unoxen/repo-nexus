import * as path from 'node:path';
import * as vscode from 'vscode';
import type { ICommand, IStatusService, IWorkspaceFs } from '../contracts/interfaces';
import { InputValidationError } from '../contracts/types';
import { isPathInsideWorkspace } from '../utils/pathContainment';
import { requireWorkspaceRoot } from './commandHelpers';

const LOCAL_MANIFEST_TEMPLATE = `# ==============================================================================
# .local.rnex.yaml — Repo Nexus Local Configuration (Machine-Specific)
# ==============================================================================
# This file is gitignored. Use it to specify local repository paths, overrides,
# and enable/disable states for this workstation.

repos: {}
`;

export class OpenManifestCommand implements ICommand {
  public readonly id = 'rnex.openManifest';

  private readonly statusService: IStatusService;
  private readonly workspaceFs: IWorkspaceFs;

  public constructor(statusService: IStatusService, workspaceFs: IWorkspaceFs) {
    this.statusService = statusService;
    this.workspaceFs = workspaceFs;
  }

  public async execute(): Promise<void> {
    const cwd = await requireWorkspaceRoot(this.statusService, this.workspaceFs);
    const snapshotManifest = this.statusService.getSnapshot().manifestPath;
    const candidates = [
      ...(snapshotManifest ? [snapshotManifest] : []),
      path.join(cwd, 'rnex.yaml'),
      path.join(cwd, '.rnex.yaml'),
    ];

    for (const candidate of candidates) {
      if (!isPathInsideWorkspace(candidate, cwd, { allowNonExistent: true, allowVirtualRoot: true })) {
        continue;
      }
      if (await this.workspaceFs.exists(candidate)) {
        await this.workspaceFs.openTextDocument(candidate);
        return;
      }
    }

    const choice = await vscode.window.showWarningMessage(
      'Shared manifest (rnex.yaml) was not found.',
      'Initialize Workspace',
    );
    if (choice === 'Initialize Workspace') {
      await vscode.commands.executeCommand('rnex.init');
    }
  }
}

export class OpenLocalManifestCommand implements ICommand {
  public readonly id = 'rnex.openLocalManifest';

  private readonly statusService: IStatusService;
  private readonly workspaceFs: IWorkspaceFs;

  public constructor(statusService: IStatusService, workspaceFs: IWorkspaceFs) {
    this.statusService = statusService;
    this.workspaceFs = workspaceFs;
  }

  public async execute(): Promise<void> {
    const cwd = await requireWorkspaceRoot(this.statusService, this.workspaceFs);
    const localPath = path.join(cwd, '.local.rnex.yaml');
    if (!isPathInsideWorkspace(localPath, cwd, { allowNonExistent: true, allowVirtualRoot: true })) {
      throw new InputValidationError(
        'localPath',
        'Refusing to open or create .local.rnex.yaml outside the workspace root.',
      );
    }
    if (this.workspaceFs.writeFileExclusive) {
      await this.workspaceFs.writeFileExclusive(localPath, LOCAL_MANIFEST_TEMPLATE);
    } else if (!(await this.workspaceFs.exists(localPath))) {
      await this.workspaceFs.writeFile(localPath, LOCAL_MANIFEST_TEMPLATE);
    }
    await this.workspaceFs.openTextDocument(localPath);
  }
}
