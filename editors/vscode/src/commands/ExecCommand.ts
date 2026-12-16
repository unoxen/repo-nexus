import * as vscode from 'vscode';
import type { ICliGateway } from '../contracts/ICliGateway';
import type { ICommand } from '../contracts/ICommand';
import type { IConfigService } from '../contracts/IConfigService';
import type { ILogger } from '../contracts/ILogger';
import type { IStatusService } from '../contracts/IStatusService';
import type { IWorkspaceFs } from '../contracts/IWorkspaceFs';
import { InputValidationError } from '../contracts/types';
import { requireWorkspaceRoot, runStreamingWithProgress } from './commandHelpers';

export class ExecCommand implements ICommand {
  public readonly id = 'rnex.exec';

  private readonly cliGateway: ICliGateway;
  private readonly configService: IConfigService;
  private readonly statusService: IStatusService;
  private readonly workspaceFs: IWorkspaceFs;
  private readonly logger: ILogger;

  public constructor(
    cliGateway: ICliGateway,
    configService: IConfigService,
    statusService: IStatusService,
    workspaceFs: IWorkspaceFs,
    logger: ILogger,
  ) {
    this.cliGateway = cliGateway;
    this.configService = configService;
    this.statusService = statusService;
    this.workspaceFs = workspaceFs;
    this.logger = logger;
  }

  public async execute(): Promise<void> {
    const cwd = await requireWorkspaceRoot(this.statusService, this.workspaceFs);

    const rawCmd = await vscode.window.showInputBox({
      title: 'Repo Nexus: Run Batch Command Across Repos',
      prompt: 'Enter command to run inside every active, cloned member repository',
      placeHolder: 'e.g., git status -s',
      ignoreFocusOut: true,
      validateInput: (val) => {
        if (val.trim().length === 0) {
          return 'Command must not be empty.';
        }
        if (val.includes('\0')) {
          return 'Command contains invalid null bytes.';
        }
        return undefined;
      },
    });
    if (rawCmd === undefined) {
      return;
    }

    const command = rawCmd.trim();
    if (command.length === 0 || command.includes('\0')) {
      throw new InputValidationError('command', 'Command must be a non-empty valid string.');
    }

    const activeClonedCount = this.statusService.getSnapshot().counts.cloned;
    const repoScopeText =
      activeClonedCount > 0
        ? `${String(activeClonedCount)} cloned member ${activeClonedCount === 1 ? 'repository' : 'repositories'}`
        : 'all active member repositories';

    const confirm = await vscode.window.showWarningMessage(
      `Run "${command}" across ${repoScopeText}?`,
      { modal: true },
      'Run',
    );
    if (confirm !== 'Run') {
      return;
    }

    try {
      const result = await runStreamingWithProgress({
        title: `Repo Nexus: Running "${command}"...`,
        args: ['exec', '--', command],
        cwd,
        cliGateway: this.cliGateway,
        configService: this.configService,
        logger: this.logger,
        cancellable: true,
      });
      if (!result.cancelled) {
        const choice = await vscode.window.showInformationMessage(
          `Repo Nexus: Batch command "${command}" completed.`,
          'Show Output',
        );
        if (choice === 'Show Output') {
          this.logger.show(false);
        }
      }
    } finally {
      await this.statusService.refresh('exec');
    }
  }
}
