import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';

const require = createRequire(import.meta.url);
const { OutputLogger } = require('../.test-dist/adapters/OutputLogger.js');

describe('adapters/OutputLogger', () => {
  it('filters messages by log level, redacts secrets, and forwards appendRaw/show/dispose', () => {
    const lines = [];
    let shown = 0;
    let disposed = false;
    const channel = {
      append: (c) => lines.push(c),
      appendLine: (l) => lines.push(l),
      show: () => { shown += 1; },
      dispose: () => { disposed = true; },
    };

    const logger = new OutputLogger(channel, 'warn');
    logger.info('skip info');
    logger.debug('skip debug');
    logger.warn('Cloning https://alice:secret@example.com/r.git');
    assert.equal(lines.length, 1);
    assert.doesNotMatch(lines[0], /secret/);
    assert.match(lines[0], /\[WARN\]/);

    logger.setLevel('debug');
    logger.debug('now visible');
    assert.equal(lines.length, 2);

    logger.appendRaw('Bearer tok12345');
    assert.match(lines[2], /Bearer \[REDACTED\]/);
    logger.show(false);
    assert.equal(shown, 1);
    logger.dispose();
    assert.equal(disposed, true);
  });
});
