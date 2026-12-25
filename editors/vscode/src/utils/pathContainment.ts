import * as fs from 'node:fs';
import * as path from 'node:path';

export interface PathContainmentOptions {
  readonly allowNonExistent?: boolean;
  readonly allowVirtualRoot?: boolean;
}

/**
 * Verifies that `targetPath` lies strictly inside `workspaceRoot` (blocking `..`
 * traversal, equal root path, and symlinks resolving outside the real root).
 */
export function isPathInsideWorkspace(
  targetPath: string,
  workspaceRoot: string,
  options: PathContainmentOptions = {},
): boolean {
  const { allowNonExistent = false, allowVirtualRoot = false } = options;
  const resolvedRoot = path.resolve(workspaceRoot);
  const resolvedTarget = path.resolve(targetPath);
  const rel = path.relative(resolvedRoot, resolvedTarget);
  if (rel.length === 0 || rel.startsWith('..') || path.isAbsolute(rel)) {
    return false;
  }

  try {
    const realRoot = fs.realpathSync(resolvedRoot);
    const targetToCheck = fs.existsSync(resolvedTarget)
      ? fs.realpathSync(resolvedTarget)
      : allowNonExistent
        ? path.join(fs.realpathSync(path.dirname(resolvedTarget)), path.basename(resolvedTarget))
        : '';
    if (!targetToCheck) {
      return false;
    }
    const realRel = path.relative(realRoot, targetToCheck);
    return realRel.length > 0 && !realRel.startsWith('..') && !path.isAbsolute(realRel);
  } catch {
    return allowVirtualRoot && !fs.existsSync(resolvedRoot);
  }
}
