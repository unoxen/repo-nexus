import * as vscode from 'vscode';
import type { IConfigService } from '../contracts/IConfigService';
import {
  ConfigValidationError,
  type DisposableLike,
  type ExtensionConfig,
  type LogLevel,
  type RevealOutputPolicy,
} from '../contracts/types';
import { validateCliPath } from '../utils/sanitizeCliArg';

export interface IConfigReader {
  readRaw(): Record<string, unknown>;
  onDidChange?(listener: () => void): DisposableLike;
}

export const DEFAULT_CONFIG: Readonly<ExtensionConfig> = Object.freeze({
  cliPath: 'rnex',
  statusEnabled: true,
  pollIntervalSeconds: 60,
  showCounts: true,
  execTimeoutSeconds: 120,
  revealOutputOnRun: 'onError',
  autoSyncOnManifestSave: false,
  loggingLevel: 'info',
});

const VALID_REVEAL_POLICIES: ReadonlySet<RevealOutputPolicy> = new Set([
  'always',
  'onError',
  'never',
]);

const VALID_LOG_LEVELS: ReadonlySet<LogLevel> = new Set(['error', 'warn', 'info', 'debug']);

function configsEqual(a: Readonly<ExtensionConfig>, b: Readonly<ExtensionConfig>): boolean {
  return (
    a.cliPath === b.cliPath &&
    a.statusEnabled === b.statusEnabled &&
    a.pollIntervalSeconds === b.pollIntervalSeconds &&
    a.showCounts === b.showCounts &&
    a.execTimeoutSeconds === b.execTimeoutSeconds &&
    a.revealOutputOnRun === b.revealOutputOnRun &&
    a.autoSyncOnManifestSave === b.autoSyncOnManifestSave &&
    a.loggingLevel === b.loggingLevel
  );
}

function expectBoolean(raw: Record<string, unknown>, key: string, fallback: boolean): boolean {
  const val = raw[key];
  if (val === undefined) {
    return fallback;
  }
  if (typeof val !== 'boolean') {
    throw new ConfigValidationError(`rnex.${key}`, `Setting "rnex.${key}" must be a boolean.`);
  }
  return val;
}

function expectIntegerRange(
  raw: Record<string, unknown>,
  key: string,
  fallback: number,
  min: number,
  max: number,
): number {
  const val = raw[key];
  if (val === undefined) {
    return fallback;
  }
  if (typeof val !== 'number' || !Number.isInteger(val) || val < min || val > max) {
    throw new ConfigValidationError(
      `rnex.${key}`,
      `Setting "rnex.${key}" must be an integer between ${String(min)} and ${String(max)}.`,
    );
  }
  return val;
}

export function parseAndValidateConfig(raw: Record<string, unknown>): Readonly<ExtensionConfig> {
  const rawCliPath = raw['cliPath'];
  let cliPath: string;
  if (rawCliPath === undefined) {
    cliPath = DEFAULT_CONFIG.cliPath;
  } else if (typeof rawCliPath !== 'string') {
    throw new ConfigValidationError('rnex.cliPath', 'Setting "rnex.cliPath" must be a string.');
  } else {
    cliPath = validateCliPath(rawCliPath);
  }

  const statusEnabled = expectBoolean(raw, 'status.enabled', DEFAULT_CONFIG.statusEnabled);
  const pollIntervalSeconds = expectIntegerRange(
    raw,
    'status.pollIntervalSeconds',
    DEFAULT_CONFIG.pollIntervalSeconds,
    0,
    3600,
  );
  const showCounts = expectBoolean(raw, 'status.showCounts', DEFAULT_CONFIG.showCounts);
  const execTimeoutSeconds = expectIntegerRange(
    raw,
    'exec.timeoutSeconds',
    DEFAULT_CONFIG.execTimeoutSeconds,
    5,
    3600,
  );

  const rawReveal = raw['exec.revealOutputOnRun'];
  let revealOutputOnRun: RevealOutputPolicy = DEFAULT_CONFIG.revealOutputOnRun;
  if (rawReveal !== undefined) {
    if (typeof rawReveal !== 'string' || !VALID_REVEAL_POLICIES.has(rawReveal as RevealOutputPolicy)) {
      throw new ConfigValidationError(
        'rnex.exec.revealOutputOnRun',
        'Setting "rnex.exec.revealOutputOnRun" must be one of "always", "onError", or "never".',
      );
    }
    revealOutputOnRun = rawReveal as RevealOutputPolicy;
  }

  const autoSyncOnManifestSave = expectBoolean(
    raw,
    'workspace.autoSyncOnManifestSave',
    DEFAULT_CONFIG.autoSyncOnManifestSave,
  );

  const rawLogLevel = raw['logging.level'];
  let loggingLevel: LogLevel = DEFAULT_CONFIG.loggingLevel;
  if (rawLogLevel !== undefined) {
    if (typeof rawLogLevel !== 'string' || !VALID_LOG_LEVELS.has(rawLogLevel as LogLevel)) {
      throw new ConfigValidationError(
        'rnex.logging.level',
        'Setting "rnex.logging.level" must be one of "error", "warn", "info", or "debug".',
      );
    }
    loggingLevel = rawLogLevel as LogLevel;
  }

  return Object.freeze({
    cliPath,
    statusEnabled,
    pollIntervalSeconds,
    showCounts,
    execTimeoutSeconds,
    revealOutputOnRun,
    autoSyncOnManifestSave,
    loggingLevel,
  });
}

export function createVsCodeConfigReader(): IConfigReader {
  return {
    readRaw(): Record<string, unknown> {
      const cfg = vscode.workspace.getConfiguration('rnex');
      return {
        cliPath: cfg.get('cliPath'),
        'status.enabled': cfg.get('status.enabled'),
        'status.pollIntervalSeconds': cfg.get('status.pollIntervalSeconds'),
        'status.showCounts': cfg.get('status.showCounts'),
        'exec.timeoutSeconds': cfg.get('exec.timeoutSeconds'),
        'exec.revealOutputOnRun': cfg.get('exec.revealOutputOnRun'),
        'workspace.autoSyncOnManifestSave': cfg.get('workspace.autoSyncOnManifestSave'),
        'logging.level': cfg.get('logging.level'),
      };
    },
    onDidChange(listener: () => void): DisposableLike {
      return vscode.workspace.onDidChangeConfiguration((event) => {
        if (event.affectsConfiguration('rnex')) {
          listener();
        }
      });
    },
  };
}

export class ConfigService implements IConfigService, DisposableLike {
  private readonly reader: IConfigReader;
  private readonly onValidationError: ((err: ConfigValidationError) => void) | undefined;
  private readonly listeners = new Set<(config: Readonly<ExtensionConfig>) => void>();
  private readonly subscription: DisposableLike | undefined;
  private current: Readonly<ExtensionConfig>;

  public constructor(
    reader?: IConfigReader,
    onValidationError?: (err: ConfigValidationError) => void,
  ) {
    this.reader = reader ?? createVsCodeConfigReader();
    this.onValidationError = onValidationError;
    this.current = this.loadSafe(true);
    this.subscription = this.reader.onDidChange?.(() => {
      const next = this.loadSafe(false);
      if (configsEqual(this.current, next)) {
        return;
      }
      this.current = next;
      for (const listener of this.listeners) {
        listener(next);
      }
    });
  }

  public getConfig(): Readonly<ExtensionConfig> {
    return this.current;
  }

  public reload(): Readonly<ExtensionConfig> {
    const next = parseAndValidateConfig(this.reader.readRaw());
    this.current = next;
    for (const listener of this.listeners) {
      listener(next);
    }
    return next;
  }

  public onDidChange(listener: (config: Readonly<ExtensionConfig>) => void): DisposableLike {
    this.listeners.add(listener);
    return {
      dispose: () => {
        this.listeners.delete(listener);
      },
    };
  }

  public dispose(): void {
    this.subscription?.dispose();
    this.listeners.clear();
  }

  private loadSafe(strictThrowIfNoHandler: boolean): Readonly<ExtensionConfig> {
    try {
      return parseAndValidateConfig(this.reader.readRaw());
    } catch (err) {
      if (err instanceof ConfigValidationError) {
        if (this.onValidationError) {
          this.onValidationError(err);
          return this.current ?? DEFAULT_CONFIG;
        }
        if (strictThrowIfNoHandler) {
          throw err;
        }
      }
      throw err;
    }
  }
}
