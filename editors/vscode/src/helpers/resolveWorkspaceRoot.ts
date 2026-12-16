import * as path from 'node:path';
import type { IWorkspaceFs } from '../contracts/IWorkspaceFs';

export interface ResolvedWorkspaceRoot {
  readonly workspaceRoot: string;
  readonly manifestPath: string;
}

const MANIFEST_FILENAMES = ['rnex.yaml', '.rnex.yaml', '.local.rnex.yaml'] as const;

async function findManifestInDir(
  dirPath: string,
  fs: Pick<IWorkspaceFs, 'exists'>,
): Promise<string | undefined> {
  for (const filename of MANIFEST_FILENAMES) {
    const candidate = path.join(dirPath, filename);
    if (await fs.exists(candidate)) {
      return candidate;
    }
  }
  return undefined;
}

export async function resolveWorkspaceRoot(
  folderPaths: readonly string[],
  fs: Pick<IWorkspaceFs, 'exists'>,
): Promise<ResolvedWorkspaceRoot | undefined> {
  // Pass 1: Direct check across all open workspace folders (fast path for single-root and .code-workspace)
  for (const folder of folderPaths) {
    const manifestPath = await findManifestInDir(folder, fs);
    if (manifestPath) {
      return { workspaceRoot: folder, manifestPath };
    }
  }

  // Pass 2: Walk upwards from each open folder (handles opening a member repo folder directly)
  const visited = new Set<string>(folderPaths);
  for (const folder of folderPaths) {
    let current = path.dirname(folder);
    while (current.length > 0 && !visited.has(current)) {
      visited.add(current);
      const manifestPath = await findManifestInDir(current, fs);
      if (manifestPath) {
        return { workspaceRoot: current, manifestPath };
      }
      const parent = path.dirname(current);
      if (parent === current) {
        break;
      }
      current = parent;
    }
  }

  return undefined;
}
