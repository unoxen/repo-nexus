import * as path from 'node:path';
import type { MemberRepoStatus, PluginStatus } from '../contracts/types';
import { stripAnsi } from './sanitizeCliArg';

export interface ParsedStatusOutput {
  readonly manifestPath?: string;
  readonly localManifestExists: boolean;
  readonly reposDir?: string;
  readonly syncOutOfDate: boolean;
  readonly repos: readonly MemberRepoStatus[];
  readonly plugins: readonly PluginStatus[];
}

export function parseVersionOutput(raw: string): string {
  const cleaned = stripAnsi(raw).trim();
  const firstLine = cleaned.split(/\r?\n/)[0]?.trim() ?? '';
  const match = /^rnex\s+v?([0-9]+\.[0-9]+\.[0-9]+[^\s]*)$/i.exec(firstLine);
  if (match?.[1]) {
    return match[1];
  }
  return firstLine || 'unknown';
}

export function parseStatusOutput(raw: string, workspaceRoot: string): ParsedStatusOutput {
  const lines = stripAnsi(raw).split(/\r?\n/);

  let section: 'none' | 'config' | 'ai' | 'plugins' | 'repos' = 'none';
  let manifestPath: string | undefined;
  let localManifestExists = false;
  let reposDir: string | undefined;
  let syncOutOfDate = false;
  const plugins: PluginStatus[] = [];
  const repos: MemberRepoStatus[] = [];

  for (const rawLine of lines) {
    const line = rawLine.trimEnd();
    const trimmed = line.trim();

    if (trimmed === 'Configuration:') {
      section = 'config';
      continue;
    }
    if (trimmed.startsWith('Workspace AI Context')) {
      section = 'ai';
      continue;
    }
    if (trimmed === 'Active Plugins:') {
      section = 'plugins';
      continue;
    }
    if (trimmed === 'Member Repositories:') {
      section = 'repos';
      continue;
    }
    if (trimmed.length === 0) {
      continue;
    }

    if (section === 'config') {
      const repoCfgMatch = /Repo Config:\s+(.+?)\s+\((loaded|missing)\)/.exec(trimmed);
      if (repoCfgMatch?.[1]) {
        manifestPath = repoCfgMatch[1].trim();
        continue;
      }
      if (trimmed.includes('Local Config:')) {
        localManifestExists = /\(loaded\b/i.test(trimmed);
        continue;
      }
      const reposDirMatch = /Repos Dir:\s+(.+)$/.exec(trimmed);
      if (reposDirMatch?.[1]) {
        reposDir = reposDirMatch[1].trim();
        continue;
      }
      if (trimmed.includes('Sync Stamp:')) {
        syncOutOfDate = /out of sync/i.test(trimmed);
        continue;
      }
      continue;
    }

    if (section === 'plugins') {
      if (trimmed.startsWith('(No plugins')) {
        continue;
      }
      const scopedMatch = /^Scoped directory:\s+(.+)$/.exec(trimmed);
      if (scopedMatch?.[1] && plugins.length > 0) {
        const lastIdx = plugins.length - 1;
        const last = plugins[lastIdx];
        if (last) {
          plugins[lastIdx] = { ...last, scopedDir: scopedMatch[1].trim() };
        }
        continue;
      }
      if (trimmed.startsWith('↳')) {
        continue;
      }

      const disabledMatch = /^○\s+(\S+)\s+\[disabled locally\]/i.exec(trimmed);
      if (disabledMatch?.[1]) {
        plugins.push({
          name: disabledMatch[1],
          enabled: false,
          disabledLocally: true,
          missing: false,
        });
        continue;
      }

      const missingMatch = /^✗\s+(\S+)\s+MISSING/i.exec(trimmed);
      if (missingMatch?.[1]) {
        plugins.push({
          name: missingMatch[1],
          enabled: true,
          disabledLocally: false,
          missing: true,
        });
        continue;
      }

      const activeMatch = /^●\s+(\S+)\s+\(v([^)]+)\)(?:\s+-\s+(.+))?$/.exec(trimmed);
      if (activeMatch?.[1]) {
        const plugin: PluginStatus = {
          name: activeMatch[1],
          enabled: true,
          disabledLocally: false,
          missing: false,
          ...(activeMatch[2] ? { version: activeMatch[2].trim() } : {}),
          ...(activeMatch[3] ? { description: activeMatch[3].trim() } : {}),
        };
        plugins.push(plugin);
      }
      continue;
    }

    if (section === 'repos') {
      if (trimmed.startsWith('(No repositories')) {
        continue;
      }
      const resolvedReposDir = reposDir ?? path.join(workspaceRoot, 'repos');

      const disabledMatch = /^○\s+(\S+)\s+\[disabled\](?:\s+-\s+(.+))?$/i.exec(trimmed);
      if (disabledMatch?.[1]) {
        const name = disabledMatch[1];
        const url = disabledMatch[2]?.trim();
        repos.push({
          name,
          state: 'disabled',
          enabled: false,
          disabledLocally: false,
          cloned: false,
          dirty: false,
          readonly: false,
          localPath: path.resolve(resolvedReposDir, name),
          ...(url ? { url } : {}),
        });
        continue;
      }

      const missingMatch = /^✗\s+(\S+)\s+\[missing[^\]]*\](?:\s+-\s+(.+))?$/i.exec(trimmed);
      if (missingMatch?.[1]) {
        const name = missingMatch[1];
        const url = missingMatch[2]?.trim();
        repos.push({
          name,
          state: 'uncloned',
          enabled: true,
          disabledLocally: false,
          cloned: false,
          dirty: false,
          readonly: false,
          localPath: path.resolve(resolvedReposDir, name),
          ...(url ? { url } : {}),
        });
        continue;
      }

      const clonedMatch = /^●\s+(\S+)\s+\[([^\]]+)\](?:\s+\[readonly\])?(?:\s+-\s+(.+))?$/i.exec(
        trimmed,
      );
      if (clonedMatch?.[1]) {
        const name = clonedMatch[1];
        const branch = clonedMatch[2]?.trim();
        const isReadonly = /\[readonly\]/i.test(trimmed);
        const url = clonedMatch[3]?.trim();
        repos.push({
          name,
          state: 'cloned',
          enabled: true,
          disabledLocally: false,
          cloned: true,
          dirty: false,
          readonly: isReadonly,
          localPath: path.resolve(resolvedReposDir, name),
          ...(branch ? { branch } : {}),
          ...(url ? { url } : {}),
        });
      }
    }
  }

  return {
    ...(manifestPath ? { manifestPath } : {}),
    localManifestExists,
    ...(reposDir ? { reposDir } : {}),
    syncOutOfDate,
    repos,
    plugins,
  };
}

export function parseLocalDisabledRepos(localYamlContent: string): ReadonlySet<string> {
  const disabled = new Set<string>();
  const lines = localYamlContent.split(/\r?\n/);
  let inRepos = false;
  let currentRepo: string | undefined;

  for (const rawLine of lines) {
    const withoutComment = rawLine.replace(/#.*$/, '');
    if (withoutComment.trim().length === 0) {
      continue;
    }

    const indent = rawLine.length - rawLine.trimStart().length;
    const trimmed = withoutComment.trim();

    if (indent === 0) {
      inRepos = /^repos\s*:/.test(trimmed);
      currentRepo = undefined;
      continue;
    }

    if (!inRepos) {
      continue;
    }

    if (indent === 2) {
      const repoMatch = /^([A-Za-z0-9._-]+)\s*:/.exec(trimmed);
      currentRepo = repoMatch?.[1];
      continue;
    }

    if (indent >= 4 && currentRepo) {
      const enabledMatch = /^enabled\s*:\s*(\S+)/.exec(trimmed);
      if (enabledMatch?.[1]) {
        const val = enabledMatch[1].replace(/^['"]|['"]$/g, '').toLowerCase();
        if (['false', 'no', '0', 'disabled', 'off', 'none'].includes(val)) {
          disabled.add(currentRepo);
        } else {
          disabled.delete(currentRepo);
        }
      }
    }
  }

  return disabled;
}
