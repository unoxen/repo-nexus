import * as vscode from 'vscode';
import type { ICommand } from '../contracts/ICommand';
import type { ILogger } from '../contracts/ILogger';
import type { IStatusService } from '../contracts/IStatusService';

export const NPM_INSTALL_CMD = 'npm install -g repo-nexus';
export const CURL_INSTALL_CMD =
  'curl -fsSL https://raw.githubusercontent.com/unoxen/repo-nexus/main/scripts/install.sh | sh';

interface ActionQuickPickItem extends vscode.QuickPickItem {
  readonly action: () => Promise<void> | void;
}

export async function runCliInstallAction(
  action: 'npm' | 'curl' | 'settings',
): Promise<void> {
  if (action === 'npm') {
    const terminal = vscode.window.createTerminal({ name: 'Install Repo Nexus CLI' });
    terminal.show(false);
    terminal.sendText(NPM_INSTALL_CMD, true);
    return;
  }

  if (action === 'curl') {
    await vscode.env.clipboard.writeText(CURL_INSTALL_CMD);
    await vscode.window.showInformationMessage(
      'Copied curl installer command to clipboard. Paste it into your terminal to install rnex.',
    );
    return;
  }

  await vscode.commands.executeCommand('workbench.action.openSettings', 'rnex.cliPath');
}

export class StatusMenuCommand implements ICommand {
  public readonly id = 'rnex.statusMenu';

  private readonly statusService: IStatusService;
  private readonly logger: ILogger;

  public constructor(statusService: IStatusService, logger: ILogger) {
    this.statusService = statusService;
    this.logger = logger;
  }

  public async execute(): Promise<void> {
    const snapshot = this.statusService.getSnapshot();

    if (snapshot.state === 'refreshing') {
      this.logger.show(false);
      return;
    }

    if (snapshot.state === 'no-workspace') {
      const items: ActionQuickPickItem[] = [
        {
          label: '$(new-folder) Initialize Workspace',
          description: 'Create rnex.yaml in the current folder',
          action: async () => {
            await vscode.commands.executeCommand('rnex.init');
          },
        },
        {
          label: '$(folder-opened) Open Folder',
          description: 'Open a folder containing rnex.yaml',
          action: async () => {
            await vscode.commands.executeCommand('workbench.action.files.openFolder');
          },
        },
        {
          label: '$(refresh) Refresh Status',
          action: async () => {
            await this.statusService.refresh('menu-refresh');
          },
        },
        {
          label: '$(output) Show Output Logs',
          action: () => this.logger.show(false),
        },
      ];

      const picked = await vscode.window.showQuickPick(items, {
        title: 'Repo Nexus — No Workspace Detected',
        placeHolder: 'Initialize a Repo Nexus workspace or open a folder',
      });
      await picked?.action();
      return;
    }

    if (snapshot.state === 'cli-missing') {
      const items: ActionQuickPickItem[] = [
        {
          label: '$(terminal) Install via npm',
          description: NPM_INSTALL_CMD,
          action: () => runCliInstallAction('npm'),
        },
        {
          label: '$(clippy) Copy curl Installer',
          description: 'Zero-dependency POSIX installer (~/.local/bin)',
          action: () => runCliInstallAction('curl'),
        },
        {
          label: '$(gear) Set Custom CLI Path',
          description: 'Configure rnex.cliPath in VS Code Settings',
          action: () => runCliInstallAction('settings'),
        },
        {
          label: '$(refresh) Retry Detection',
          description: 'Re-check rnex --version',
          action: async () => {
            await this.statusService.refresh('cli-retry');
          },
        },
      ];

      const picked = await vscode.window.showQuickPick(items, {
        title: 'Repo Nexus CLI Not Found',
        placeHolder: 'Choose how to install or configure the rnex CLI',
      });
      await picked?.action();
      return;
    }

    if (snapshot.state === 'error') {
      const items: ActionQuickPickItem[] = [
        {
          label: '$(output) Open Logs',
          description: snapshot.errorMessage ?? 'Inspect Repo Nexus Output Channel',
          action: () => this.logger.show(false),
        },
        {
          label: '$(refresh) Retry Status Check',
          description: 'Run rnex status again',
          action: async () => {
            await this.statusService.refresh('error-retry');
          },
        },
        {
          label: '$(sync) Sync Workspace & AI Context',
          description: 'Run rnex sync',
          action: async () => {
            await vscode.commands.executeCommand('rnex.sync');
          },
        },
      ];

      const picked = await vscode.window.showQuickPick(items, {
        title: 'Repo Nexus — Error',
        placeHolder: snapshot.errorMessage ?? 'Select a recovery action',
      });
      await picked?.action();
      return;
    }

    const items: ActionQuickPickItem[] = [];

    if (snapshot.counts.uncloned > 0) {
      items.push({
        label: `$(repo-clone) Clone Missing Repositories (${String(snapshot.counts.uncloned)} uncloned)`,
        description: 'Recommended',
        action: async () => {
          await vscode.commands.executeCommand('rnex.clone');
        },
      });
    }

    if (snapshot.syncOutOfDate) {
      items.push({
        label: '$(sync) Sync Workspace & AI Context (out of sync)',
        description: 'Recommended',
        action: async () => {
          await vscode.commands.executeCommand('rnex.sync');
        },
      });
    }

    items.push(
      {
        label: '$(sync) Sync Workspace & AI Context',
        description: 'rnex sync',
        action: async () => {
          await vscode.commands.executeCommand('rnex.sync');
        },
      },
      {
        label: '$(repo-clone) Clone All Member Repositories',
        description: 'rnex clone',
        action: async () => {
          await vscode.commands.executeCommand('rnex.clone');
        },
      },
      {
        label: '$(terminal-bash) Run Batch Command Across Repos',
        description: 'rnex exec',
        action: async () => {
          await vscode.commands.executeCommand('rnex.exec');
        },
      },
      {
        label: '$(add) Add Member Repository',
        description: 'rnex repo add',
        action: async () => {
          await vscode.commands.executeCommand('rnex.repo.add');
        },
      },
      {
        label: '$(file-code) Open Shared Manifest (rnex.yaml)',
        action: async () => {
          await vscode.commands.executeCommand('rnex.openManifest');
        },
      },
      {
        label: '$(file-symlink-file) Open Local Manifest (.local.rnex.yaml)',
        action: async () => {
          await vscode.commands.executeCommand('rnex.openLocalManifest');
        },
      },
      {
        label: '$(refresh) Refresh Status',
        action: async () => {
          await this.statusService.refresh('menu-refresh');
        },
      },
      {
        label: '$(output) Show Output Logs',
        action: () => this.logger.show(false),
      },
    );

    const picked = await vscode.window.showQuickPick(items, {
      title: `Repo Nexus (${String(snapshot.counts.cloned)}/${String(snapshot.counts.active)} active cloned)`,
      placeHolder: 'Select a Repo Nexus workspace action',
    });
    await picked?.action();
  }
}
