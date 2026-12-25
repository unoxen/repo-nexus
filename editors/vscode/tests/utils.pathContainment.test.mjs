import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';
import { mkdirSync, mkdtempSync, rmSync, symlinkSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

const require = createRequire(import.meta.url);
const { isPathInsideWorkspace } = require('../.test-dist/utils/pathContainment.js');

describe('utils/pathContainment', () => {
  it('enforces realpath containment and blocks traversal/symlinks escaping workspace', () => {
    const base = mkdtempSync(join(tmpdir(), 'rnex-path-'));
    try {
      const ws = join(base, 'ws');
      const outside = join(base, 'outside');
      mkdirSync(join(ws, 'repos', 'app'), { recursive: true });
      mkdirSync(outside, { recursive: true });
      writeFileSync(join(ws, 'rnex.yaml'), 'repos: {}\n', 'utf8');
      symlinkSync(outside, join(ws, 'repos', 'escaped'));

      assert.equal(isPathInsideWorkspace(join(ws, 'repos', 'app'), ws), true);
      assert.equal(isPathInsideWorkspace(ws, ws), false);
      assert.equal(isPathInsideWorkspace(join(ws, '..', 'outside'), ws), false);
      assert.equal(isPathInsideWorkspace(join(ws, 'repos', 'escaped'), ws), false);
      assert.equal(isPathInsideWorkspace(join(ws, 'missing.yaml'), ws), false);
      assert.equal(
        isPathInsideWorkspace(join(ws, '.local.rnex.yaml'), ws, { allowNonExistent: true }),
        true,
      );
      assert.equal(
        isPathInsideWorkspace('/virtual-ws/.local.rnex.yaml', '/virtual-ws', {
          allowNonExistent: true,
          allowVirtualRoot: true,
        }),
        true,
      );
    } finally {
      rmSync(base, { recursive: true, force: true });
    }
  });
});
