import * as fs from 'node:fs/promises';
import * as vscode from 'vscode';
import type { IWorkspaceFs } from '../contracts/IWorkspaceFs';
import type { DisposableLike } from '../contracts/types';

export class WorkspaceFsAdapter implements IWorkspaceFs {
  public getWorkspaceFolderPaths(): readonly string[] {
    const folders = vscode.workspace.workspaceFolders ?? [];
    return folders.map((folder) => folder.uri.fsPath);
  }

  public async exists(filePath: string): Promise<boolean> {
    try {
      await fs.access(filePath);
      return true;
    } catch {
      return false;
    }
  }

  public async readFile(filePath: string): Promise<string> {
    return fs.readFile(filePath, 'utf8');
  }

  public async writeFile(filePath: string, content: string): Promise<void> {
    await fs.writeFile(filePath, content, 'utf8');
  }

  public async writeFileExclusive(filePath: string, content: string): Promise<boolean> {
    try {
      await fs.writeFile(filePath, content, { encoding: 'utf8', flag: 'wx' });
      return true;
    } catch (err) {
      const nodeErr = err as NodeJS.ErrnoException;
      if (nodeErr.code === 'EEXIST') {
        return false;
      }
      throw err;
    }
  }

  public watch(globPattern: string, onEvent: (uriPath: string) => void): DisposableLike {
    const watcher = vscode.workspace.createFileSystemWatcher(globPattern);
    const onChange = watcher.onDidChange((uri) => onEvent(uri.fsPath));
    const onCreate = watcher.onDidCreate((uri) => onEvent(uri.fsPath));
    const onDelete = watcher.onDidDelete((uri) => onEvent(uri.fsPath));
    return {
      dispose(): void {
        onChange.dispose();
        onCreate.dispose();
        onDelete.dispose();
        watcher.dispose();
      },
    };
  }

  public onDidChangeWorkspaceFolders(listener: () => void): DisposableLike {
    if (typeof vscode.workspace.onDidChangeWorkspaceFolders !== 'function') {
      return { dispose() {} };
    }
    return vscode.workspace.onDidChangeWorkspaceFolders(() => {
      listener();
    });
  }

  public async openTextDocument(filePath: string): Promise<void> {
    const doc = await vscode.workspace.openTextDocument(vscode.Uri.file(filePath));
    await vscode.window.showTextDocument(doc, { preview: false });
  }

  public async revealInExplorer(targetPath: string): Promise<void> {
    const uri = vscode.Uri.file(targetPath);
    await vscode.commands.executeCommand('revealInExplorer', uri);
  }

  public openInTerminal(name: string, cwd: string): void {
    const terminal = vscode.window.createTerminal({ name, cwd });
    terminal.show(false);
  }
}
