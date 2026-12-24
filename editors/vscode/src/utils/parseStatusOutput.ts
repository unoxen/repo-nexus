import * as path from 'node:path';
import type { MemberRepoStatus, PluginStatus } from '../contracts/types';
import { redactUrlCredentials, stripAnsi } from './sanitizeCliArg';

export interface ParsedStatusOutput {
  readonly manifestPath?: string;
  readonly localManifestExists: boolean;
  readonly reposDir?: string;
  readonly syncOutOfDate: boolean;
  readonly missingAiContext: boolean;
  readonly repos: readonly MemberRepoStatus[];
  readonly plugins: readonly PluginStatus[];
}

function unquoteYamlScalar(raw: string): string {
  const trimmed = raw.trim();
  if (trimmed.length >= 2) {
    const first = trimmed[0];
    const last = trimmed[trimmed.length - 1];
    if ((first === '"' && last === '"') || (first === "'" && last === "'")) {
      return trimmed.slice(1, -1);
    }
  }
  return trimmed;
}

function stripYamlInlineComment(line: string): string {
  let quote: '"' | "'" | undefined;
  for (let i = 0; i < line.length; i += 1) {
    const ch = line[i];
    if (quote) {
      if (quote === '"' && ch === '\\') {
        i += 1;
        continue;
      }
      if (ch === quote) {
        quote = undefined;
      }
    } else if (ch === '"' || ch === "'") {
      quote = ch;
    } else if (ch === '#' && (i === 0 || line[i - 1] === ' ' || line[i - 1] === '\t')) {
      return line.slice(0, i);
    }
  }
  return line;
}

function scanYamlRepoFields(yamlContent: string): ReadonlyMap<string, ReadonlyMap<string, string>> {
  const fields = new Map<string, Map<string, string>>();
  const lines = yamlContent.split(/\r?\n/);
  let inRepos = false;
  let currentRepo: string | undefined;
  let repoIndent = -1;

  for (const rawLine of lines) {
    const withoutComment = stripYamlInlineComment(rawLine);
    if (withoutComment.trim().length === 0) {
      continue;
    }

    const indent = rawLine.length - rawLine.trimStart().length;
    const trimmed = withoutComment.trim();

    if (indent === 0) {
      inRepos = /^repos\s*:/.test(trimmed);
      currentRepo = undefined;
      repoIndent = -1;
      continue;
    }

    if (!inRepos) {
      continue;
    }

    if (repoIndent === -1 || indent <= repoIndent) {
      const repoMatch = /^([A-Za-z0-9._-]+)\s*:/.exec(trimmed);
      if (repoMatch?.[1]) {
        currentRepo = repoMatch[1];
        repoIndent = indent;
        if (!fields.has(currentRepo)) {
          fields.set(currentRepo, new Map());
        }
      } else {
        currentRepo = undefined;
      }
      continue;
    }

    if (currentRepo && indent > repoIndent) {
      const propMatch = /^([A-Za-z0-9._-]+)\s*:\s*(.*)$/.exec(trimmed);
      if (propMatch?.[1]) {
        fields.get(currentRepo)?.set(propMatch[1], unquoteYamlScalar(propMatch[2] ?? ''));
      }
    }
  }

  return fields;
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

export function parseStatusOutput(
  raw: string,
  workspaceRoot: string,
  customRepoPaths?: ReadonlyMap<string, string>,
): ParsedStatusOutput {
  const lines = stripAnsi(raw).split(/\r?\n/);

  let section: 'none' | 'config' | 'ai' | 'plugins' | 'repos' = 'none';
  let manifestPath: string | undefined;
  let localManifestExists = false;
  let reposDir: string | undefined;
  let syncOutOfDate = false;
  let missingAiContext = false;
  const plugins: PluginStatus[] = [];
  const repos: MemberRepoStatus[] = [];

  const resolveRepoLocalPath = (name: string, resolvedReposDir: string): string => {
    const custom = customRepoPaths?.get(name);
    if (custom && custom.trim().length > 0) {
      return path.resolve(workspaceRoot, custom.trim());
    }
    return path.resolve(resolvedReposDir, name);
  };

  for (const rawLine of lines) {
    const line = rawLine.trimEnd();
    const trimmed = line.trim();

    if (/^Configuration\s*:/i.test(trimmed)) {
      section = 'config';
      continue;
    }
    if (/^Workspace AI Context\b/i.test(trimmed)) {
      section = 'ai';
      continue;
    }
    if (/^Active Plugins\s*:/i.test(trimmed)) {
      section = 'plugins';
      continue;
    }
    if (/^Member Repositories\s*:/i.test(trimmed)) {
      section = 'repos';
      continue;
    }
    if (trimmed.length === 0) {
      continue;
    }

    if (section === 'config') {
      const repoCfgMatch = /Repo Config:\s+(.+?)\s+\((loaded|missing)\)/i.exec(trimmed);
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

    if (section === 'ai') {
      if (trimmed.startsWith('✗') && /\bMISSING\b/i.test(trimmed)) {
        missingAiContext = true;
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
          ...(activeMatch[3] ? { description: redactUrlCredentials(activeMatch[3].trim()) } : {}),
        };
        plugins.push(plugin);
      }
      continue;
    }

    if (section === 'repos') {
      if (trimmed.startsWith('(No repositories')) {
        continue;
      }
      const resolvedReposDir = reposDir
        ? path.resolve(workspaceRoot, reposDir)
        : path.join(workspaceRoot, 'repos');

      const disabledMatch = /^○\s+(\S+)\s+\[disabled\](?:\s+-\s+(.+))?$/i.exec(trimmed);
      if (disabledMatch?.[1]) {
        const name = disabledMatch[1];
        const rawUrl = disabledMatch[2]?.trim();
        const url = rawUrl ? redactUrlCredentials(rawUrl) : undefined;
        repos.push({
          name,
          state: 'disabled',
          enabled: false,
          disabledLocally: false,
          cloned: false,
          dirty: false,
          readonly: false,
          localPath: resolveRepoLocalPath(name, resolvedReposDir),
          ...(url ? { url } : {}),
        });
        continue;
      }

      const missingMatch = /^✗\s+(\S+)\s+\[missing[^\]]*\](?:\s+-\s+(.+))?$/i.exec(trimmed);
      if (missingMatch?.[1]) {
        const name = missingMatch[1];
        const rawUrl = missingMatch[2]?.trim();
        const url = rawUrl ? redactUrlCredentials(rawUrl) : undefined;
        repos.push({
          name,
          state: 'uncloned',
          enabled: true,
          disabledLocally: false,
          cloned: false,
          dirty: false,
          readonly: false,
          localPath: resolveRepoLocalPath(name, resolvedReposDir),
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
        const rawUrl = clonedMatch[3]?.trim();
        const url = rawUrl ? redactUrlCredentials(rawUrl) : undefined;
        repos.push({
          name,
          state: 'cloned',
          enabled: true,
          disabledLocally: false,
          cloned: true,
          dirty: false,
          readonly: isReadonly,
          localPath: resolveRepoLocalPath(name, resolvedReposDir),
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
    missingAiContext,
    repos,
    plugins,
  };
}

export function parseLocalDisabledRepos(localYamlContent: string): ReadonlySet<string> {
  const disabled = new Set<string>();
  const fields = scanYamlRepoFields(localYamlContent);
  for (const [repoName, props] of fields) {
    const val = props.get('enabled');
    if (val !== undefined && ['false', 'no', '0', 'disabled', 'off', 'none'].includes(val.toLowerCase())) {
      disabled.add(repoName);
    }
  }
  return disabled;
}

export function parseRepoCustomPaths(yamlContent: string): Map<string, string> {
  const result = new Map<string, string>();
  const fields = scanYamlRepoFields(yamlContent);
  for (const [repoName, props] of fields) {
    const customPath = props.get('path');
    if (customPath !== undefined && customPath.trim().length > 0) {
      result.set(repoName, customPath.trim());
    }
  }
  return result;
}
