import * as path from 'node:path';
import * as vscode from 'vscode';
import { CliProcessGateway } from './adapters/CliProcessGateway';
import { OutputLogger } from './adapters/OutputLogger';
import { WorkspaceFsAdapter } from './adapters/WorkspaceFsAdapter';
import { AddRepoCommand } from './commands/AddRepoCommand';
import { CloneCommand, CloneSingleRepoCommand } from './commands/CloneCommand';
import { ExecCommand } from './commands/ExecCommand';
import { InitCommand } from './commands/InitCommand';
import { OpenLocalManifestCommand, OpenManifestCommand } from './commands/OpenManifestCommand';
import { OpenOutputCommand } from './commands/OpenOutputCommand';
import {
  OpenRepoInTerminalCommand,
  RevealRepoInExplorerCommand,
} from './commands/RepoItemActionsCommand';
import { StatusCommand } from './commands/StatusCommand';
import { runCliInstallAction, StatusMenuCommand } from './commands/StatusMenuCommand';
import { SyncCommand } from './commands/SyncCommand';
import { ToggleLocalRepoCommand } from './commands/ToggleLocalRepoCommand';
import { ConfigService } from './config/ConfigService';
import type { DisposableLike } from './contracts/types';
import { CommandRegistry } from './services/CommandRegistry';
import { StatusService } from './services/StatusService';
import { MemberReposTreeProvider, PluginsContextTreeProvider } from './views/NexusTreeProvider';
import { StatusBarController } from './views/StatusBarController';

const MANIFEST_BASENAMES = new Set(['rnex.yaml', '.rnex.yaml', '.local.rnex.yaml']);

let activeDisposables: DisposableLike[] = [];

export function activate(context: vscode.ExtensionContext): void {
  const outputChannel = vscode.window.createOutputChannel('Repo Nexus');
  const logger = new OutputLogger(outputChannel);

  const configService = new ConfigService(undefined, (validationErr) => {
    logger.error(`Invalid configuration (${validationErr.settingKey}): ${validationErr.message}`);
    void vscode.window
      .showWarningMessage(
        `Repo Nexus: ${validationErr.message}`,
        'Open Settings',
      )
      .then((choice) => {
        if (choice === 'Open Settings') {
          void vscode.commands.executeCommand(
            'workbench.action.openSettings',
            validationErr.settingKey,
          );
        }
      });
  });

  logger.setLevel(configService.getConfig().loggingLevel);
  const configLogSub = configService.onDidChange((cfg) => {
    logger.setLevel(cfg.loggingLevel);
  });

  const workspaceFs = new WorkspaceFsAdapter();
  const cliGateway = new CliProcessGateway(configService, logger);
  const statusService = new StatusService(configService, cliGateway, workspaceFs, logger, {
    onContextChange: (key, value) => {
      void vscode.commands.executeCommand('setContext', key, value);
    },
  });

  const statusBarController = new StatusBarController(statusService, configService);
  const memberReposProvider = new MemberReposTreeProvider(statusService);
  const pluginsContextProvider = new PluginsContextTreeProvider(statusService);

  const reposTreeDisposable = vscode.window.registerTreeDataProvider(
    'rnex.reposView',
    memberReposProvider,
  );
  const pluginsTreeDisposable = vscode.window.registerTreeDataProvider(
    'rnex.pluginsContextView',
    pluginsContextProvider,
  );

  // Offer a single non-intrusive CLI setup prompt per session when CLI is missing
  let hasNotifiedCliMissing = false;
  const cliMissingSub = statusService.onDidChange((snapshot) => {
    if (snapshot.state === 'cli-missing' && !hasNotifiedCliMissing) {
      hasNotifiedCliMissing = true;
      void vscode.window
        .showWarningMessage(
          'Repo Nexus CLI ("rnex") was not found on PATH. Install it or set rnex.cliPath.',
          'Install via npm',
          'Copy curl Installer',
          'Set Custom CLI Path',
        )
        .then((choice) => {
          if (choice === 'Install via npm') {
            return runCliInstallAction('npm');
          }
          if (choice === 'Copy curl Installer') {
            return runCliInstallAction('curl');
          }
          if (choice === 'Set Custom CLI Path') {
            return runCliInstallAction('settings');
          }
          return undefined;
        });
    }
  });

  // Optional auto-sync on manifest save (rnex.workspace.autoSyncOnManifestSave)
  let autoSyncInFlight = false;
  const saveListener = vscode.workspace.onDidSaveTextDocument((document) => {
    if (!configService.getConfig().autoSyncOnManifestSave || autoSyncInFlight) {
      return;
    }
    const workspaceRoot = statusService.getSnapshot().workspaceRoot;
    if (!workspaceRoot) {
      return;
    }
    const filePath = document.uri.fsPath;
    if (
      path.dirname(filePath) === workspaceRoot &&
      MANIFEST_BASENAMES.has(path.basename(filePath))
    ) {
      autoSyncInFlight = true;
      logger.info(`Manifest saved (${path.basename(filePath)}); running automatic rnex sync.`);
      void Promise.resolve(vscode.commands.executeCommand('rnex.sync')).finally(() => {
        autoSyncInFlight = false;
      });
    }
  });

  const commandRegistry = new CommandRegistry(logger, configService);
  commandRegistry.registerAll([
    new InitCommand(cliGateway, configService, statusService, workspaceFs, logger),
    new CloneCommand(cliGateway, configService, statusService, workspaceFs, logger),
    new CloneSingleRepoCommand(cliGateway, configService, statusService, workspaceFs, logger),
    new SyncCommand(cliGateway, configService, statusService, workspaceFs, logger),
    new StatusCommand(statusService, logger),
    new AddRepoCommand(cliGateway, configService, statusService, workspaceFs, logger),
    new ToggleLocalRepoCommand(cliGateway, statusService, workspaceFs, logger),
    new ExecCommand(cliGateway, configService, statusService, workspaceFs, logger),
    new OpenManifestCommand(statusService, workspaceFs),
    new OpenLocalManifestCommand(statusService, workspaceFs),
    new OpenOutputCommand(logger),
    new OpenRepoInTerminalCommand(statusService, workspaceFs),
    new RevealRepoInExplorerCommand(statusService, workspaceFs),
    new StatusMenuCommand(statusService, logger),
  ]);

  const disposables: DisposableLike[] = [
    commandRegistry,
    saveListener,
    cliMissingSub,
    reposTreeDisposable,
    pluginsTreeDisposable,
    memberReposProvider,
    pluginsContextProvider,
    statusBarController,
    statusService,
    configLogSub,
    configService,
    logger,
  ];

  activeDisposables = disposables;
  for (const item of disposables) {
    context.subscriptions.push(item);
  }

  statusService.start();
}

export function deactivate(): void {
  for (const item of activeDisposables) {
    item.dispose();
  }
  activeDisposables = [];
}
