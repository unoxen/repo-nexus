import { execFile, spawn } from 'node:child_process';
import type { ICliGateway } from '../contracts/ICliGateway';
import type { IConfigService } from '../contracts/IConfigService';
import type { ILogger } from '../contracts/ILogger';
import {
  CliNotFoundError,
  type CliExecOptions,
  type CliExecResult,
  type CliHealthResult,
} from '../contracts/types';
import { parseVersionOutput } from '../utils/parseStatusOutput';
import { sanitizeForLog, validateCliArgs } from '../utils/sanitizeCliArg';

const MAX_BUFFER_BYTES = 10 * 1024 * 1024;
const HEALTH_CHECK_TIMEOUT_MS = 10_000;
const GIT_DIRTY_TIMEOUT_MS = 5_000;

function isNotFoundCode(code: unknown): boolean {
  return code === 'ENOENT' || code === 'EACCES';
}

export class CliProcessGateway implements ICliGateway {
  private readonly configService: IConfigService;
  private readonly logger: ILogger;

  public constructor(configService: IConfigService, logger: ILogger) {
    this.configService = configService;
    this.logger = logger;
  }

  public async checkHealth(cwd?: string): Promise<CliHealthResult> {
    const { cliPath } = this.configService.getConfig();
    try {
      const result = await this.execFilePromise(cliPath, ['--version'], {
        cwd: cwd ?? process.cwd(),
        timeoutMs: HEALTH_CHECK_TIMEOUT_MS,
      });
      if (result.exitCode === 0) {
        return {
          available: true,
          cliPath,
          version: parseVersionOutput(result.stdout || result.stderr),
        };
      }
      return {
        available: false,
        cliPath,
        errorMessage: sanitizeForLog(result.stderr || result.stdout || `Exit code ${String(result.exitCode)}`),
      };
    } catch (err) {
      const msg = err instanceof Error ? sanitizeForLog(err.message) : 'Unknown CLI health error';
      return {
        available: false,
        cliPath,
        errorMessage: msg,
      };
    }
  }

  public async run(args: readonly string[], options: CliExecOptions): Promise<CliExecResult> {
    validateCliArgs(args);
    const { cliPath, execTimeoutSeconds } = this.configService.getConfig();
    const timeoutMs = options.timeoutMs ?? execTimeoutSeconds * 1000;

    this.logger.debug(`Running: ${cliPath} ${args.join(' ')} (cwd: ${options.cwd})`);
    return this.execFilePromise(cliPath, args, { ...options, timeoutMs });
  }

  public async runStreaming(
    args: readonly string[],
    options: CliExecOptions,
  ): Promise<CliExecResult> {
    validateCliArgs(args);
    const { cliPath, execTimeoutSeconds } = this.configService.getConfig();
    const timeoutMs = options.timeoutMs ?? execTimeoutSeconds * 1000;

    if (options.signal?.aborted) {
      return { exitCode: 130, stdout: '', stderr: '', cancelled: true };
    }

    this.logger.debug(`Streaming: ${cliPath} ${args.join(' ')} (cwd: ${options.cwd})`);

    return new Promise<CliExecResult>((resolve, reject) => {
      // OWASP A03: shell is strictly disabled; arguments are passed as an explicit array.
      const child = spawn(cliPath, [...args], {
        cwd: options.cwd,
        shell: false,
        windowsHide: true,
      });

      let stdout = '';
      let stderr = '';
      let settled = false;
      let cancelled = false;

      const cleanup = (): void => {
        if (timeoutHandle !== undefined) {
          clearTimeout(timeoutHandle);
        }
        options.signal?.removeEventListener('abort', onAbort);
      };

      const terminateChild = (): void => {
        if (!child.killed) {
          child.kill('SIGTERM');
          const killTimer = setTimeout(() => {
            if (!child.killed) {
              child.kill('SIGKILL');
            }
          }, 2000);
          killTimer.unref?.();
        }
      };

      const onAbort = (): void => {
        cancelled = true;
        terminateChild();
      };

      options.signal?.addEventListener('abort', onAbort, { once: true });

      const timeoutHandle =
        timeoutMs > 0
          ? setTimeout(() => {
              stderr += `\nCommand timed out after ${String(Math.round(timeoutMs / 1000))}s.`;
              terminateChild();
            }, timeoutMs)
          : undefined;

      child.stdout?.setEncoding('utf8');
      child.stdout?.on('data', (chunk: string) => {
        stdout += chunk;
        options.onStdout?.(chunk);
      });

      child.stderr?.setEncoding('utf8');
      child.stderr?.on('data', (chunk: string) => {
        stderr += chunk;
        options.onStderr?.(chunk);
      });

      child.on('error', (err: NodeJS.ErrnoException) => {
        if (settled) {
          return;
        }
        settled = true;
        cleanup();
        if (isNotFoundCode(err.code)) {
          reject(new CliNotFoundError(cliPath, `Could not execute "${cliPath}": ${err.message}`));
          return;
        }
        reject(err);
      });

      child.on('close', (code) => {
        if (settled) {
          return;
        }
        settled = true;
        cleanup();
        resolve({
          exitCode: cancelled ? 130 : (code ?? 1),
          stdout,
          stderr,
          cancelled,
        });
      });
    });
  }

  public async checkGitDirty(
    repoPath: string,
    timeoutMs: number = GIT_DIRTY_TIMEOUT_MS,
    signal?: AbortSignal,
  ): Promise<boolean> {
    if (signal?.aborted) {
      return false;
    }
    try {
      const result = await this.execFilePromise('git', ['-C', repoPath, 'status', '--porcelain'], {
        cwd: repoPath,
        timeoutMs,
        ...(signal ? { signal } : {}),
      });
      return result.exitCode === 0 && result.stdout.trim().length > 0;
    } catch {
      return false;
    }
  }

  private execFilePromise(
    executable: string,
    args: readonly string[],
    options: CliExecOptions,
  ): Promise<CliExecResult> {
    if (options.signal?.aborted) {
      return Promise.resolve({ exitCode: 130, stdout: '', stderr: '', cancelled: true });
    }

    return new Promise<CliExecResult>((resolve, reject) => {
      // OWASP A03: execFile with shell: false prevents command injection.
      execFile(
        executable,
        [...args],
        {
          cwd: options.cwd,
          timeout: options.timeoutMs ?? 0,
          maxBuffer: MAX_BUFFER_BYTES,
          encoding: 'utf8',
          shell: false,
          windowsHide: true,
          ...(options.signal ? { signal: options.signal } : {}),
        },
        (err, stdout, stderr) => {
          if (!err) {
            resolve({ exitCode: 0, stdout, stderr, cancelled: false });
            return;
          }

          const nodeErr = err as NodeJS.ErrnoException & {
            code?: string | number;
            killed?: boolean;
          };

          if (options.signal?.aborted || nodeErr.name === 'AbortError') {
            resolve({ exitCode: 130, stdout, stderr, cancelled: true });
            return;
          }

          if (isNotFoundCode(nodeErr.code)) {
            reject(
              new CliNotFoundError(executable, `Could not execute "${executable}": ${err.message}`),
            );
            return;
          }

          const exitCode = typeof nodeErr.code === 'number' ? nodeErr.code : 1;
          resolve({
            exitCode,
            stdout,
            stderr: stderr || err.message,
            cancelled: false,
          });
        },
      );
    });
  }
}
