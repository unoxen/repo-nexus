import * as fs from 'node:fs';
import * as path from 'node:path';
import * as vscode from 'vscode';
import type { ICommand } from '../contracts/ICommand';
import type { IStatusService } from '../contracts/IStatusService';
import type { IWorkspaceFs } from '../contracts/IWorkspaceFs';
import { InputValidationError, type MemberRepoStatus } from '../contracts/types';
import type { RepoTreeNode } from '../views/NexusTreeProvider';
import { requireWorkspaceRoot } from './commandHelpers';

function isPathInsideWorkspace(targetPath: string, workspaceRoot: string): boolean {
  const resolvedRoot = path.resolve(workspaceRoot);
  const resolvedTarget = path.resolve(targetPath);
  const rel = path.relative(resolvedRoot, resolvedTarget);
  if (rel.length === 0 || rel.startsWith('..') || path.isAbsolute(rel)) {
    return false;
  }
  try {
    const realRoot = fs.realpathSync(resolvedRoot);
    const realTarget = fs.realpathSync(resolvedTarget);
    const realRel = path.relative(realRoot, realTarget);
    return realRel.length > 0 && !realRel.startsWith('..') && !path.isAbsolute(realRel);
  } catch {
    return false;
  }
}

async function resolveClonedRepo(
  target: unknown,
  statusService: IStatusService,
  placeHolder: string,
): Promise<MemberRepoStatus | undefined> {
  if (
    target !== null &&
    typeof target === 'object' &&
    'kind' in target &&
    (target as RepoTreeNode).kind === 'repo'
  ) {
    return (target as RepoTreeNode).repo;
  }

  const clonedRepos = statusService.getSnapshot().repos.filter((repo) => repo.cloned);
  if (clonedRepos.length === 0) {
    await vscode.window.showInformationMessage('No cloned member repositories available.');
    return undefined;
  }

  const picked = await vscode.window.showQuickPick(
    clonedRepos.map((repo) => ({
      label: repo.name,
      ...(repo.branch ? { description: repo.branch } : {}),
      repo,
    })),
    { placeHolder },
  );
  return picked?.repo;
}

export class OpenRepoInTerminalCommand implements ICommand {
  public readonly id = 'rnex.repo.openInTerminal';

  private readonly statusService: IStatusService;
  private readonly workspaceFs: IWorkspaceFs;

  public constructor(statusService: IStatusService, workspaceFs: IWorkspaceFs) {
    this.statusService = statusService;
    this.workspaceFs = workspaceFs;
  }

  public async execute(target?: unknown): Promise<void> {
    const workspaceRoot = await requireWorkspaceRoot(this.statusService, this.workspaceFs);
    const repo = await resolveClonedRepo(
      target,
      this.statusService,
      'Select a cloned repository to open in terminal',
    );
    if (!repo || !repo.cloned || !repo.localPath) {
      return;
    }
    if (!isPathInsideWorkspace(repo.localPath, workspaceRoot)) {
      throw new InputValidationError(
        'localPath',
        `Refusing to open terminal outside workspace root for "${repo.name}".`,
      );
    }
    this.workspaceFs.openInTerminal(`rnex: ${repo.name}`, repo.localPath);
  }
}

export class RevealRepoInExplorerCommand implements ICommand {
  public readonly id = 'rnex.repo.revealInExplorer';

  private readonly statusService: IStatusService;
  private readonly workspaceFs: IWorkspaceFs;

  public constructor(statusService: IStatusService, workspaceFs: IWorkspaceFs) {
    this.statusService = statusService;
    this.workspaceFs = workspaceFs;
  }

  public async execute(target?: unknown): Promise<void> {
    const workspaceRoot = await requireWorkspaceRoot(this.statusService, this.workspaceFs);
    const repo = await resolveClonedRepo(
      target,
      this.statusService,
      'Select a cloned repository to reveal in Explorer',
    );
    if (!repo || !repo.cloned || !repo.localPath) {
      return;
    }
    if (!isPathInsideWorkspace(repo.localPath, workspaceRoot)) {
      throw new InputValidationError(
        'localPath',
        `Refusing to reveal path outside workspace root for "${repo.name}".`,
      );
    }
    await this.workspaceFs.revealInExplorer(repo.localPath);
  }
}
