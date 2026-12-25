import * as vscode from 'vscode';
import type { ICommand, IStatusService, IWorkspaceFs } from '../contracts/interfaces';
import { InputValidationError, type MemberRepoStatus } from '../contracts/types';
import { isPathInsideWorkspace } from '../utils/pathContainment';
import { extractRepoTreeNode, requireWorkspaceRoot } from './commandHelpers';

async function resolveClonedRepo(
  target: unknown,
  statusService: IStatusService,
  placeHolder: string,
): Promise<MemberRepoStatus | undefined> {
  const fromNode = extractRepoTreeNode(target);
  if (fromNode) return fromNode;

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

abstract class BaseRepoPathActionCommand implements ICommand {
  public abstract readonly id: string;
  protected abstract readonly pickPlaceholder: string;
  protected abstract readonly escapeErrorAction: string;

  protected readonly statusService: IStatusService;
  protected readonly workspaceFs: IWorkspaceFs;

  public constructor(statusService: IStatusService, workspaceFs: IWorkspaceFs) {
    this.statusService = statusService;
    this.workspaceFs = workspaceFs;
  }

  protected abstract runAction(repo: MemberRepoStatus, localPath: string): Promise<void> | void;

  public async execute(target?: unknown): Promise<void> {
    const workspaceRoot = await requireWorkspaceRoot(this.statusService, this.workspaceFs);
    const repo = await resolveClonedRepo(target, this.statusService, this.pickPlaceholder);
    if (!repo || !repo.cloned || !repo.localPath) return;

    if (!isPathInsideWorkspace(repo.localPath, workspaceRoot)) {
      throw new InputValidationError(
        'localPath',
        `Refusing to ${this.escapeErrorAction} outside workspace root for "${repo.name}".`,
      );
    }
    await this.runAction(repo, repo.localPath);
  }
}

export class OpenRepoInTerminalCommand extends BaseRepoPathActionCommand {
  public readonly id = 'rnex.repo.openInTerminal';
  protected readonly pickPlaceholder = 'Select a cloned repository to open in terminal';
  protected readonly escapeErrorAction = 'open terminal';

  protected runAction(repo: MemberRepoStatus, localPath: string): void {
    this.workspaceFs.openInTerminal(`rnex: ${repo.name}`, localPath);
  }
}

export class RevealRepoInExplorerCommand extends BaseRepoPathActionCommand {
  public readonly id = 'rnex.repo.revealInExplorer';
  protected readonly pickPlaceholder = 'Select a cloned repository to reveal in Explorer';
  protected readonly escapeErrorAction = 'reveal path';

  protected async runAction(_repo: MemberRepoStatus, localPath: string): Promise<void> {
    await this.workspaceFs.revealInExplorer(localPath);
  }
}
