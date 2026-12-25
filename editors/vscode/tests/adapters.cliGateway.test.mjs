import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { chmodSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

const require = createRequire(import.meta.url);
const { CliProcessGateway } = require('../.test-dist/adapters/CliProcessGateway.js');

const NOOP_LOGGER = { debug() {}, info() {}, warn() {}, error() {}, appendRaw() {}, show() {}, setLevel() {} };

function createStubConfigService(cliPath, execTimeoutSeconds = 30) {
  const cfg = Object.freeze({
    cliPath,
    statusEnabled: true,
    pollIntervalSeconds: 60,
    showCounts: true,
    execTimeoutSeconds,
    revealOutputOnRun: 'onError',
    autoSyncOnManifestSave: false,
    loggingLevel: 'info',
  });
  return { getConfig: () => cfg, reload: () => cfg, onDidChange: () => ({ dispose() {} }) };
}

describe('adapters/CliProcessGateway', () => {
  it('checks health cleanly for valid and missing executables', async () => {
    const dir = mkdtempSync(join(tmpdir(), 'rnex-gw-'));
    try {
      const stubPath = join(dir, 'fake-rnex.sh');
      writeFileSync(stubPath, '#!/bin/sh\nif [ "$1" = "--version" ]; then echo "rnex 0.10.20"; exit 0; fi\n', 'utf8');
      chmodSync(stubPath, 0o755);

      const gw = new CliProcessGateway(createStubConfigService(stubPath), NOOP_LOGGER);
      const ok = await gw.checkHealth(dir);
      assert.equal(ok.available, true);
      assert.equal(ok.version, '0.10.20');

      const missingGw = new CliProcessGateway(createStubConfigService(join(dir, 'does-not-exist')), NOOP_LOGGER);
      assert.equal((await missingGw.checkHealth(dir)).available, false);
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

      const gw = new CliProcessGateway(createStubConfigService(stubPath), NOOP_LOGGER);
      const payload = '$(echo INJECTED); echo PWNED';

      const buffered = await gw.run(['exec', '--', payload], { cwd: dir });
      assert.equal(buffered.exitCode, 0);
      assert.match(buffered.stdout, /ARG:\$\(echo INJECTED\); echo PWNED/);
      assert.doesNotMatch(buffered.stdout, /^PWNED$/m);

      const chunks = [];
      const streamed = await gw.runStreaming(['exec', '--', payload], { cwd: dir, onStdout: (c) => chunks.push(c) });
      assert.equal(streamed.exitCode, 0);
      assert.match(chunks.join(''), /ARG:\$\(echo INJECTED\); echo PWNED/);
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });

  it('cancels process trees via fast process-group SIGTERM -> SIGKILL without orphans', async () => {
    const dir = mkdtempSync(join(tmpdir(), 'rnex-abort-'));
    try {
      const pidFile = join(dir, 'pids.txt');
      const stubPath = join(dir, 'slow-tree.sh');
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

      const gw = new CliProcessGateway(createStubConfigService(stubPath), NOOP_LOGGER, () => true, { sigkillGraceMs: 50 });
      const controller = new AbortController();
      const res = await gw.runStreaming([], { cwd: dir, signal: controller.signal, onStdout: () => controller.abort() });
      assert.equal(res.cancelled, true);

      const pids = readFileSync(pidFile, 'utf8').trim().split(/\s+/).map(Number);
      await new Promise((r) => setTimeout(r, 60));
      for (const pid of pids) {
        assert.throws(() => process.kill(pid, 0), { code: 'ESRCH' });
      }
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });

  it('caps retained streaming stdout while still streaming full output live', async () => {
    const dir = mkdtempSync(join(tmpdir(), 'rnex-cap-'));
    try {
      const stubPath = join(dir, 'loud.sh');
      writeFileSync(
        stubPath,
        '#!/bin/sh\ni=0\nline="0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"\nwhile [ "$i" -lt 5000 ]; do printf "%s\\n" "$line"; i=$((i + 1)); done\n',
        'utf8',
      );
      chmodSync(stubPath, 0o755);

      const gw = new CliProcessGateway(createStubConfigService(stubPath), NOOP_LOGGER);
      let liveBytes = 0;
      const res = await gw.runStreaming([], { cwd: dir, onStdout: (c) => { liveBytes += c.length; } });
      assert.equal(res.exitCode, 0);
      assert.ok(liveBytes > 300 * 1024);
      assert.match(res.stdout, /output truncated to last 256 KiB/);
      assert.ok(res.stdout.length < 270 * 1024);
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });

  it('blocks checkHealth, run, runStreaming, and checkGitDirty when workspace is untrusted', async () => {
    const dir = mkdtempSync(join(tmpdir(), 'rnex-untrust-'));
    try {
      const gw = new CliProcessGateway(createStubConfigService('rnex'), NOOP_LOGGER, () => false);
      const isUntrusted = (err) => err?.code === 'RNEX_WORKSPACE_UNTRUSTED';
      await assert.rejects(() => gw.checkHealth(dir), isUntrusted);
      await assert.rejects(() => gw.run(['status'], { cwd: dir }), isUntrusted);
      await assert.rejects(() => gw.runStreaming(['sync'], { cwd: dir }), isUntrusted);
      await assert.rejects(() => gw.checkGitDirty(dir), isUntrusted);
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });

  it('detects clean vs dirty Git repositories via checkGitDirty', async () => {
    const dir = mkdtempSync(join(tmpdir(), 'rnex-git-'));
    try {
      execFileSync('git', ['init', '-q'], { cwd: dir });
      const gw = new CliProcessGateway(createStubConfigService('rnex'), NOOP_LOGGER);
      assert.equal(await gw.checkGitDirty(dir), false);
      writeFileSync(join(dir, 'untracked.txt'), 'dirty\n', 'utf8');
      assert.equal(await gw.checkGitDirty(dir), true);
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });
});
