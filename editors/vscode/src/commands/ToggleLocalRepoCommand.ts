import * as vscode from 'vscode';
import type { ICliGateway } from '../contracts/ICliGateway';
import type { ICommand } from '../contracts/ICommand';
import type { ILogger } from '../contracts/ILogger';
import type { IStatusService } from '../contracts/IStatusService';
import type { IWorkspaceFs } from '../contracts/IWorkspaceFs';
import { CliExecutionError, type MemberRepoStatus } from '../contracts/types';
import { formatRepoDescription } from '../helpers/formatStatusBadge';
import { validateRepoName } from '../utils/sanitizeCliArg';
import type { RepoTreeNode } from '../views/NexusTreeProvider';
import { requireWorkspaceRoot } from './commandHelpers';

export class ToggleLocalRepoCommand implements ICommand {
  public readonly id = 'rnex.repo.toggleLocal';

  private readonly cliGateway: ICliGateway;
  private readonly statusService: IStatusService;
  private readonly workspaceFs: IWorkspaceFs;
  private readonly logger: ILogger;

  public constructor(
    cliGateway: ICliGateway,
    statusService: IStatusService,
    workspaceFs: IWorkspaceFs,
    logger: ILogger,
  ) {
    this.cliGateway = cliGateway;
    this.statusService = statusService;
    this.workspaceFs = workspaceFs;
    this.logger = logger;
  }

  public async execute(target?: unknown): Promise<void> {
    const cwd = await requireWorkspaceRoot(this.statusService, this.workspaceFs);
    const snapshot = this.statusService.getSnapshot();
    const repo = await this.resolveTargetRepo(target, snapshot.repos);
    if (!repo) {
      return;
    }

    const safeName = validateRepoName(repo.name);
    const nextEnabled = !repo.enabled;
    const flag = nextEnabled ? '--enable' : '--disable';

    this.logger.info(`Setting local override for "${safeName}": ${flag}`);
    const result = await this.cliGateway.run(['repo', 'set', safeName, flag, '--local'], { cwd });
    if (result.exitCode !== 0) {
      throw new CliExecutionError(
        `rnex repo set ${safeName} ${flag} --local`,
        result.exitCode,
        result.stderr,
      );
    }

    await this.statusService.refresh('toggle-local');
    await vscode.window.showInformationMessage(
      `Repo Nexus: ${nextEnabled ? 'Enabled' : 'Disabled'} "${safeName}" in .local.rnex.yaml.`,
    );
  }

  private async resolveTargetRepo(
    target: unknown,
    repos: readonly MemberRepoStatus[],
  ): Promise<MemberRepoStatus | undefined> {
    if (
      target !== null &&
      typeof target === 'object' &&
      'kind' in target &&
      (target as RepoTreeNode).kind === 'repo'
    ) {
      return (target as RepoTreeNode).repo;
    }

    if (typeof target === 'string' && target.trim().length > 0) {
      const found = repos.find((r) => r.name === target);
      if (found) {
        return found;
      }
      return {
        name: target,
        state: 'cloned',
        enabled: true,
        disabledLocally: false,
        cloned: true,
        dirty: false,
        readonly: false,
      };
    }

    if (repos.length === 0) {
      await vscode.window.showInformationMessage('No member repositories found in workspace.');
      return undefined;
    }

    const picked = await vscode.window.showQuickPick(
      repos.map((repo) => ({
        label: repo.name,
        description: formatRepoDescription(repo),
        detail: repo.enabled
          ? 'Disable locally in .local.rnex.yaml'
          : 'Enable locally in .local.rnex.yaml',
        repo,
      })),
      { placeHolder: 'Select a repository to toggle local enabled state' },
    );

    return picked?.repo;
  }
}
