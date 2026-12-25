import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';

const require = createRequire(import.meta.url);
const {
  validateCliPath,
  validateRepoName,
  validateGitUrl,
  validateBranchName,
  validateCliArgs,
  stripAnsi,
  sanitizeForLog,
  redactUrlCredentials,
} = require('../.test-dist/utils/sanitizeCliArg.js');

describe('utils/sanitizeCliArg', () => {
  it('validates cliPath and rejects traversal and shell metacharacters', () => {
    assert.equal(validateCliPath('rnex'), 'rnex');
    assert.equal(validateCliPath(' /usr/local/bin/rnex '), '/usr/local/bin/rnex');
    assert.throws(() => validateCliPath(''), /must not be empty/);
    assert.throws(() => validateCliPath('rnex; rm -rf /'), /shell metacharacters/);
    assert.throws(() => validateCliPath('rnex | cat'), /shell metacharacters/);
    assert.throws(() => validateCliPath('$(whoami)'), /shell metacharacters/);
    assert.throws(() => validateCliPath('../bin/rnex'), /traversal/);
    assert.throws(() => validateCliPath('./rnex'), /relative paths with separators/);
    assert.throws(() => validateCliPath('bin/rnex'), /relative paths with separators/);
    assert.throws(() => validateCliPath('rnex\x00evil'), /control characters/);
  });

  it('validates repo names, Git URLs, branch names, and CLI args', () => {
    assert.equal(validateRepoName('backend-api'), 'backend-api');
    assert.equal(validateRepoName('service_v2.0'), 'service_v2.0');
    assert.throws(() => validateRepoName(''), /must not be empty/);
    assert.throws(() => validateRepoName('-leading-dash'), /Invalid repository name/);
    assert.throws(() => validateRepoName('../escape'), /Invalid repository name/);
    assert.throws(() => validateRepoName('a/b'), /Invalid repository name/);

    assert.equal(validateGitUrl('git@github.com:org/repo.git'), 'git@github.com:org/repo.git');
    assert.equal(validateGitUrl('https://github.com/org/repo.git'), 'https://github.com/org/repo.git');
    assert.equal(validateGitUrl('/tmp/local-repo'), '/tmp/local-repo');
    assert.throws(() => validateGitUrl('--upload-pack=evil'), /must not start with "-"/);
    assert.throws(() => validateGitUrl('https://github.com/org/repo extra'), /whitespace/);
    assert.throws(() => validateGitUrl('../escape/repo'), /traversal/);

    assert.equal(validateBranchName('feature/vscode-ext'), 'feature/vscode-ext');
    assert.throws(() => validateBranchName('-bad'), /Invalid Git branch/);
    assert.throws(() => validateBranchName('a..b'), /Invalid Git branch/);

    assert.deepEqual(validateCliArgs(['status']), ['status']);
    assert.throws(() => validateCliArgs(['ok', 'bad\0arg']), /null bytes/);
  });

  it('strips ANSI and redacts secrets from logs', () => {
    assert.equal(stripAnsi('\x1b[0;32m[✓]\x1b[0m OK'), '[✓] OK');
    const safe = sanitizeForLog(
      'Cloning https://alice:s3cr3t@github.com/org/repo.git with Bearer eyJabc.def GITHUB_TOKEN=ghp_12345',
    );
    assert.doesNotMatch(safe, /s3cr3t/);
    assert.doesNotMatch(safe, /eyJabc/);
    assert.doesNotMatch(safe, /ghp_12345/);
    assert.match(safe, /https:\/\/\*\*\*@github\.com/);
    assert.match(safe, /Bearer \[REDACTED\]/);
    assert.match(safe, /GITHUB_TOKEN=\[REDACTED\]/);
    assert.equal(
      redactUrlCredentials('https://alice:secret@github.com/org/repo.git'),
      'https://***@github.com/org/repo.git',
    );
  });
});
