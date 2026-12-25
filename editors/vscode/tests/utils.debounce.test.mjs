import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';

const require = createRequire(import.meta.url);
const { createDebounced } = require('../.test-dist/utils/debounce.js');

describe('utils/debounce', () => {
  it('coalesces rapid calls and supports cancel/flush', async () => {
    const calls = [];
    const fn = createDebounced((val) => calls.push(val), 20);

    fn('a');
    fn('b');
    fn('c');
    assert.deepEqual(calls, []);

    await new Promise((r) => setTimeout(r, 40));
    assert.deepEqual(calls, ['c']);

    fn('d');
    fn.cancel();
    await new Promise((r) => setTimeout(r, 40));
    assert.deepEqual(calls, ['c']);

    fn('e');
    fn.flush();
    assert.deepEqual(calls, ['c', 'e']);
  });
});
