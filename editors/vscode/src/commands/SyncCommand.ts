import * as vscode from 'vscode';
import type { ICliGateway } from '../contracts/ICliGateway';
import type { ICommand } from '../contracts/ICommand';
import type { IConfigService } from '../contracts/IConfigService';
import type { ILogger } from '../contracts/ILogger';
import type { IStatusService } from '../contracts/IStatusService';
import type { IWorkspaceFs } from '../contracts/IWorkspaceFs';
import { OperationQueue, requireWorkspaceRoot, runStreamingWithProgress } from './commandHelpers';

export class SyncCommand implements ICommand {
  public readonly id = 'rnex.sync';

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
      this.statusService.setRefreshing('syncing...');
      try {
        const result = await runStreamingWithProgress({
          title: 'Repo Nexus: Syncing workspace & AI context...',
          args: ['sync', '-y'],
          cwd,
          cliGateway: this.cliGateway,
          configService: this.configService,
          logger: this.logger,
          cancellable: true,
        });
        if (!result.cancelled) {
          await vscode.window.showInformationMessage('Repo Nexus workspace synced.');
        }
      } finally {
        await this.statusService.refresh('sync');
      }
    });
  }
}
