import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';

const require = createRequire(import.meta.url);
const {
  formatStatusBarPresentation,
  formatRepoDescription,
  getRepoContextValue,
} = require('../.test-dist/helpers/formatStatusBadge.js');

const DEFAULT_CONFIG = Object.freeze({
  cliPath: 'rnex',
  statusEnabled: true,
  pollIntervalSeconds: 60,
  showCounts: true,
  execTimeoutSeconds: 120,
  revealOutputOnRun: 'onError',
  autoSyncOnManifestSave: false,
  loggingLevel: 'info',
});

describe('helpers/formatStatusBadge', () => {
  it('formats all 6 status bar states and attention reasons including missingAiContext', () => {
    const base = {
      localManifestExists: false,
      syncOutOfDate: false,
      repos: [],
      plugins: [],
      contextFiles: [],
      counts: { total: 4, active: 4, cloned: 4, uncloned: 0, disabled: 0, dirty: 0 },
      updatedAt: 0,
    };

    assert.equal(formatStatusBarPresentation({ ...base, state: 'no-workspace' }, DEFAULT_CONFIG).visible, false);
    assert.equal(formatStatusBarPresentation({ ...base, state: 'cli-missing' }, DEFAULT_CONFIG).text, '$(warning) rnex: CLI missing');
    assert.equal(formatStatusBarPresentation({ ...base, state: 'refreshing' }, DEFAULT_CONFIG).text, '$(sync~spin) rnex: syncing...');
    assert.equal(formatStatusBarPresentation({ ...base, state: 'healthy' }, DEFAULT_CONFIG).text, '$(repo) rnex: 4/4 synced');
    assert.equal(
      formatStatusBarPresentation({ ...base, state: 'attention', missingAiContext: true }, DEFAULT_CONFIG).text,
      '$(repo-force-push) rnex: 4/4 (missing AI context)',
    );
    assert.equal(
      formatStatusBarPresentation(
        {
          ...base,
          state: 'attention',
          plugins: [{ name: 'missing-p', enabled: true, disabledLocally: false, missing: true }],
        },
        DEFAULT_CONFIG,
      ).text,
      '$(repo-force-push) rnex: 4/4 (missing plugin)',
    );
    assert.equal(
      formatStatusBarPresentation(
        { ...base, state: 'attention', counts: { total: 4, active: 4, cloned: 3, uncloned: 1, disabled: 0, dirty: 1 } },
        DEFAULT_CONFIG,
      ).text,
      '$(repo-force-push) rnex: 3/4 (1 uncloned, 1 dirty)',
    );
    assert.equal(formatStatusBarPresentation({ ...base, state: 'error', errorMessage: 'boom' }, DEFAULT_CONFIG).text, '$(error) rnex: error');
  });

  it('formats repo descriptions and context values', () => {
    const dirtyRepo = {
      name: 'api', state: 'dirty', enabled: true, disabledLocally: false, cloned: true, dirty: true, readonly: true, branch: 'main',
    };
    assert.equal(formatRepoDescription(dirtyRepo), 'dirty · main · readonly');
    assert.equal(getRepoContextValue(dirtyRepo), 'rnexRepo.dirty');

    const localDisabled = {
      name: 'legacy', state: 'disabled', enabled: false, disabledLocally: true, cloned: false, dirty: false, readonly: false,
    };
    assert.equal(formatRepoDescription(localDisabled), 'disabled (local)');
    assert.equal(getRepoContextValue(localDisabled), 'rnexRepo.disabled');
  });
});
