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
  type DisposableLike,
} from '../contracts/types';
import { sanitizeForLog } from '../utils/sanitizeCliArg';

export class CommandRegistry implements DisposableLike {
  private readonly logger: ILogger;
  private readonly configService: IConfigService;
  private readonly disposables: DisposableLike[] = [];

  public constructor(logger: ILogger, configService: IConfigService) {
    this.logger = logger;
    this.configService = configService;
  }

  public register(command: ICommand): DisposableLike {
    const disposable = vscode.commands.registerCommand(command.id, async (...args: unknown[]) => {
      try {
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

    if (err instanceof WorkspaceNotFoundError) {
      this.logger.warn(`[${commandId}] ${err.message}`);
      const choice = await vscode.window.showWarningMessage(err.message, 'Initialize Workspace');
      if (choice === 'Initialize Workspace') {
        await vscode.commands.executeCommand('rnex.init');
      }
      return;
    }

    if (err instanceof InputValidationError || err instanceof ConfigValidationError) {
      this.logger.warn(`[${commandId}] ${err.message}`);
      await vscode.window.showWarningMessage(err.message);
      return;
    }

    if (err instanceof CliExecutionError) {
      const safeDetail = sanitizeForLog(err.stderr || err.message);
      this.logger.error(`[${commandId}] ${err.message}\n${safeDetail}`);
      if (this.configService.getConfig().revealOutputOnRun !== 'never') {
        this.logger.show(true);
      }
      const choice = await vscode.window.showErrorMessage(
        `Repo Nexus command failed (exit ${String(err.exitCode)}): ${err.command}`,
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
