import { execFile, spawn } from 'node:child_process';
import type { ICliGateway, IConfigService, ILogger } from '../contracts/interfaces';
import {
  CliNotFoundError,
  WorkspaceUntrustedError,
  type CliExecOptions,
  type CliExecResult,
  type CliHealthResult,
} from '../contracts/types';
import { parseVersionOutput } from '../utils/parseStatusOutput';
import { redactUrlCredentials, sanitizeForLog, validateCliArgs } from '../utils/sanitizeCliArg';

const MAX_BUFFER_BYTES = 10 * 1024 * 1024;
const MAX_STREAM_RETAINED_BYTES = 256 * 1024;
const STREAM_TRUNCATION_BANNER = '...[output truncated to last 256 KiB]...\n';
const HEALTH_CHECK_TIMEOUT_MS = 10_000;
const GIT_DIRTY_TIMEOUT_MS = 5_000;
const DEFAULT_SIGKILL_GRACE_MS = 1500;

export interface CliProcessGatewayOptions {
  readonly sigkillGraceMs?: number;
}

interface CappedStreamBuffer {
  value: string;
  truncated: boolean;
}

function appendCappedStream(buf: CappedStreamBuffer, chunk: string): void {
  const combined = buf.value + chunk;
  if (combined.length > MAX_STREAM_RETAINED_BYTES) {
    buf.truncated = true;
    buf.value = combined.slice(combined.length - MAX_STREAM_RETAINED_BYTES);
  } else {
    buf.value = combined;
  }
}

function finalizeCappedStream(buf: CappedStreamBuffer): string {
  return buf.truncated ? `${STREAM_TRUNCATION_BANNER}${buf.value}` : buf.value;
}

function normalizeTimeoutMs(explicitMs: number | undefined, fallbackSeconds: number): number {
  const candidate = explicitMs ?? fallbackSeconds * 1000;
  if (Number.isFinite(candidate) && candidate > 0) {
    return candidate;
  }
  const fallbackMs = fallbackSeconds * 1000;
  return Number.isFinite(fallbackMs) && fallbackMs > 0 ? Math.max(1000, fallbackMs) : 120_000;
}

function isNotFoundCode(code: unknown): boolean {
  return code === 'ENOENT' || code === 'EACCES';
}

export class CliProcessGateway implements ICliGateway {
  private readonly configService: IConfigService;
  private readonly logger: ILogger;
  private readonly isTrusted: () => boolean;
  private readonly sigkillGraceMs: number;

  public constructor(
    configService: IConfigService,
    logger: ILogger,
    isTrusted: () => boolean = () => true,
    options?: CliProcessGatewayOptions,
  ) {
    this.configService = configService;
    this.logger = logger;
    this.isTrusted = isTrusted;
    const grace = options?.sigkillGraceMs;
    this.sigkillGraceMs =
      grace !== undefined && Number.isFinite(grace) && grace >= 0 ? grace : DEFAULT_SIGKILL_GRACE_MS;
  }

  public async checkHealth(cwd?: string): Promise<CliHealthResult> {
    this.assertTrusted();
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
      if (err instanceof WorkspaceUntrustedError) {
        throw err;
      }
      const msg = err instanceof Error ? sanitizeForLog(err.message) : 'Unknown CLI health error';
      return {
        available: false,
        cliPath,
        errorMessage: msg,
      };
    }
  }

  public async run(args: readonly string[], options: CliExecOptions): Promise<CliExecResult> {
    this.assertTrusted();
    validateCliArgs(args);
    const { cliPath, execTimeoutSeconds } = this.configService.getConfig();
    const timeoutMs = normalizeTimeoutMs(options.timeoutMs, execTimeoutSeconds);

    this.logger.debug(
      redactUrlCredentials(`Running: ${cliPath} ${args.join(' ')} (cwd: ${options.cwd})`),
    );
    return this.execFilePromise(cliPath, args, { ...options, timeoutMs });
  }

  public async runStreaming(
    args: readonly string[],
    options: CliExecOptions,
  ): Promise<CliExecResult> {
    this.assertTrusted();
    validateCliArgs(args);
    const { cliPath, execTimeoutSeconds } = this.configService.getConfig();
    const timeoutMs = normalizeTimeoutMs(options.timeoutMs, execTimeoutSeconds);

    if (options.signal?.aborted) {
      return { exitCode: 130, stdout: '', stderr: '', cancelled: true };
    }

    this.logger.debug(
      redactUrlCredentials(`Streaming: ${cliPath} ${args.join(' ')} (cwd: ${options.cwd})`),
    );

    return new Promise<CliExecResult>((resolve, reject) => {
      // OWASP A03: shell is strictly disabled; detached POSIX process group allows tree teardown.
      const useProcessGroup = process.platform !== 'win32';
      const child = spawn(cliPath, [...args], {
        cwd: options.cwd,
        shell: false,
        windowsHide: true,
        detached: useProcessGroup,
      });

      const stdoutBuf: CappedStreamBuffer = { value: '', truncated: false };
      const stderrBuf: CappedStreamBuffer = { value: '', truncated: false };
      let settled = false;
      let cancelled = false;
      let terminated = false;
      let timeoutHandle: ReturnType<typeof setTimeout> | undefined;
      let killTimer: ReturnType<typeof setTimeout> | undefined;

      const isChildAlive = (): boolean => child.exitCode === null && child.signalCode === null;

      const sendSignal = (signal: NodeJS.Signals): void => {
        if (useProcessGroup && child.pid !== undefined) {
          try {
            process.kill(-child.pid, signal);
            return;
          } catch (err) {
            if ((err as NodeJS.ErrnoException).code === 'ESRCH') {
              return;
            }
          }
        }
        try {
          child.kill(signal);
        } catch {
          // Process already exited
        }
      };

      const cleanup = (): void => {
        if (timeoutHandle !== undefined) {
          clearTimeout(timeoutHandle);
          timeoutHandle = undefined;
        }
        if (killTimer !== undefined) {
          clearTimeout(killTimer);
          killTimer = undefined;
        }
        options.signal?.removeEventListener('abort', onAbort);
      };

      const terminateChild = (): void => {
        if (terminated || !isChildAlive()) {
          return;
        }
        terminated = true;
        sendSignal('SIGTERM');
        killTimer = setTimeout(() => {
          killTimer = undefined;
          if (!settled && isChildAlive()) {
            sendSignal('SIGKILL');
          }
        }, this.sigkillGraceMs);
        killTimer.unref?.();
      };

      const onAbort = (): void => {
        cancelled = true;
        terminateChild();
      };

      options.signal?.addEventListener('abort', onAbort, { once: true });

      timeoutHandle = setTimeout(() => {
        appendCappedStream(
          stderrBuf,
          `\nCommand timed out after ${String(Math.round(timeoutMs / 1000))}s.`,
        );
        terminateChild();
      }, timeoutMs);
      timeoutHandle.unref?.();

      child.stdout?.setEncoding('utf8');
      child.stdout?.on('data', (chunk: string) => {
        appendCappedStream(stdoutBuf, chunk);
        options.onStdout?.(chunk);
      });

      child.stderr?.setEncoding('utf8');
      child.stderr?.on('data', (chunk: string) => {
        appendCappedStream(stderrBuf, chunk);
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
          stdout: finalizeCappedStream(stdoutBuf),
          stderr: finalizeCappedStream(stderrBuf),
          cancelled,
        });
      });
    });
  }

  private assertTrusted(): void {
    if (!this.isTrusted()) {
      throw new WorkspaceUntrustedError();
    }
  }

  public async checkGitDirty(
    repoPath: string,
    timeoutMs: number = GIT_DIRTY_TIMEOUT_MS,
    signal?: AbortSignal,
  ): Promise<boolean> {
    this.assertTrusted();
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
