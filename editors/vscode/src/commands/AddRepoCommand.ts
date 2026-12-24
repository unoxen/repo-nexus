import * as vscode from 'vscode';
import type { ICliGateway } from '../contracts/ICliGateway';
import type { ICommand } from '../contracts/ICommand';
import type { IConfigService } from '../contracts/IConfigService';
import type { ILogger } from '../contracts/ILogger';
import type { IStatusService } from '../contracts/IStatusService';
import type { IWorkspaceFs } from '../contracts/IWorkspaceFs';
import {
  redactUrlCredentials,
  validateBranchName,
  validateGitUrl,
  validateRepoName,
} from '../utils/sanitizeCliArg';
import { OperationQueue, requireWorkspaceRoot, runStreamingWithProgress } from './commandHelpers';

export class AddRepoCommand implements ICommand {
  public readonly id = 'rnex.repo.add';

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

    const rawUrl = await vscode.window.showInputBox({
      title: 'Repo Nexus: Add Member Repository (1/3)',
      prompt: 'Enter the Git repository URL (SSH or HTTPS)',
      placeHolder: 'git@github.com:org/service.git or https://github.com/org/service.git',
      ignoreFocusOut: true,
      validateInput: (val) => {
        try {
          validateGitUrl(val);
          return undefined;
        } catch (err) {
          return err instanceof Error ? err.message : 'Invalid Git URL';
        }
      },
    });
    if (rawUrl === undefined) {
      return;
    }
    const url = validateGitUrl(rawUrl);

    const rawName = await vscode.window.showInputBox({
      title: 'Repo Nexus: Add Member Repository (2/3)',
      prompt: 'Optional custom repository name (leave blank to infer from URL)',
      placeHolder: 'e.g., backend-api',
      ignoreFocusOut: true,
      validateInput: (val) => {
        if (val.trim().length === 0) {
          return undefined;
        }
        try {
          validateRepoName(val);
          return undefined;
        } catch (err) {
          return err instanceof Error ? err.message : 'Invalid repository name';
        }
      },
    });
    if (rawName === undefined) {
      return;
    }
    const name = rawName.trim().length > 0 ? validateRepoName(rawName) : undefined;

    const rawBranch = await vscode.window.showInputBox({
      title: 'Repo Nexus: Add Member Repository (3/3)',
      prompt: 'Optional target branch (leave blank for repository default)',
      placeHolder: 'e.g., main',
      ignoreFocusOut: true,
      validateInput: (val) => {
        if (val.trim().length === 0) {
          return undefined;
        }
        try {
          validateBranchName(val);
          return undefined;
        } catch (err) {
          return err instanceof Error ? err.message : 'Invalid branch name';
        }
      },
    });
    if (rawBranch === undefined) {
      return;
    }
    const branch = rawBranch.trim().length > 0 ? validateBranchName(rawBranch) : undefined;

    const args: string[] = ['repo', 'add', url];
    if (name) {
      args.push('--name', name);
    }
    if (branch) {
      args.push('--branch', branch);
    }

    const displayTarget = name ?? redactUrlCredentials(url);
    await this.queue.enqueue(async () => {
      this.statusService.setRefreshing('adding repo...');
      try {
        const result = await runStreamingWithProgress({
          title: `Repo Nexus: Adding ${displayTarget}...`,
          args,
          cwd,
          cliGateway: this.cliGateway,
          configService: this.configService,
          logger: this.logger,
          cancellable: true,
        });
        if (!result.cancelled) {
          await vscode.window.showInformationMessage(
            `Repo Nexus: Added repository "${displayTarget}".`,
          );
        }
      } finally {
        await this.statusService.refresh('repo-add');
      }
    });
  }
}
