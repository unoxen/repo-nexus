import type {
  CliExecOptions,
  CliExecResult,
  CliHealthResult,
  DisposableLike,
  ExtensionConfig,
  LogLevel,
  WorkspaceStatusSnapshot,
} from './types';

export interface ICliGateway {
  checkHealth(cwd?: string): Promise<CliHealthResult>;
  run(args: readonly string[], options: CliExecOptions): Promise<CliExecResult>;
  runStreaming(args: readonly string[], options: CliExecOptions): Promise<CliExecResult>;
  checkGitDirty(repoPath: string, timeoutMs?: number, signal?: AbortSignal): Promise<boolean>;
}

export interface ICommand {
  readonly id: string;
  execute(...args: unknown[]): Promise<void> | void;
}

export interface IConfigService {
  getConfig(): Readonly<ExtensionConfig>;
  reload(): Readonly<ExtensionConfig>;
  onDidChange(listener: (config: Readonly<ExtensionConfig>) => void): DisposableLike;
}

export interface ILogger {
  debug(message: string): void;
  info(message: string): void;
  warn(message: string): void;
  error(message: string): void;
  appendRaw(chunk: string): void;
  show(preserveFocus?: boolean): void;
  setLevel(level: LogLevel): void;
}

export interface IStatusService extends DisposableLike {
  getSnapshot(): WorkspaceStatusSnapshot;
  refresh(reason?: string): Promise<WorkspaceStatusSnapshot>;
  setRefreshing(label?: string): void;
  onDidChange(listener: (snapshot: WorkspaceStatusSnapshot) => void): DisposableLike;
  start(): void;
}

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
