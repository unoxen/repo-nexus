import type { CliExecOptions, CliExecResult, CliHealthResult } from './types';

export interface ICliGateway {
  checkHealth(cwd?: string): Promise<CliHealthResult>;
  run(args: readonly string[], options: CliExecOptions): Promise<CliExecResult>;
  runStreaming(args: readonly string[], options: CliExecOptions): Promise<CliExecResult>;
  checkGitDirty(repoPath: string, timeoutMs?: number, signal?: AbortSignal): Promise<boolean>;
}
