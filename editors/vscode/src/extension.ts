import * as fs from 'node:fs';
import * as path from 'node:path';
import * as vscode from 'vscode';
import { CliProcessGateway } from './adapters/CliProcessGateway';
import { OutputLogger } from './adapters/OutputLogger';
import { WorkspaceFsAdapter } from './adapters/WorkspaceFsAdapter';
import { AddRepoCommand } from './commands/AddRepoCommand';
import { CloneCommand, CloneSingleRepoCommand } from './commands/CloneCommand';
import { OperationQueue } from './commands/commandHelpers';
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
let extensionDeactivated = false;

function isWorkspaceTrustedNow(): boolean {
  return vscode.workspace.isTrusted === true;
}

function sameResolvedDir(filePath: string, workspaceRoot: string): boolean {
  try {
    return fs.realpathSync(path.dirname(filePath)) === fs.realpathSync(workspaceRoot);
  } catch {
    return path.dirname(filePath) === workspaceRoot;
  }
}

export function activate(context: vscode.ExtensionContext): void {
  if (activeDisposables.length > 0) {
    deactivate();
  }
  extensionDeactivated = false;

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

  const operationQueue = new OperationQueue();
  const workspaceFs = new WorkspaceFsAdapter();
  const cliGateway = new CliProcessGateway(configService, logger, isWorkspaceTrustedNow);
  const statusService = new StatusService(configService, cliGateway, workspaceFs, logger, {
    onContextChange: (key, value) => {
      void vscode.commands.executeCommand('setContext', key, value);
    },
    isTrusted: isWorkspaceTrustedNow,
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
    if (snapshot.state === 'cli-missing' && !hasNotifiedCliMissing && isWorkspaceTrustedNow()) {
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

  // Optional auto-sync on manifest save (rnex.workspace.autoSyncOnManifestSave),
  // strictly gated on Workspace Trust and serialized through OperationQueue.
  let autoSyncPending = false;
  const saveListener = vscode.workspace.onDidSaveTextDocument((document) => {
    if (!isWorkspaceTrustedNow() || !configService.getConfig().autoSyncOnManifestSave) {
      return;
    }
    const workspaceRoot = statusService.getSnapshot().workspaceRoot;
    if (!workspaceRoot) {
      return;
    }
    const filePath = document.uri.fsPath;
    if (sameResolvedDir(filePath, workspaceRoot) && MANIFEST_BASENAMES.has(path.basename(filePath))) {
      if (autoSyncPending) {
        return;
      }
      autoSyncPending = true;
      logger.info(`Manifest saved (${path.basename(filePath)}); scheduling serialized rnex sync.`);
      void operationQueue
        .enqueue(async () => {
          if (!isWorkspaceTrustedNow() || !configService.getConfig().autoSyncOnManifestSave) {
            return;
          }
          await vscode.commands.executeCommand('rnex.sync');
        })
        .finally(() => {
          autoSyncPending = false;
        });
    }
  });

  const commandRegistry = new CommandRegistry(logger, configService, isWorkspaceTrustedNow);
  commandRegistry.registerAll([
    new InitCommand(cliGateway, configService, statusService, workspaceFs, logger, operationQueue),
    new CloneCommand(cliGateway, configService, statusService, workspaceFs, logger, operationQueue),
    new CloneSingleRepoCommand(cliGateway, configService, statusService, workspaceFs, logger, operationQueue),
    new SyncCommand(cliGateway, configService, statusService, workspaceFs, logger, operationQueue),
    new StatusCommand(statusService, logger),
    new AddRepoCommand(cliGateway, configService, statusService, workspaceFs, logger, operationQueue),
    new ToggleLocalRepoCommand(cliGateway, statusService, workspaceFs, logger, operationQueue),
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

  const trustSub: DisposableLike =
    typeof vscode.workspace.onDidGrantWorkspaceTrust === 'function'
      ? vscode.workspace.onDidGrantWorkspaceTrust(() => {
          if (extensionDeactivated) {
            return;
          }
          void vscode.commands.executeCommand('setContext', 'rnex.untrusted', false);
          logger.info('Workspace trust granted; activating Repo Nexus status monitoring.');
          statusService.start();
        })
      : { dispose() {} };
  disposables.push(trustSub);

  activeDisposables = disposables;
  // Single tracked subscription prevents double-disposal when VS Code calls dispose() alongside deactivate().
  context.subscriptions.push({
    dispose: () => {
      deactivate();
    },
  });

  if (isWorkspaceTrustedNow()) {
    void vscode.commands.executeCommand('setContext', 'rnex.untrusted', false);
    statusService.start();
  } else {
    void vscode.commands.executeCommand('setContext', 'rnex.untrusted', true);
    logger.warn('Workspace is untrusted (Restricted Mode); CLI execution and auto-sync are disabled.');
  }
}

export function deactivate(): void {
  if (extensionDeactivated) {
    return;
  }
  extensionDeactivated = true;
  const toDispose = activeDisposables;
  activeDisposables = [];
  for (const item of toDispose) {
    try {
      item.dispose();
    } catch {
      // Best-effort cleanup on deactivation
    }
  }
}
