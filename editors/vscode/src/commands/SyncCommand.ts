import type {
  ICliGateway,
  ICommand,
  IConfigService,
  ILogger,
  IStatusService,
  IWorkspaceFs,
} from '../contracts/interfaces';
import {
  OperationQueue,
  executeQueuedCliCommand,
  requireWorkspaceRoot,
} from './commandHelpers';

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
    await executeQueuedCliCommand({
      queue: this.queue,
      statusService: this.statusService,
      refreshingLabel: 'syncing...',
      refreshReason: 'sync',
      title: 'Repo Nexus: Syncing workspace & AI context...',
      args: ['sync', '-y'],
      cwd,
      cliGateway: this.cliGateway,
      configService: this.configService,
      logger: this.logger,
      cancellable: true,
      successMessage: 'Repo Nexus workspace synced.',
    });
  }
}
