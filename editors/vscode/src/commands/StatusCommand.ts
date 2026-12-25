import * as vscode from 'vscode';
import type { ICommand, ILogger, IStatusService } from '../contracts/interfaces';
import { getAttentionReasons } from '../helpers/formatStatusBadge';

export class StatusCommand implements ICommand {
  public readonly id = 'rnex.status';

  private readonly statusService: IStatusService;
  private readonly logger: ILogger;

  public constructor(statusService: IStatusService, logger: ILogger) {
    this.statusService = statusService;
    this.logger = logger;
  }

  public async execute(): Promise<void> {
    const snapshot = await this.statusService.refresh('manual');
    switch (snapshot.state) {
      case 'no-workspace':
        await vscode.window.showInformationMessage(
          'Repo Nexus: No rnex.yaml found in the current workspace.',
        );
        break;
      case 'cli-missing':
        await vscode.commands.executeCommand('rnex.statusMenu');
        break;
      case 'error': {
        const choice = await vscode.window.showErrorMessage(
          `Repo Nexus status check failed: ${snapshot.errorMessage ?? 'Unknown error'}`,
          'Show Logs',
        );
        if (choice === 'Show Logs') {
          this.logger.show(false);
        }
        break;
      }
      case 'healthy':
        await vscode.window.showInformationMessage(
          `Repo Nexus: ${String(snapshot.counts.cloned)}/${String(snapshot.counts.active)} active repositories synced.`,
        );
        break;
      case 'attention': {
        const reasons = getAttentionReasons(snapshot);
        const detail = reasons.length > 0 ? ` (${reasons.join(', ')})` : '';
        await vscode.window.showInformationMessage(
          `Repo Nexus: ${String(snapshot.counts.cloned)}/${String(snapshot.counts.active)} active${detail}.`,
        );
        break;
      }
      case 'refreshing':
        break;
    }
  }
}
