import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';

const require = createRequire(import.meta.url);
const Module = require('node:module');
const origLoad = Module._load;
Module._load = (req, p, m) => (req === 'vscode' ? {} : origLoad(req, p, m));
const { ConfigService, parseAndValidateConfig, DEFAULT_CONFIG } = require('../.test-dist/config/ConfigService.js');
Module._load = origLoad;

describe('config/ConfigService', () => {
  it('returns frozen defaults when raw settings are omitted', () => {
    const cfg = parseAndValidateConfig({});
    assert.deepEqual(cfg, DEFAULT_CONFIG);
    assert.equal(Object.isFrozen(cfg), true);
  });

  it('validates custom settings and rejects invalid values fail-fast', () => {
    const valid = parseAndValidateConfig({
      cliPath: '/opt/bin/rnex',
      'status.enabled': false,
      'status.pollIntervalSeconds': 0,
      'status.showCounts': false,
      'exec.timeoutSeconds': 300,
      'exec.revealOutputOnRun': 'always',
      'workspace.autoSyncOnManifestSave': true,
      'logging.level': 'debug',
    });
    assert.equal(valid.cliPath, '/opt/bin/rnex');
    assert.equal(valid.pollIntervalSeconds, 0);
    assert.equal(valid.execTimeoutSeconds, 300);
    assert.equal(valid.revealOutputOnRun, 'always');
    assert.equal(valid.autoSyncOnManifestSave, true);
    assert.equal(valid.loggingLevel, 'debug');

    assert.throws(() => parseAndValidateConfig({ cliPath: 'rnex; echo pwn' }), /shell metacharacters/);
    assert.throws(() => parseAndValidateConfig({ 'status.pollIntervalSeconds': -5 }), /integer between 0 and 3600/);
    assert.throws(() => parseAndValidateConfig({ 'exec.timeoutSeconds': 2 }), /integer between 5 and 3600/);
    assert.throws(() => parseAndValidateConfig({ 'exec.revealOutputOnRun': 'sometimes' }), /must be one of/);
    assert.throws(() => parseAndValidateConfig({ 'logging.level': 'trace' }), /must be one of/);
  });

  it('reloads live configuration changes and notifies subscribers', () => {
    let raw = { 'logging.level': 'info' };
    let triggerChange;
    const service = new ConfigService({
      readRaw: () => raw,
      onDidChange: (listener) => {
        triggerChange = listener;
        return { dispose() {} };
      },
    });
    const seen = [];
    service.onDidChange((cfg) => seen.push(cfg.loggingLevel));

    raw = { 'logging.level': 'debug' };
    triggerChange();
    assert.equal(service.getConfig().loggingLevel, 'debug');
    assert.deepEqual(seen, ['debug']);

    triggerChange();
    assert.deepEqual(seen, ['debug']);
    service.dispose();
  });

  it('invokes validation error handler without crashing on invalid live update', () => {
    let raw = { cliPath: 'rnex' };
    let triggerChange;
    const errors = [];
    const service = new ConfigService(
      {
        readRaw: () => raw,
        onDidChange: (listener) => {
          triggerChange = listener;
          return { dispose() {} };
        },
      },
      (err) => errors.push(err),
    );
    raw = { cliPath: '../bad/rnex' };
    triggerChange();
    assert.equal(errors.length, 1);
    assert.equal(service.getConfig().cliPath, 'rnex');
    service.dispose();
  });
});
