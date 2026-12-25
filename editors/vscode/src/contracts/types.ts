export type LogLevel = 'error' | 'warn' | 'info' | 'debug';

export type RevealOutputPolicy = 'always' | 'onError' | 'never';

export interface DisposableLike {
  dispose(): void;
}

export interface ExtensionConfig {
  readonly cliPath: string;
  readonly statusEnabled: boolean;
  readonly pollIntervalSeconds: number;
  readonly showCounts: boolean;
  readonly execTimeoutSeconds: number;
  readonly revealOutputOnRun: RevealOutputPolicy;
  readonly autoSyncOnManifestSave: boolean;
  readonly loggingLevel: LogLevel;
}

export type RepoState = 'cloned' | 'uncloned' | 'disabled' | 'dirty';

export interface MemberRepoStatus {
  readonly name: string;
  readonly state: RepoState;
  readonly enabled: boolean;
  readonly disabledLocally: boolean;
  readonly cloned: boolean;
  readonly dirty: boolean;
  readonly readonly: boolean;
  readonly branch?: string;
  readonly url?: string;
  readonly localPath?: string;
}

export interface RepoTreeNode {
  readonly kind: 'repo';
  readonly repo: MemberRepoStatus;
}

export interface PluginStatus {
  readonly name: string;
  readonly enabled: boolean;
  readonly disabledLocally: boolean;
  readonly missing: boolean;
  readonly version?: string;
  readonly description?: string;
  readonly scopedDir?: string;
}

export interface AiContextFileStatus {
  readonly relativePath: string;
  readonly label: string;
  readonly exists: boolean;
}

export type WorkspaceHealthState =
  | 'no-workspace'
  | 'cli-missing'
  | 'refreshing'
  | 'healthy'
  | 'attention'
  | 'error';

export interface RepoCounts {
  readonly total: number;
  readonly active: number;
  readonly cloned: number;
  readonly uncloned: number;
  readonly disabled: number;
  readonly dirty: number;
}

export interface WorkspaceStatusSnapshot {
  readonly state: WorkspaceHealthState;
  readonly workspaceRoot?: string;
  readonly cliVersion?: string;
  readonly manifestPath?: string;
  readonly localManifestExists: boolean;
  readonly reposDir?: string;
  readonly syncOutOfDate: boolean;
  readonly missingAiContext?: boolean;
  readonly repos: readonly MemberRepoStatus[];
  readonly plugins: readonly PluginStatus[];
  readonly contextFiles: readonly AiContextFileStatus[];
  readonly counts: RepoCounts;
  readonly refreshingLabel?: string;
  readonly errorMessage?: string;
  readonly updatedAt: number;
}

export interface CliExecOptions {
  readonly cwd: string;
  readonly timeoutMs?: number;
  readonly signal?: AbortSignal;
  readonly onStdout?: (chunk: string) => void;
  readonly onStderr?: (chunk: string) => void;
}

export interface CliExecResult {
  readonly exitCode: number;
  readonly stdout: string;
  readonly stderr: string;
  readonly cancelled: boolean;
}

export interface CliHealthResult {
  readonly available: boolean;
  readonly cliPath: string;
  readonly version?: string;
  readonly errorMessage?: string;
}

export class RnexError extends Error {
  public readonly code: string;

  public constructor(message: string, code: string) {
    super(message);
    this.name = new.target.name;
    this.code = code;
  }
}

export class CliNotFoundError extends RnexError {
  public readonly cliPath: string;

  public constructor(cliPath: string, message?: string) {
    super(message ?? `Repo Nexus CLI not found at "${cliPath}".`, 'RNEX_CLI_NOT_FOUND');
    this.cliPath = cliPath;
  }
}

export class WorkspaceNotFoundError extends RnexError {
  public constructor(message?: string) {
    super(
      message ?? 'No Repo Nexus workspace (rnex.yaml) found in the current VS Code workspace.',
      'RNEX_WORKSPACE_NOT_FOUND',
    );
  }
}

export class CliExecutionError extends RnexError {
  public readonly exitCode: number;
  public readonly stderr: string;
  public readonly command: string;

  public constructor(command: string, exitCode: number, stderr: string, message?: string) {
    super(
      message ?? `Command "${command}" failed with exit code ${String(exitCode)}.`,
      'RNEX_CLI_EXECUTION_FAILED',
    );
    this.command = command;
    this.exitCode = exitCode;
    this.stderr = stderr;
  }
}

export class ConfigValidationError extends RnexError {
  public readonly settingKey: string;

  public constructor(settingKey: string, message: string) {
    super(message, 'RNEX_CONFIG_VALIDATION');
    this.settingKey = settingKey;
  }
}

export class InputValidationError extends RnexError {
  public readonly field: string;

  public constructor(field: string, message: string) {
    super(message, 'RNEX_INPUT_VALIDATION');
    this.field = field;
  }
}

export class WorkspaceUntrustedError extends RnexError {
  public constructor(message?: string) {
    super(
      message ??
        'Repo Nexus CLI execution is disabled in Restricted Mode. Trust this workspace to run CLI commands.',
      'RNEX_WORKSPACE_UNTRUSTED',
    );
  }
}
