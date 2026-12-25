import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';

const require = createRequire(import.meta.url);
const { resolveWorkspaceRoot } = require('../.test-dist/helpers/resolveWorkspaceRoot.js');

describe('helpers/resolveWorkspaceRoot', () => {
  it('resolves workspace root directly, via ancestor walk, and ignores local-only manifests', async () => {
    const files = new Set(['/projects/nexus/rnex.yaml']);
    const fakeFs = { exists: async (p) => files.has(p) };

    assert.deepEqual(await resolveWorkspaceRoot(['/projects/nexus'], fakeFs), {
      workspaceRoot: '/projects/nexus',
      manifestPath: '/projects/nexus/rnex.yaml',
    });
    assert.deepEqual(await resolveWorkspaceRoot(['/projects/nexus/repos/backend'], fakeFs), {
      workspaceRoot: '/projects/nexus',
      manifestPath: '/projects/nexus/rnex.yaml',
    });
    assert.equal(await resolveWorkspaceRoot(['/tmp/unrelated'], fakeFs), undefined);
    assert.equal(
      await resolveWorkspaceRoot(['/tmp/local-only'], {
        exists: async (p) => p === '/tmp/local-only/.local.rnex.yaml',
      }),
      undefined,
    );
  });
});
