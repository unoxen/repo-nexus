import * as vscode from 'vscode';
import type { ICliGateway } from '../contracts/ICliGateway';
import type { ICommand } from '../contracts/ICommand';
import type { IConfigService } from '../contracts/IConfigService';
import type { ILogger } from '../contracts/ILogger';
import type { IStatusService } from '../contracts/IStatusService';
import type { IWorkspaceFs } from '../contracts/IWorkspaceFs';
import { redactUrlCredentials, validateRepoName } from '../utils/sanitizeCliArg';
import type { RepoTreeNode } from '../views/NexusTreeProvider';
import { OperationQueue, requireWorkspaceRoot, runStreamingWithProgress } from './commandHelpers';

export class CloneCommand implements ICommand {
  public readonly id = 'rnex.clone';

  private readonly cliGateway: ICliGateway;
  private readonly configService: IConfigService;
  private readonly statusService: IStatusService;
  private readonly workspaceFs: IWorkspaceFs;
  private readonly logger: ILogger;
  private readonly queue: OperationQueue;

  public constructor(
    cliGateway: ICliGateway,
    configService: IConfigService,
    statusService: IStatusService,
    workspaceFs: IWorkspaceFs,
    logger: ILogger,
    queue?: OperationQueue,
  ) {
    this.cliGateway = cliGateway;
    this.configService = configService;
    this.statusService = statusService;
    this.workspaceFs = workspaceFs;
    this.logger = logger;
    this.queue = queue ?? new OperationQueue();
  }

  public async execute(): Promise<void> {
    const cwd = await requireWorkspaceRoot(this.statusService, this.workspaceFs);
    await this.queue.enqueue(async () => {
      this.statusService.setRefreshing('cloning...');
      try {
        const result = await runStreamingWithProgress({
          title: 'Repo Nexus: Cloning member repositories...',
          args: ['clone'],
          cwd,
          cliGateway: this.cliGateway,
          configService: this.configService,
          logger: this.logger,
          cancellable: true,
        });
        if (!result.cancelled) {
          await vscode.window.showInformationMessage('Repo Nexus: Member repositories cloned.');
        }
      } finally {
        await this.statusService.refresh('clone');
      }
    });
  }
}

export class CloneSingleRepoCommand implements ICommand {
  public readonly id = 'rnex.repo.clone';

  private readonly cliGateway: ICliGateway;
  private readonly configService: IConfigService;
  private readonly statusService: IStatusService;
  private readonly workspaceFs: IWorkspaceFs;
  private readonly logger: ILogger;
  private readonly queue: OperationQueue;

  public constructor(
    cliGateway: ICliGateway,
    configService: IConfigService,
    statusService: IStatusService,
    workspaceFs: IWorkspaceFs,
    logger: ILogger,
    queue?: OperationQueue,
  ) {
    this.cliGateway = cliGateway;
    this.configService = configService;
    this.statusService = statusService;
    this.workspaceFs = workspaceFs;
    this.logger = logger;
    this.queue = queue ?? new OperationQueue();
  }

  public async execute(target?: unknown): Promise<void> {
    const cwd = await requireWorkspaceRoot(this.statusService, this.workspaceFs);
    let repoName = extractRepoName(target);

    if (!repoName) {
      const uncloned = this.statusService
        .getSnapshot()
        .repos.filter((repo) => repo.enabled && !repo.cloned);
      if (uncloned.length === 0) {
        await vscode.window.showInformationMessage('All enabled member repositories are already cloned.');
        return;
      }
      const picked = await vscode.window.showQuickPick(
        uncloned.map((repo) => ({
          label: repo.name,
          ...(repo.url ? { description: redactUrlCredentials(repo.url) } : {}),
        })),
        { placeHolder: 'Select an uncloned repository to clone' },
      );
      if (!picked) {
        return;
      }
      repoName = picked.label;
    }

    const safeName = validateRepoName(repoName);
    await this.queue.enqueue(async () => {
      this.statusService.setRefreshing(`cloning ${safeName}...`);
      try {
        const result = await runStreamingWithProgress({
          title: `Repo Nexus: Cloning "${safeName}"...`,
          args: ['repo', 'clone', safeName],
          cwd,
          cliGateway: this.cliGateway,
          configService: this.configService,
          logger: this.logger,
          cancellable: true,
        });
        if (!result.cancelled) {
          await vscode.window.showInformationMessage(`Repo Nexus: Cloned "${safeName}".`);
        }
      } finally {
        await this.statusService.refresh('repo-clone');
      }
    });
  }
}

function extractRepoName(target: unknown): string | undefined {
  if (typeof target === 'string' && target.trim().length > 0) {
    return target;
  }
  if (
    target !== null &&
    typeof target === 'object' &&
    'kind' in target &&
    (target as RepoTreeNode).kind === 'repo'
  ) {
    return (target as RepoTreeNode).repo.name;
  }
  return undefined;
}
