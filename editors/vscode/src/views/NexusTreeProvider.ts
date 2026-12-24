import * as path from 'node:path';
import * as vscode from 'vscode';
import type { IStatusService } from '../contracts/IStatusService';
import type {
  AiContextFileStatus,
  DisposableLike,
  MemberRepoStatus,
  PluginStatus,
} from '../contracts/types';
import { formatRepoDescription, getRepoContextValue } from '../helpers/formatStatusBadge';
import { redactUrlCredentials } from '../utils/sanitizeCliArg';

export interface RepoTreeNode {
  readonly kind: 'repo';
  readonly repo: MemberRepoStatus;
}

export type ContextTreeNode =
  | { readonly kind: 'group'; readonly groupId: 'context' | 'plugins'; readonly label: string }
  | { readonly kind: 'context-file'; readonly file: AiContextFileStatus; readonly workspaceRoot: string }
  | { readonly kind: 'plugin'; readonly plugin: PluginStatus }
  | { readonly kind: 'placeholder'; readonly label: string };

export class MemberReposTreeProvider
  implements vscode.TreeDataProvider<RepoTreeNode>, DisposableLike
{
  private readonly statusService: IStatusService;
  private readonly emitter: vscode.EventEmitter<RepoTreeNode | undefined>;
  private readonly subscription: DisposableLike;

  public constructor(statusService: IStatusService) {
    this.statusService = statusService;
    this.emitter = new vscode.EventEmitter<RepoTreeNode | undefined>();
    this.subscription = this.statusService.onDidChange(() => {
      this.emitter.fire(undefined);
    });
  }

  public get onDidChangeTreeData(): vscode.Event<RepoTreeNode | undefined> {
    return this.emitter.event;
  }

  public getTreeItem(element: RepoTreeNode): vscode.TreeItem {
    const { repo } = element;
    const item = new vscode.TreeItem(repo.name, vscode.TreeItemCollapsibleState.None);
    item.description = formatRepoDescription(repo);
    item.contextValue = getRepoContextValue(repo);

    if (!repo.enabled) {
      item.iconPath = new vscode.ThemeIcon('circle-slash');
    } else if (!repo.cloned) {
      item.iconPath = new vscode.ThemeIcon('cloud-download');
    } else if (repo.dirty) {
      item.iconPath = new vscode.ThemeIcon('git-commit', new vscode.ThemeColor('charts.yellow'));
    } else {
      item.iconPath = new vscode.ThemeIcon('repo');
    }

    const tooltipLines = [
      `Repository: ${repo.name}`,
      `State: ${formatRepoDescription(repo)}`,
      ...(repo.url ? [`URL: ${redactUrlCredentials(repo.url)}`] : []),
      ...(repo.localPath ? [`Path: ${repo.localPath}`] : []),
    ];
    item.tooltip = tooltipLines.join('\n');

    return item;
  }

  public getChildren(element?: RepoTreeNode): RepoTreeNode[] {
    if (element) {
      return [];
    }
    const snapshot = this.statusService.getSnapshot();
    if (snapshot.state === 'no-workspace' || snapshot.state === 'cli-missing') {
      return [];
    }
    return snapshot.repos.map((repo) => ({ kind: 'repo', repo }));
  }

  public dispose(): void {
    this.subscription.dispose();
    this.emitter.dispose();
  }
}

export class PluginsContextTreeProvider
  implements vscode.TreeDataProvider<ContextTreeNode>, DisposableLike
{
  private readonly statusService: IStatusService;
  private readonly emitter: vscode.EventEmitter<ContextTreeNode | undefined>;
  private readonly subscription: DisposableLike;

  public constructor(statusService: IStatusService) {
    this.statusService = statusService;
    this.emitter = new vscode.EventEmitter<ContextTreeNode | undefined>();
    this.subscription = this.statusService.onDidChange(() => {
      this.emitter.fire(undefined);
    });
  }

  public get onDidChangeTreeData(): vscode.Event<ContextTreeNode | undefined> {
    return this.emitter.event;
  }

  public getTreeItem(element: ContextTreeNode): vscode.TreeItem {
    switch (element.kind) {
      case 'group': {
        const item = new vscode.TreeItem(element.label, vscode.TreeItemCollapsibleState.Expanded);
        item.iconPath = new vscode.ThemeIcon(
          element.groupId === 'context' ? 'book' : 'extensions',
        );
        return item;
      }

      case 'context-file': {
        const { file, workspaceRoot } = element;
        const item = new vscode.TreeItem(file.relativePath, vscode.TreeItemCollapsibleState.None);
        item.description = file.exists ? file.label : `${file.label} (missing)`;
        item.iconPath = new vscode.ThemeIcon(file.exists ? 'file-code' : 'warning');
        item.tooltip = file.exists
          ? `Open ${file.relativePath}`
          : `${file.relativePath} does not exist yet. Run "rnex sync" or open to create.`;
        if (file.exists) {
          item.command = {
            command: 'vscode.open',
            title: `Open ${file.relativePath}`,
            arguments: [vscode.Uri.file(path.join(workspaceRoot, file.relativePath))],
          };
        } else if (file.relativePath === '.local.rnex.yaml') {
          item.command = {
            command: 'rnex.openLocalManifest',
            title: 'Create and Open .local.rnex.yaml',
          };
        }
        return item;
      }

      case 'plugin': {
        const { plugin } = element;
        const item = new vscode.TreeItem(plugin.name, vscode.TreeItemCollapsibleState.None);
        if (plugin.missing) {
          item.description = 'missing';
          item.iconPath = new vscode.ThemeIcon('error');
        } else if (!plugin.enabled) {
          item.description = plugin.disabledLocally ? 'disabled (local)' : 'disabled';
          item.iconPath = new vscode.ThemeIcon('circle-slash');
        } else {
          item.description = plugin.version ? `v${plugin.version}` : 'active';
          item.iconPath = new vscode.ThemeIcon('plug');
        }
        const tooltipParts = [
          `Plugin: ${plugin.name}`,
          ...(plugin.description ? [plugin.description] : []),
          ...(plugin.scopedDir ? [`Scoped Dir: ${plugin.scopedDir}`] : []),
        ];
        item.tooltip = tooltipParts.join('\n');
        return item;
      }

      case 'placeholder': {
        const item = new vscode.TreeItem(element.label, vscode.TreeItemCollapsibleState.None);
        item.iconPath = new vscode.ThemeIcon('info');
        return item;
      }
    }
  }

  public getChildren(element?: ContextTreeNode): ContextTreeNode[] {
    const snapshot = this.statusService.getSnapshot();
    if (snapshot.state === 'no-workspace' || snapshot.state === 'cli-missing' || !snapshot.workspaceRoot) {
      return [];
    }

    if (!element) {
      return [
        { kind: 'group', groupId: 'context', label: 'AI Context & Manifests' },
        { kind: 'group', groupId: 'plugins', label: 'Scoped Plugins' },
      ];
    }

    if (element.kind === 'group' && element.groupId === 'context') {
      return snapshot.contextFiles.map((file) => ({
        kind: 'context-file',
        file,
        workspaceRoot: snapshot.workspaceRoot ?? '',
      }));
    }

    if (element.kind === 'group' && element.groupId === 'plugins') {
      if (snapshot.plugins.length === 0) {
        return [{ kind: 'placeholder', label: 'No plugins enabled (rnex plugin list)' }];
      }
      return snapshot.plugins.map((plugin) => ({ kind: 'plugin', plugin }));
    }

    return [];
  }

  public dispose(): void {
    this.subscription.dispose();
    this.emitter.dispose();
  }
}
