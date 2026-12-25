import * as vscode from 'vscode';
import type { ICommand, IConfigService, ILogger } from '../contracts/interfaces';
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

  public registerOpenOutput(id = 'rnex.openOutput'): DisposableLike {
    return this.register({ id, execute: () => this.logger.show(false) });
  }

  public dispose(): void {
    for (const sub of this.disposables) {
      sub.dispose();
    }
    this.disposables.length = 0;
  }

  private async handleError(commandId: string, err: unknown): Promise<void> {
    const code = err !== null && typeof err === 'object' && 'code' in err ? (err as { code?: unknown }).code : undefined;

    if (err instanceof CliNotFoundError || code === 'RNEX_CLI_NOT_FOUND') {
      const cliPath = err !== null && typeof err === 'object' && 'cliPath' in err ? String((err as { cliPath?: unknown }).cliPath ?? 'rnex') : 'rnex';
      const msg = err instanceof Error ? err.message : `Repo Nexus CLI not found at "${cliPath}".`;
      this.logger.error(`[${commandId}] ${msg}`);
      const choice = await vscode.window.showErrorMessage(
        `Repo Nexus CLI ("${cliPath}") was not found.`,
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

    if (err instanceof WorkspaceUntrustedError || code === 'RNEX_WORKSPACE_UNTRUSTED') {
      const msg = err instanceof Error ? err.message : 'Workspace is untrusted.';
      this.logger.warn(`[${commandId}] ${msg}`);
      const choice = await vscode.window.showWarningMessage(msg, 'Manage Workspace Trust');
      if (choice === 'Manage Workspace Trust') {
        await vscode.commands.executeCommand('workbench.action.manageTrust');
      }
      return;
    }

    if (err instanceof WorkspaceNotFoundError || code === 'RNEX_WORKSPACE_NOT_FOUND') {
      const msg = err instanceof Error ? err.message : 'No Repo Nexus workspace found.';
      this.logger.warn(`[${commandId}] ${msg}`);
      if (commandId === 'rnex.init') {
        const choice = await vscode.window.showWarningMessage(msg, 'Open Folder');
        if (choice === 'Open Folder') {
          await vscode.commands.executeCommand('workbench.action.files.openFolder');
        }
        return;
      }
      const choice = await vscode.window.showWarningMessage(msg, 'Initialize Workspace');
      if (choice === 'Initialize Workspace') {
        await vscode.commands.executeCommand('rnex.init');
      }
      return;
    }

    if (
      err instanceof InputValidationError ||
      err instanceof ConfigValidationError ||
      code === 'RNEX_INPUT_VALIDATION' ||
      code === 'RNEX_CONFIG_VALIDATION'
    ) {
      const msg = err instanceof Error ? err.message : 'Validation failed.';
      this.logger.warn(`[${commandId}] ${msg}`);
      await vscode.window.showWarningMessage(redactUrlCredentials(msg));
      return;
    }

    if (err instanceof CliExecutionError || code === 'RNEX_CLI_EXECUTION_FAILED') {
      const rawCmd = err !== null && typeof err === 'object' && 'command' in err ? String((err as { command?: unknown }).command ?? commandId) : commandId;
      const exitCode = err !== null && typeof err === 'object' && 'exitCode' in err ? Number((err as { exitCode?: unknown }).exitCode ?? 1) : 1;
      const stderr = err !== null && typeof err === 'object' && 'stderr' in err ? String((err as { stderr?: unknown }).stderr ?? '') : '';
      const safeCommand = redactUrlCredentials(rawCmd);
      const safeDetail = sanitizeForLog(stderr || (err instanceof Error ? err.message : 'Execution failed'));
      this.logger.error(`[${commandId}] ${safeCommand} failed (exit ${String(exitCode)})\n${safeDetail}`);
      if (this.configService.getConfig().revealOutputOnRun !== 'never') {
        this.logger.show(true);
      }
      const choice = await vscode.window.showErrorMessage(
        `Repo Nexus command failed (exit ${String(exitCode)}): ${safeCommand}`,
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
