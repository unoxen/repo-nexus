import type { DisposableLike } from './types';

export interface IWorkspaceFs {
  getWorkspaceFolderPaths(): readonly string[];
  exists(filePath: string): Promise<boolean>;
  readFile(filePath: string): Promise<string>;
  writeFile(filePath: string, content: string): Promise<void>;
  writeFileExclusive?(filePath: string, content: string): Promise<boolean>;
  watch(globPattern: string, onEvent: (uriPath: string) => void): DisposableLike;
  onDidChangeWorkspaceFolders?(listener: () => void): DisposableLike;
  openTextDocument(filePath: string): Promise<void>;
  revealInExplorer(targetPath: string): Promise<void>;
  openInTerminal(name: string, cwd: string): void;
}
