import * as vscode from 'vscode';
import type { IConfigService } from '../contracts/IConfigService';
import type { IStatusService } from '../contracts/IStatusService';
import type { DisposableLike } from '../contracts/types';
import { formatStatusBarPresentation } from '../helpers/formatStatusBadge';

export class StatusBarController implements DisposableLike {
  private readonly statusBarItem: vscode.StatusBarItem;
  private readonly statusService: IStatusService;
  private readonly configService: IConfigService;
  private readonly disposables: DisposableLike[] = [];

  public constructor(statusService: IStatusService, configService: IConfigService) {
    this.statusService = statusService;
    this.configService = configService;

    this.statusBarItem = vscode.window.createStatusBarItem(vscode.StatusBarAlignment.Left, 100);
    this.statusBarItem.name = 'Repo Nexus Status';

    this.disposables.push(
      this.statusService.onDidChange(() => this.render()),
      this.configService.onDidChange(() => this.render()),
    );

    this.render();
  }

  public render(): void {
    const presentation = formatStatusBarPresentation(
      this.statusService.getSnapshot(),
      this.configService.getConfig(),
    );

    if (!presentation.visible) {
      this.statusBarItem.hide();
      return;
    }

    this.statusBarItem.text = presentation.text;
    this.statusBarItem.tooltip = presentation.tooltip;
    this.statusBarItem.command = presentation.command;

    if (presentation.severity === 'error') {
      this.statusBarItem.backgroundColor = new vscode.ThemeColor('statusBarItem.errorBackground');
    } else if (presentation.severity === 'warning') {
      this.statusBarItem.backgroundColor = new vscode.ThemeColor('statusBarItem.warningBackground');
    } else {
      this.statusBarItem.backgroundColor = undefined;
    }

    this.statusBarItem.show();
  }

  public dispose(): void {
    for (const sub of this.disposables) {
      sub.dispose();
    }
    this.disposables.length = 0;
    this.statusBarItem.dispose();
  }
}
