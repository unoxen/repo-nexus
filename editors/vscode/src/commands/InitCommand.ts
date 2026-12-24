import * as vscode from 'vscode';
import type { ICliGateway } from '../contracts/ICliGateway';
import type { ICommand } from '../contracts/ICommand';
import type { IConfigService } from '../contracts/IConfigService';
import type { ILogger } from '../contracts/ILogger';
import type { IStatusService } from '../contracts/IStatusService';
import type { IWorkspaceFs } from '../contracts/IWorkspaceFs';
import { WorkspaceNotFoundError } from '../contracts/types';
import { OperationQueue, runStreamingWithProgress } from './commandHelpers';

export class InitCommand implements ICommand {
  public readonly id = 'rnex.init';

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
    const folders = this.workspaceFs.getWorkspaceFolderPaths();
    if (folders.length === 0) {
      throw new WorkspaceNotFoundError('Open a folder in VS Code before initializing Repo Nexus.');
    }

    let targetDir = folders[0];
    if (folders.length > 1) {
      const picked = await vscode.window.showQuickPick(
        folders.map((folder) => ({ label: folder })),
        { placeHolder: 'Select folder to initialize as a Repo Nexus workspace' },
      );
      if (!picked) {
        return;
      }
      targetDir = picked.label;
    }

    if (!targetDir) {
      return;
    }

    await this.queue.enqueue(async () => {
      this.statusService.setRefreshing('initializing...');
      try {
        const result = await runStreamingWithProgress({
          title: 'Repo Nexus: Initializing workspace...',
          args: ['init', '-y'],
          cwd: targetDir,
          cliGateway: this.cliGateway,
          configService: this.configService,
          logger: this.logger,
        });
        if (!result.cancelled) {
          await vscode.window.showInformationMessage('Repo Nexus workspace initialized.');
        }
      } finally {
        await this.statusService.refresh('init');
      }
    });
  }
}
