import * as vscode from 'vscode';
import type {
  ICliGateway,
  ICommand,
  IConfigService,
  ILogger,
  IStatusService,
  IWorkspaceFs,
} from '../contracts/interfaces';
import { redactUrlCredentials, validateRepoName } from '../utils/sanitizeCliArg';
import {
  OperationQueue,
  executeQueuedCliCommand,
  extractRepoName,
  requireWorkspaceRoot,
} from './commandHelpers';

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
    await executeQueuedCliCommand({
      queue: this.queue,
      statusService: this.statusService,
      refreshingLabel: 'cloning...',
      refreshReason: 'clone',
      title: 'Repo Nexus: Cloning member repositories...',
      args: ['clone'],
      cwd,
      cliGateway: this.cliGateway,
      configService: this.configService,
      logger: this.logger,
      cancellable: true,
      successMessage: 'Repo Nexus: Member repositories cloned.',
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
      const uncloned = this.statusService.getSnapshot().repos.filter((r) => r.enabled && !r.cloned);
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
      if (!picked) return;
      repoName = picked.label;
    }

    const safeName = validateRepoName(repoName);
    await executeQueuedCliCommand({
      queue: this.queue,
      statusService: this.statusService,
      refreshingLabel: `cloning ${safeName}...`,
      refreshReason: 'repo-clone',
      title: `Repo Nexus: Cloning "${safeName}"...`,
      args: ['repo', 'clone', safeName],
      cwd,
      cliGateway: this.cliGateway,
      configService: this.configService,
      logger: this.logger,
      cancellable: true,
      successMessage: `Repo Nexus: Cloned "${safeName}".`,
    });
  }
}
