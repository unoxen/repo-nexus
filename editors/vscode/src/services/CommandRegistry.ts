import * as vscode from 'vscode';
import type { ICommand } from '../contracts/ICommand';
import type { IConfigService } from '../contracts/IConfigService';
import type { ILogger } from '../contracts/ILogger';
import {
  CliExecutionError,
  CliNotFoundError,
  ConfigValidationError,
  InputValidationError,
  WorkspaceNotFoundError,
  WorkspaceUntrustedError,
  type DisposableLike,
} from '../contracts/types';
import { redactUrlCredentials, sanitizeForLog } from '../utils/sanitizeCliArg';

const TRUSTED_ONLY_COMMANDS = new Set([
  'rnex.init',
  'rnex.clone',
  'rnex.sync',
  'rnex.status',
  'rnex.repo.add',
  'rnex.repo.clone',
  'rnex.repo.toggleLocal',
  'rnex.exec',
]);

export class CommandRegistry implements DisposableLike {
  private readonly logger: ILogger;
  private readonly configService: IConfigService;
  private readonly isTrusted: () => boolean;
  private readonly disposables: DisposableLike[] = [];

  public constructor(
    logger: ILogger,
    configService: IConfigService,
    isTrusted: () => boolean = () => true,
  ) {
    this.logger = logger;
    this.configService = configService;
    this.isTrusted = isTrusted;
  }

  public register(command: ICommand): DisposableLike {
    const disposable = vscode.commands.registerCommand(command.id, async (...args: unknown[]) => {
      try {
        if (TRUSTED_ONLY_COMMANDS.has(command.id) && !this.isTrusted()) {
          throw new WorkspaceUntrustedError();
        }
        await command.execute(...args);
      } catch (err) {
        await this.handleError(command.id, err);
      }
    });
    this.disposables.push(disposable);
    return disposable;
  }

  public registerAll(commands: readonly ICommand[]): void {
    for (const command of commands) {
      this.register(command);
    }
  }

  public dispose(): void {
    for (const sub of this.disposables) {
      sub.dispose();
    }
    this.disposables.length = 0;
  }

  private async handleError(commandId: string, err: unknown): Promise<void> {
    if (err instanceof CliNotFoundError) {
      this.logger.error(`[${commandId}] ${err.message}`);
      const choice = await vscode.window.showErrorMessage(
        `Repo Nexus CLI ("${err.cliPath}") was not found.`,
        'Setup CLI',
        'Open Settings',
      );
      if (choice === 'Setup CLI') {
        await vscode.commands.executeCommand('rnex.statusMenu');
      } else if (choice === 'Open Settings') {
        await vscode.commands.executeCommand('workbench.action.openSettings', 'rnex.cliPath');
      }
      return;
    }

    if (err instanceof WorkspaceUntrustedError) {
      this.logger.warn(`[${commandId}] ${err.message}`);
      const choice = await vscode.window.showWarningMessage(
        err.message,
        'Manage Workspace Trust',
      );
      if (choice === 'Manage Workspace Trust') {
        await vscode.commands.executeCommand('workbench.action.manageTrust');
      }
      return;
    }

    if (err instanceof WorkspaceNotFoundError) {
      this.logger.warn(`[${commandId}] ${err.message}`);
      if (commandId === 'rnex.init') {
        const choice = await vscode.window.showWarningMessage(err.message, 'Open Folder');
        if (choice === 'Open Folder') {
          await vscode.commands.executeCommand('workbench.action.files.openFolder');
        }
        return;
      }
      const choice = await vscode.window.showWarningMessage(err.message, 'Initialize Workspace');
      if (choice === 'Initialize Workspace') {
        await vscode.commands.executeCommand('rnex.init');
      }
      return;
    }

    if (err instanceof InputValidationError || err instanceof ConfigValidationError) {
      this.logger.warn(`[${commandId}] ${err.message}`);
      await vscode.window.showWarningMessage(redactUrlCredentials(err.message));
      return;
    }

    if (err instanceof CliExecutionError) {
      const safeCommand = redactUrlCredentials(err.command);
      const safeDetail = sanitizeForLog(err.stderr || err.message);
      this.logger.error(`[${commandId}] ${safeCommand} failed (exit ${String(err.exitCode)})\n${safeDetail}`);
      if (this.configService.getConfig().revealOutputOnRun !== 'never') {
        this.logger.show(true);
      }
      const choice = await vscode.window.showErrorMessage(
        `Repo Nexus command failed (exit ${String(err.exitCode)}): ${safeCommand}`,
        'Show Logs',
      );
      if (choice === 'Show Logs') {
        this.logger.show(false);
      }
      return;
    }

    const message = err instanceof Error ? sanitizeForLog(err.message) : 'Unexpected error';
    this.logger.error(`[${commandId}] Unexpected error: ${message}`);
    const choice = await vscode.window.showErrorMessage(
      `Repo Nexus error: ${message}`,
      'Show Logs',
    );
    if (choice === 'Show Logs') {
      this.logger.show(false);
    }
  }
}
