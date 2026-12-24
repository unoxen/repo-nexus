import * as path from 'node:path';
import type { ICliGateway } from '../contracts/ICliGateway';
import type { IConfigService } from '../contracts/IConfigService';
import type { ILogger } from '../contracts/ILogger';
import type { IStatusService } from '../contracts/IStatusService';
import type { IWorkspaceFs } from '../contracts/IWorkspaceFs';
import {
  CliNotFoundError,
  WorkspaceUntrustedError,
  type AiContextFileStatus,
  type DisposableLike,
  type MemberRepoStatus,
  type RepoCounts,
  type WorkspaceStatusSnapshot,
} from '../contracts/types';
import { resolveWorkspaceRoot } from '../helpers/resolveWorkspaceRoot';
import { createDebounced, type DebouncedFunction } from '../utils/debounce';
import {
  parseLocalDisabledRepos,
  parseRepoCustomPaths,
  parseStatusOutput,
} from '../utils/parseStatusOutput';
import { sanitizeForLog } from '../utils/sanitizeCliArg';

const WATCH_DEBOUNCE_MS = 500;
const DIRTY_CHECK_CONCURRENCY = 4;

const EMPTY_COUNTS: RepoCounts = Object.freeze({
  total: 0,
  active: 0,
  cloned: 0,
  uncloned: 0,
  disabled: 0,
  dirty: 0,
});

function createInitialSnapshot(): WorkspaceStatusSnapshot {
  return {
    state: 'no-workspace',
    localManifestExists: false,
    syncOutOfDate: false,
    repos: [],
    plugins: [],
    contextFiles: [],
    counts: EMPTY_COUNTS,
    updatedAt: Date.now(),
  };
}

function computeCounts(repos: readonly MemberRepoStatus[]): RepoCounts {
  let active = 0;
  let cloned = 0;
  let uncloned = 0;
  let disabled = 0;
  let dirty = 0;

  for (const repo of repos) {
    if (!repo.enabled) {
      disabled += 1;
      continue;
    }
    active += 1;
    if (repo.cloned) {
      cloned += 1;
      if (repo.dirty) {
        dirty += 1;
      }
    } else {
      uncloned += 1;
    }
  }

  return Object.freeze({
    total: repos.length,
    active,
    cloned,
    uncloned,
    disabled,
    dirty,
  });
}

async function mapWithConcurrency<TInput, TOutput>(
  items: readonly TInput[],
  concurrency: number,
  worker: (item: TInput) => Promise<TOutput>,
): Promise<TOutput[]> {
  const results = new Array<TOutput>(items.length);
  let nextIndex = 0;

  const runWorker = async (): Promise<void> => {
    while (nextIndex < items.length) {
      const currentIndex = nextIndex;
      nextIndex += 1;
      const item = items[currentIndex];
      if (item !== undefined) {
        results[currentIndex] = await worker(item);
      }
    }
  };

  const workers = Array.from({ length: Math.min(concurrency, items.length) }, () => runWorker());
  await Promise.all(workers);
  return results;
}

export interface StatusServiceOptions {
  readonly debounceMs?: number;
  readonly onContextChange?: (contextKey: string, value: boolean) => void;
  readonly isTrusted?: () => boolean;
}

export class StatusService implements IStatusService {
  private readonly configService: IConfigService;
  private readonly cliGateway: ICliGateway;
  private readonly workspaceFs: IWorkspaceFs;
  private readonly logger: ILogger;
  private readonly onContextChange: ((contextKey: string, value: boolean) => void) | undefined;
  private readonly isTrusted: () => boolean;
  private readonly listeners = new Set<(snapshot: WorkspaceStatusSnapshot) => void>();
  private readonly debouncedRefresh: DebouncedFunction<[string]>;
  private readonly disposables: DisposableLike[] = [];
  private readonly watcherDisposables: DisposableLike[] = [];

  private snapshot: WorkspaceStatusSnapshot = createInitialSnapshot();
  private refreshGeneration = 0;
  private activeController: AbortController | undefined;
  private pollTimer: ReturnType<typeof setInterval> | undefined;
  private lastCliPath: string;
  private started = false;
  private disposed = false;

  public constructor(
    configService: IConfigService,
    cliGateway: ICliGateway,
    workspaceFs: IWorkspaceFs,
    logger: ILogger,
    options?: StatusServiceOptions,
  ) {
    this.configService = configService;
    this.cliGateway = cliGateway;
    this.workspaceFs = workspaceFs;
    this.logger = logger;
    this.onContextChange = options?.onContextChange;
    this.isTrusted = options?.isTrusted ?? (() => true);
    this.lastCliPath = configService.getConfig().cliPath;

    const delay = options?.debounceMs ?? WATCH_DEBOUNCE_MS;
    this.debouncedRefresh = createDebounced((reason: string) => {
      void this.refresh(reason);
    }, delay);
  }

  public getSnapshot(): WorkspaceStatusSnapshot {
    return this.snapshot;
  }

  public setRefreshing(label = 'syncing...'): void {
    if (this.disposed || this.snapshot.state === 'no-workspace') {
      return;
    }
    this.emit({
      ...this.snapshot,
      state: 'refreshing',
      refreshingLabel: label,
      updatedAt: Date.now(),
    });
  }

  public onDidChange(listener: (snapshot: WorkspaceStatusSnapshot) => void): DisposableLike {
    this.listeners.add(listener);
    return {
      dispose: () => {
        this.listeners.delete(listener);
      },
    };
  }

  public start(): void {
    if (this.started || this.disposed) {
      return;
    }
    this.started = true;

    this.registerWatchers();

    const folderSub = this.workspaceFs.onDidChangeWorkspaceFolders?.(() => {
      this.logger.debug('Workspace folders changed; recreating watchers and scheduling status refresh.');
      this.registerWatchers();
      this.debouncedRefresh('workspace-folders');
    });
    if (folderSub) {
      this.disposables.push(folderSub);
    }

    const configSub = this.configService.onDidChange((cfg) => {
      this.configurePolling(cfg.pollIntervalSeconds);
      if (cfg.cliPath !== this.lastCliPath) {
        this.lastCliPath = cfg.cliPath;
        void this.refresh('config-cli-path');
      }
    });
    this.disposables.push(configSub);

    this.configurePolling(this.configService.getConfig().pollIntervalSeconds);
    void this.refresh('startup');
  }

  public async refresh(reason = 'manual'): Promise<WorkspaceStatusSnapshot> {
    if (this.disposed) {
      return this.snapshot;
    }
    if (!this.isTrusted()) {
      throw new WorkspaceUntrustedError();
    }

    // Cancel any in-flight refresh so only the latest generation can commit state.
    this.activeController?.abort();
    const controller = new AbortController();
    this.activeController = controller;
    this.refreshGeneration += 1;
    const generation = this.refreshGeneration;

    this.logger.debug(`Starting status refresh (reason=${reason}, gen=${String(generation)}).`);

    const resolved = await resolveWorkspaceRoot(
      this.workspaceFs.getWorkspaceFolderPaths(),
      this.workspaceFs,
    );

    if (generation !== this.refreshGeneration || this.disposed) {
      return this.snapshot;
    }

    if (!resolved) {
      const next: WorkspaceStatusSnapshot = {
        ...createInitialSnapshot(),
        state: 'no-workspace',
        updatedAt: Date.now(),
      };
      this.emit(next);
      return next;
    }

    const { workspaceRoot, manifestPath } = resolved;

    const health = await this.cliGateway.checkHealth(workspaceRoot);
    if (generation !== this.refreshGeneration || this.disposed) {
      return this.snapshot;
    }

    if (!health.available) {
      const next: WorkspaceStatusSnapshot = {
        ...createInitialSnapshot(),
        state: 'cli-missing',
        workspaceRoot,
        manifestPath,
        ...(health.errorMessage ? { errorMessage: health.errorMessage } : {}),
        updatedAt: Date.now(),
      };
      this.emit(next);
      return next;
    }

    try {
      const result = await this.cliGateway.run(['status'], {
        cwd: workspaceRoot,
        signal: controller.signal,
      });

      if (generation !== this.refreshGeneration || this.disposed || result.cancelled) {
        return this.snapshot;
      }

      if (result.exitCode !== 0) {
        const errText = sanitizeForLog(result.stderr || result.stdout || `Exit code ${String(result.exitCode)}`).trim();
        const next: WorkspaceStatusSnapshot = {
          ...this.snapshot,
          state: 'error',
          workspaceRoot,
          manifestPath,
          ...(health.version ? { cliVersion: health.version } : {}),
          errorMessage: errText || 'rnex status failed',
          updatedAt: Date.now(),
        };
        this.emit(next);
        return next;
      }

      // Read shared + local manifests (best-effort) to resolve custom repos.<name>.path
      // and local override enabled flags accurately.
      const customRepoPaths = new Map<string, string>();
      try {
        const sharedYaml = await this.workspaceFs.readFile(manifestPath);
        for (const [repoName, customPath] of parseRepoCustomPaths(sharedYaml)) {
          customRepoPaths.set(repoName, customPath);
        }
      } catch {
        // Ignore unreadable shared manifest during enrichment
      }

      let localDisabled = new Set<string>();
      const localManifestPath = path.join(workspaceRoot, '.local.rnex.yaml');
      const hasLocalManifestHint = await this.workspaceFs.exists(localManifestPath);
      let localYamlContent: string | undefined;
      if (hasLocalManifestHint) {
        try {
          localYamlContent = await this.workspaceFs.readFile(localManifestPath);
          localDisabled = new Set(parseLocalDisabledRepos(localYamlContent));
          for (const [repoName, customPath] of parseRepoCustomPaths(localYamlContent)) {
            customRepoPaths.set(repoName, customPath);
          }
        } catch {
          // Ignore unreadable local manifest; treat as no local overrides detected
        }
      }

      const parsed = parseStatusOutput(result.stdout, workspaceRoot, customRepoPaths);
      if (parsed.localManifestExists && !localYamlContent) {
        try {
          localYamlContent = await this.workspaceFs.readFile(localManifestPath);
          localDisabled = new Set(parseLocalDisabledRepos(localYamlContent));
        } catch {
          // Ignore unreadable local manifest
        }
      }

      if (generation !== this.refreshGeneration || this.disposed) {
        return this.snapshot;
      }

      // Enrich cloned repos with Git dirty status (bounded concurrency)
      const enrichedRepos = await mapWithConcurrency(
        parsed.repos,
        DIRTY_CHECK_CONCURRENCY,
        async (repo): Promise<MemberRepoStatus> => {
          if (!repo.enabled) {
            return {
              ...repo,
              disabledLocally: localDisabled.has(repo.name),
            };
          }
          if (repo.cloned && repo.localPath) {
            const dirty = await this.cliGateway.checkGitDirty(
              repo.localPath,
              5000,
              controller.signal,
            );
            return {
              ...repo,
              dirty,
              state: dirty ? 'dirty' : 'cloned',
            };
          }
          return repo;
        },
      );

      if (generation !== this.refreshGeneration || this.disposed) {
        return this.snapshot;
      }

      const contextFiles = await this.inspectContextFiles(workspaceRoot, parsed.manifestPath ?? manifestPath);
      if (generation !== this.refreshGeneration || this.disposed) {
        return this.snapshot;
      }

      const counts = computeCounts(enrichedRepos);
      const hasMissingPlugin = parsed.plugins.some((plugin) => plugin.missing);
      const needsAttention =
        counts.uncloned > 0 ||
        counts.dirty > 0 ||
        parsed.syncOutOfDate ||
        hasMissingPlugin ||
        parsed.missingAiContext;

      const next: WorkspaceStatusSnapshot = {
        state: needsAttention ? 'attention' : 'healthy',
        workspaceRoot,
        ...(health.version ? { cliVersion: health.version } : {}),
        manifestPath: parsed.manifestPath ?? manifestPath,
        localManifestExists: parsed.localManifestExists,
        ...(parsed.reposDir ? { reposDir: parsed.reposDir } : {}),
        syncOutOfDate: parsed.syncOutOfDate,
        repos: enrichedRepos,
        plugins: parsed.plugins,
        contextFiles,
        counts,
        updatedAt: Date.now(),
      };

      this.emit(next);
      return next;
    } catch (err) {
      if (generation !== this.refreshGeneration || this.disposed) {
        return this.snapshot;
      }
      if (err instanceof WorkspaceUntrustedError) {
        throw err;
      }
      if (err instanceof CliNotFoundError) {
        const next: WorkspaceStatusSnapshot = {
          ...createInitialSnapshot(),
          state: 'cli-missing',
          workspaceRoot,
          manifestPath,
          errorMessage: sanitizeForLog(err.message),
          updatedAt: Date.now(),
        };
        this.emit(next);
        return next;
      }
      const message = err instanceof Error ? sanitizeForLog(err.message) : 'Unexpected status error';
      const next: WorkspaceStatusSnapshot = {
        ...this.snapshot,
        state: 'error',
        workspaceRoot,
        manifestPath,
        errorMessage: message,
        updatedAt: Date.now(),
      };
      this.emit(next);
      return next;
    }
  }

  public dispose(): void {
    this.disposed = true;
    this.debouncedRefresh.cancel();
    this.activeController?.abort();
    this.clearPolling();
    this.clearWatchers();
    for (const sub of this.disposables) {
      sub.dispose();
    }
    this.disposables.length = 0;
    this.listeners.clear();
  }

  private registerWatchers(): void {
    this.clearWatchers();
    if (this.disposed) {
      return;
    }
    const watchPatterns = [
      '**/rnex.yaml',
      '**/.rnex.yaml',
      '**/.local.rnex.yaml',
      '**/.rnex/sync_stamp',
      '**/.rnex/ai-instructions.md',
      '**/.rnex/repos-instructions.md',
      '**/.rnex/plugins/**',
    ];
    for (const pattern of watchPatterns) {
      const sub = this.workspaceFs.watch(pattern, (uriPath) => {
        if (
          uriPath.includes(`${path.sep}node_modules${path.sep}`) ||
          uriPath.includes(`${path.sep}.git${path.sep}`)
        ) {
          return;
        }
        this.logger.debug(`Watcher event on ${uriPath}; scheduling status refresh.`);
        this.debouncedRefresh('watcher');
      });
      this.watcherDisposables.push(sub);
    }
  }

  private clearWatchers(): void {
    for (const sub of this.watcherDisposables) {
      sub.dispose();
    }
    this.watcherDisposables.length = 0;
  }

  private configurePolling(intervalSeconds: number): void {
    this.clearPolling();
    if (intervalSeconds <= 0 || this.disposed) {
      return;
    }
    this.pollTimer = setInterval(() => {
      if (this.snapshot.state !== 'refreshing') {
        void this.refresh('poll');
      }
    }, intervalSeconds * 1000);
    this.pollTimer.unref?.();
  }

  private clearPolling(): void {
    if (this.pollTimer !== undefined) {
      clearInterval(this.pollTimer);
      this.pollTimer = undefined;
    }
  }

  private async inspectContextFiles(
    workspaceRoot: string,
    manifestPath: string,
  ): Promise<readonly AiContextFileStatus[]> {
    const manifestRel = path.basename(manifestPath);
    const candidates: readonly { relativePath: string; label: string }[] = [
      { relativePath: '.rnex/ai-instructions.md', label: 'Compiled AI Instructions' },
      { relativePath: '.rnex/repos-instructions.md', label: 'Repository Access Instructions' },
      { relativePath: manifestRel, label: 'Shared Workspace Manifest' },
      { relativePath: '.local.rnex.yaml', label: 'Local Override Manifest' },
    ];

    const results: AiContextFileStatus[] = [];
    for (const item of candidates) {
      const exists = await this.workspaceFs.exists(path.join(workspaceRoot, item.relativePath));
      results.push({ ...item, exists });
    }
    return results;
  }

  private emit(next: WorkspaceStatusSnapshot): void {
    this.snapshot = next;
    this.onContextChange?.('rnex.hasWorkspace', next.state !== 'no-workspace');
    this.onContextChange?.('rnex.cliMissing', next.state === 'cli-missing');
    for (const listener of this.listeners) {
      listener(next);
    }
  }
}
