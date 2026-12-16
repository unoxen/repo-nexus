import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { chmodSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { createMockLogger, loadSrcModule } from './helpers/testHarness.mjs';

const { CliProcessGateway } = loadSrcModule('adapters/CliProcessGateway.ts');
const { DEFAULT_CONFIG } = loadSrcModule('config/ConfigService.ts');

function createStubConfigService(cliPath, execTimeoutSeconds = 30) {
  const cfg = Object.freeze({ ...DEFAULT_CONFIG, cliPath, execTimeoutSeconds });
  return {
    getConfig: () => cfg,
    reload: () => cfg,
    onDidChange: () => ({ dispose() {} }),
  };
}

describe('adapters/CliProcessGateway', () => {
  it('checks health cleanly for valid and missing executables', async () => {
    const dir = mkdtempSync(join(tmpdir(), 'rnex-gw-'));
    try {
      const stubPath = join(dir, 'fake-rnex.sh');
      writeFileSync(
        stubPath,
        '#!/bin/sh\nif [ "$1" = "--version" ]; then echo "rnex 0.10.20"; exit 0; fi\nprintf "ARG:%s\\n" "$@"\n',
        'utf8',
      );
      chmodSync(stubPath, 0o755);

      const gateway = new CliProcessGateway(createStubConfigService(stubPath), createMockLogger());
      const ok = await gateway.checkHealth(dir);
      assert.equal(ok.available, true);
      assert.equal(ok.version, '0.10.20');

      const missingGw = new CliProcessGateway(
        createStubConfigService(join(dir, 'does-not-exist')),
        createMockLogger(),
      );
      const missing = await missingGw.checkHealth(dir);
      assert.equal(missing.available, false);
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });

  it('passes shell metacharacters literally without shell interpolation (OWASP A03)', async () => {
    const dir = mkdtempSync(join(tmpdir(), 'rnex-a03-'));
    try {
      const stubPath = join(dir, 'echo-args.sh');
      writeFileSync(stubPath, '#!/bin/sh\nprintf "ARG:%s\\n" "$@"\n', 'utf8');
      chmodSync(stubPath, 0o755);

      const gateway = new CliProcessGateway(createStubConfigService(stubPath), createMockLogger());
      const payload = '$(echo INJECTED); echo PWNED';

      const buffered = await gateway.run(['exec', '--', payload], { cwd: dir });
      assert.equal(buffered.exitCode, 0);
      assert.match(buffered.stdout, /ARG:\$\(echo INJECTED\); echo PWNED/);
      assert.doesNotMatch(buffered.stdout, /^PWNED$/m);

      const chunks = [];
      const streamed = await gateway.runStreaming(['exec', '--', payload], {
        cwd: dir,
        onStdout: (c) => chunks.push(c),
      });
      assert.equal(streamed.exitCode, 0);
      assert.match(chunks.join(''), /ARG:\$\(echo INJECTED\); echo PWNED/);
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });

  it('cancels streaming execution via AbortSignal', async () => {
    const dir = mkdtempSync(join(tmpdir(), 'rnex-abort-'));
    try {
      const stubPath = join(dir, 'slow.sh');
      writeFileSync(stubPath, '#!/bin/sh\necho started\nexec sleep 10\n', 'utf8');
      chmodSync(stubPath, 0o755);

      const gateway = new CliProcessGateway(createStubConfigService(stubPath), createMockLogger());
      const controller = new AbortController();

      const result = await gateway.runStreaming([], {
        cwd: dir,
        signal: controller.signal,
        onStdout: () => controller.abort(),
      });
      assert.equal(result.cancelled, true);
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });

  it('detects clean vs dirty Git repositories via checkGitDirty', async () => {
    const dir = mkdtempSync(join(tmpdir(), 'rnex-git-'));
    try {
      execFileSync('git', ['init', '-q'], { cwd: dir });
      const gateway = new CliProcessGateway(createStubConfigService('rnex'), createMockLogger());

      assert.equal(await gateway.checkGitDirty(dir), false);
      writeFileSync(join(dir, 'untracked.txt'), 'dirty\n', 'utf8');
      assert.equal(await gateway.checkGitDirty(dir), true);
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });
});
