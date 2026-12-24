import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { chmodSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { createMockLogger, EXTENSION_ROOT, loadSrcModule } from './helpers/testHarness.mjs';

const mockVscode = {};
const { CliProcessGateway } = loadSrcModule('adapters/CliProcessGateway.ts', mockVscode);
const { DEFAULT_CONFIG } = loadSrcModule('config/ConfigService.ts', mockVscode);
const { WorkspaceUntrustedError } = loadSrcModule('contracts/types.ts', mockVscode);
const { parseStatusOutput } = loadSrcModule('utils/parseStatusOutput.ts', mockVscode);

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

  it('cancels process trees via process-group SIGTERM -> SIGKILL without orphans', async () => {
    const dir = mkdtempSync(join(tmpdir(), 'rnex-abort-'));
    try {
      const pidFile = join(dir, 'pids.txt');
      const stubPath = join(dir, 'slow-tree.sh');
      // Spawn a grandchild ignoring SIGTERM so escalation to process-group SIGKILL is exercised
      writeFileSync(
        stubPath,
        `#!/bin/sh
trap '' TERM
(
  trap '' TERM
  sleep 30
) &
child_pid=$!
printf '%s %s\\n' "$$" "$child_pid" > "${pidFile}"
echo started
wait
`,
        'utf8',
      );
      chmodSync(stubPath, 0o755);

      const gateway = new CliProcessGateway(createStubConfigService(stubPath), createMockLogger());
      const controller = new AbortController();

      const result = await gateway.runStreaming([], {
        cwd: dir,
        signal: controller.signal,
        onStdout: () => controller.abort(),
      });
      assert.equal(result.cancelled, true);

      const [parentPid, childPid] = readFileSync(pidFile, 'utf8')
        .trim()
        .split(/\s+/)
        .map((n) => Number(n));
      await new Promise((r) => setTimeout(r, 100));
      for (const pid of [parentPid, childPid]) {
        assert.throws(() => process.kill(pid, 0), { code: 'ESRCH' });
      }
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });

  it('caps retained streaming stdout/stderr buffers while still streaming all chunks live', async () => {
    const dir = mkdtempSync(join(tmpdir(), 'rnex-cap-'));
    try {
      const stubPath = join(dir, 'loud.sh');
      writeFileSync(
        stubPath,
        '#!/bin/sh\ni=0\nline="0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"\nwhile [ "$i" -lt 5000 ]; do printf "%s\\n" "$line"; i=$((i + 1)); done\n',
        'utf8',
      );
      chmodSync(stubPath, 0o755);

      const gateway = new CliProcessGateway(createStubConfigService(stubPath), createMockLogger());
      let liveBytes = 0;
      const res = await gateway.runStreaming([], {
        cwd: dir,
        onStdout: (chunk) => {
          liveBytes += chunk.length;
        },
      });
      assert.equal(res.exitCode, 0);
      assert.ok(liveBytes > 300 * 1024, 'Live onStdout must receive full un-truncated stream');
      assert.match(res.stdout, /output truncated to last 256 KiB/);
      assert.ok(res.stdout.length < 270 * 1024, 'Retained stdout buffer must stay bounded');
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });

  it('blocks execution when workspace is untrusted', async () => {
    const dir = mkdtempSync(join(tmpdir(), 'rnex-untrust-'));
    try {
      const gateway = new CliProcessGateway(
        createStubConfigService('rnex'),
        createMockLogger(),
        () => false,
      );
      await assert.rejects(() => gateway.checkHealth(dir), WorkspaceUntrustedError);
      await assert.rejects(() => gateway.run(['status'], { cwd: dir }), WorkspaceUntrustedError);
      await assert.rejects(
        () => gateway.runStreaming(['sync'], { cwd: dir }),
        WorkspaceUntrustedError,
      );
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });

  it('integrates with real ./rnex status and parseStatusOutput on a real workspace', async () => {
    const repoRoot = resolve(EXTENSION_ROOT, '..', '..');
    const rnexBin = join(repoRoot, 'rnex');
    const ws = mkdtempSync(join(tmpdir(), 'rnex-real-int-'));
    try {
      const gateway = new CliProcessGateway(createStubConfigService(rnexBin), createMockLogger());
      const health = await gateway.checkHealth(ws);
      assert.equal(health.available, true);

      const initRes = await gateway.run(['init', '-y'], { cwd: ws });
      assert.equal(initRes.exitCode, 0);
      writeFileSync(
        join(ws, 'rnex.yaml'),
        'reposDir: repos\nrepos:\n  api:\n    url: https://token123@example.invalid/org/api.git\n    enabled: true\nplugins:\n',
        'utf8',
      );
      const statusRes = await gateway.run(['status'], { cwd: ws });
      assert.equal(statusRes.exitCode, 0);

      const parsed = parseStatusOutput(statusRes.stdout, ws);
      assert.equal(parsed.repos.length, 1);
      assert.equal(parsed.repos[0].name, 'api');
      assert.equal(parsed.repos[0].state, 'uncloned');
      assert.doesNotMatch(parsed.repos[0].url ?? '', /token123/);
    } finally {
      rmSync(ws, { recursive: true, force: true });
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
