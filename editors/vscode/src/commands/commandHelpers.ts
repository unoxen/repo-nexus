import * as vscode from 'vscode';
import type { ICliGateway } from '../contracts/ICliGateway';
import type { IConfigService } from '../contracts/IConfigService';
import type { ILogger } from '../contracts/ILogger';
import type { IStatusService } from '../contracts/IStatusService';
import type { IWorkspaceFs } from '../contracts/IWorkspaceFs';
import {
  CliExecutionError,
  WorkspaceNotFoundError,
  type CliExecResult,
} from '../contracts/types';
import { resolveWorkspaceRoot } from '../helpers/resolveWorkspaceRoot';

export interface RunProgressOptions {
  readonly title: string;
  readonly args: readonly string[];
  readonly cwd: string;
  readonly cliGateway: ICliGateway;
  readonly configService: IConfigService;
  readonly logger: ILogger;
  readonly cancellable?: boolean;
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

  if (config.revealOutputOnRun === 'always') {
    logger.show(true);
  }

  logger.info(`> rnex ${args.join(' ')}`);

  const result = await vscode.window.withProgress(
    {
      location: vscode.ProgressLocation.Notification,
      title,
      cancellable,
    },
    async (_progress, token) => {
      const controller = new AbortController();
      const cancelSub = token.onCancellationRequested(() => {
        controller.abort();
      });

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
    logger.warn(`Cancelled: rnex ${args.join(' ')}`);
    return result;
  }

  if (result.exitCode !== 0) {
    if (config.revealOutputOnRun === 'onError') {
      logger.show(true);
    }
    throw new CliExecutionError(`rnex ${args.join(' ')}`, result.exitCode, result.stderr);
  }

  return result;
}
