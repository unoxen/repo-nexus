import * as path from 'node:path';
import { ConfigValidationError, InputValidationError } from '../contracts/types';

// eslint-disable-next-line no-control-regex
const CONTROL_CHAR_RE = /[\x00-\x1f\x7f]/;
const CLI_PATH_FORBIDDEN_RE = /[;&|`$<>!{}[\]()\r\n]/;
const PATH_TRAVERSAL_RE = /(^|[\\/])\.\.([\\/]|$)/;
const SAFE_REPO_NAME_RE = /^[A-Za-z0-9._-]+$/;
const SAFE_BRANCH_FORBIDDEN_RE = /[\s\\~^:?*[\]]|\.\.|@\{|\/\//;
// eslint-disable-next-line no-control-regex
const ANSI_ESCAPE_RE = /\x1b(?:\[[0-9;?]*[ -/]*[@-~]|\][^\x07\x1b]*(?:\x07|\x1b\\))/g;
const URL_CREDENTIALS_RE = /([a-zA-Z][a-zA-Z0-9+.-]*:\/\/)([^@\s/]+)@/g;

export function redactUrlCredentials(text: string): string {
  return text.replace(URL_CREDENTIALS_RE, '$1***@');
}

export function validateCliPath(rawPath: string): string {
  const trimmed = rawPath.trim();
  if (trimmed.length === 0) {
    throw new ConfigValidationError('rnex.cliPath', 'CLI path must not be empty.');
  }
  if (CONTROL_CHAR_RE.test(trimmed)) {
    throw new ConfigValidationError('rnex.cliPath', 'CLI path contains invalid control characters.');
  }
  if (CLI_PATH_FORBIDDEN_RE.test(trimmed)) {
    throw new ConfigValidationError(
      'rnex.cliPath',
      'CLI path contains disallowed shell metacharacters.',
    );
  }
  if (PATH_TRAVERSAL_RE.test(trimmed)) {
    throw new ConfigValidationError(
      'rnex.cliPath',
      'CLI path must not contain parent directory traversal ("..").',
    );
  }
  if (/[\\/]/.test(trimmed) && !path.isAbsolute(trimmed)) {
    throw new ConfigValidationError(
      'rnex.cliPath',
      'CLI path must be a bare executable name (e.g., "rnex") or an absolute path; relative paths with separators are disallowed.',
    );
  }
  return trimmed;
}

export function validateRepoName(rawName: string): string {
  const trimmed = rawName.trim();
  if (trimmed.length === 0) {
    throw new InputValidationError('name', 'Repository name must not be empty.');
  }
  if (
    trimmed.startsWith('-') ||
    trimmed === '.' ||
    trimmed === '..' ||
    trimmed.includes('..') ||
    !SAFE_REPO_NAME_RE.test(trimmed)
  ) {
    throw new InputValidationError(
      'name',
      `Invalid repository name "${trimmed}". Use only letters, numbers, ".", "_", and "-" without leading "-" or "..".`,
    );
  }
  return trimmed;
}

export function validateGitUrl(rawUrl: string): string {
  const trimmed = rawUrl.trim();
  if (trimmed.length === 0) {
    throw new InputValidationError('url', 'Repository URL must not be empty.');
  }
  if (CONTROL_CHAR_RE.test(trimmed) || /\s/.test(trimmed)) {
    throw new InputValidationError(
      'url',
      'Repository URL must not contain whitespace or control characters.',
    );
  }
  if (trimmed.startsWith('-')) {
    throw new InputValidationError(
      'url',
      'Repository URL must not start with "-" (prevents option injection).',
    );
  }

  const hasScheme = /^(https?|ssh|git|file):\/\/.+/.test(trimmed);
  const isScpStyle = /^[A-Za-z0-9._-]+@[A-Za-z0-9._-]+:.+/.test(trimmed);
  if (!hasScheme && !isScpStyle) {
    if (PATH_TRAVERSAL_RE.test(trimmed)) {
      throw new InputValidationError(
        'url',
        'Local repository path must not contain ".." traversal segments.',
      );
    }
    if (!trimmed.startsWith('/') && !trimmed.startsWith('./')) {
      throw new InputValidationError(
        'url',
        'Enter a valid Git URL (https://, ssh://, git@host:org/repo.git) or local path.',
      );
    }
  }
  return trimmed;
}

export function validateBranchName(rawBranch: string): string {
  const trimmed = rawBranch.trim();
  if (trimmed.length === 0) {
    throw new InputValidationError('branch', 'Branch name must not be empty.');
  }
  if (
    CONTROL_CHAR_RE.test(trimmed) ||
    trimmed.startsWith('-') ||
    trimmed.startsWith('/') ||
    trimmed.endsWith('/') ||
    trimmed.endsWith('.') ||
    trimmed.endsWith('.lock') ||
    SAFE_BRANCH_FORBIDDEN_RE.test(trimmed)
  ) {
    throw new InputValidationError('branch', `Invalid Git branch name "${trimmed}".`);
  }
  return trimmed;
}

export function validateCliArgs(args: readonly string[]): readonly string[] {
  for (const arg of args) {
    if (arg.includes('\0')) {
      throw new InputValidationError('args', 'CLI arguments must not contain null bytes.');
    }
  }
  return args;
}

export function stripAnsi(text: string): string {
  return text.replace(ANSI_ESCAPE_RE, '');
}

export function sanitizeForLog(text: string): string {
  let sanitized = redactUrlCredentials(stripAnsi(text));
  // Redact Bearer tokens
  sanitized = sanitized.replace(/(Bearer\s+)[A-Za-z0-9._~+/-]+=*/gi, '$1[REDACTED]');
  // Redact common secret env/key assignments
  sanitized = sanitized.replace(
    /\b([A-Z0-9_]*(?:TOKEN|PAT|SECRET|PASSWORD|API_KEY)[A-Z0-9_]*)=([^\s'"]+|'[^']*'|"[^"]*")/gi,
    '$1=[REDACTED]',
  );
  return sanitized;
}
