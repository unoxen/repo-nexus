import * as vscode from 'vscode';
import type {
  ICliGateway,
  IConfigService,
  ILogger,
  IStatusService,
  IWorkspaceFs,
} from '../contracts/interfaces';
import {
  CliExecutionError,
  WorkspaceNotFoundError,
  type CliExecResult,
  type MemberRepoStatus,
  type RepoTreeNode,
} from '../contracts/types';
import { resolveWorkspaceRoot } from '../helpers/resolveWorkspaceRoot';
import { redactUrlCredentials } from '../utils/sanitizeCliArg';

export class OperationQueue {
  private tail: Promise<unknown> = Promise.resolve();

  public enqueue<T>(task: () => Promise<T>): Promise<T> {
    const run = this.tail.then(task, task);
    this.tail = run.then(
      () => undefined,
      () => undefined,
    );
    return run;
  }
}

export interface RunProgressOptions {
  readonly title: string;
  readonly args: readonly string[];
  readonly cwd: string;
  readonly cliGateway: ICliGateway;
  readonly configService: IConfigService;
  readonly logger: ILogger;
  readonly cancellable?: boolean;
}

export interface QueuedCliCommandOptions extends RunProgressOptions {
  readonly queue: OperationQueue;
  readonly statusService: IStatusService;
  readonly refreshingLabel: string;
  readonly refreshReason: string;
  readonly successMessage: string;
}

export async function requireWorkspaceRoot(
  statusService: IStatusService,
  workspaceFs: IWorkspaceFs,
): Promise<string> {
  const fromSnapshot = statusService.getSnapshot().workspaceRoot;
  if (fromSnapshot) {
    return fromSnapshot;
  }
  const resolved = await resolveWorkspaceRoot(workspaceFs.getWorkspaceFolderPaths(), workspaceFs);
  if (resolved) {
    return resolved.workspaceRoot;
  }
  throw new WorkspaceNotFoundError();
}

export async function runStreamingWithProgress(options: RunProgressOptions): Promise<CliExecResult> {
  const { title, args, cwd, cliGateway, configService, logger, cancellable = true } = options;
  const config = configService.getConfig();
  const safeCommand = redactUrlCredentials(`rnex ${args.join(' ')}`);

  if (config.revealOutputOnRun === 'always') {
    logger.show(true);
  }
  logger.info(`> ${safeCommand}`);

  const result = await vscode.window.withProgress(
    {
      location: vscode.ProgressLocation.Notification,
      title: redactUrlCredentials(title),
      cancellable,
    },
    async (_progress, token) => {
      const controller = new AbortController();
      const cancelSub = token.onCancellationRequested(() => controller.abort());
      try {
        return await cliGateway.runStreaming(args, {
          cwd,
          timeoutMs: config.execTimeoutSeconds * 1000,
          signal: controller.signal,
          onStdout: (chunk) => logger.appendRaw(chunk),
          onStderr: (chunk) => logger.appendRaw(chunk),
        });
      } finally {
        cancelSub.dispose();
      }
    },
  );

  if (result.cancelled) {
    logger.warn(`Cancelled: ${safeCommand}`);
    return result;
  }
  if (result.exitCode !== 0) {
    if (config.revealOutputOnRun === 'onError') {
      logger.show(true);
    }
    throw new CliExecutionError(safeCommand, result.exitCode, result.stderr);
  }
  return result;
}

export async function executeQueuedCliCommand(options: QueuedCliCommandOptions): Promise<void> {
  const { queue, statusService, refreshingLabel, refreshReason, successMessage, ...runOpts } = options;
  await queue.enqueue(async () => {
    statusService.setRefreshing(refreshingLabel);
    try {
      const result = await runStreamingWithProgress(runOpts);
      if (!result.cancelled) {
        await vscode.window.showInformationMessage(successMessage);
      }
    } finally {
      await statusService.refresh(refreshReason);
    }
  });
}

export function extractRepoTreeNode(target: unknown): MemberRepoStatus | undefined {
  if (
    target !== null &&
    typeof target === 'object' &&
    'kind' in target &&
    (target as RepoTreeNode).kind === 'repo'
  ) {
    return (target as RepoTreeNode).repo;
  }
  return undefined;
}

export function extractRepoName(target: unknown): string | undefined {
  if (typeof target === 'string' && target.trim().length > 0) {
    return target;
  }
  return extractRepoTreeNode(target)?.name;
}

export function wrapValidator(
  validateFn: (val: string) => unknown,
  optional = false,
): (val: string) => string | undefined {
  return (val: string): string | undefined => {
    if (optional && val.trim().length === 0) {
      return undefined;
    }
    try {
      validateFn(val);
      return undefined;
    } catch (err) {
      return err instanceof Error ? err.message : 'Invalid value';
    }
  };
}
