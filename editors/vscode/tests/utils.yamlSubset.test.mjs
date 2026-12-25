import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';

const require = createRequire(import.meta.url);
const {
  stripYamlInlineComment,
  unquoteYamlScalar,
  parseYamlScalar,
  parseYamlSubset,
  scanYamlRepoFields,
} = require('../.test-dist/utils/yamlSubset.js');

describe('utils/yamlSubset', () => {
  it('strips inline comments outside quotes and unquotes scalars', () => {
    assert.equal(stripYamlInlineComment('name: "a#b" # comment').trim(), 'name: "a#b"');
    assert.equal(stripYamlInlineComment("val: 'x # y' # tail").trim(), "val: 'x # y'");
    assert.equal(unquoteYamlScalar('  "hello"  '), 'hello');
    assert.equal(parseYamlScalar('true'), true);
    assert.equal(parseYamlScalar('42'), 42);
    assert.deepEqual(parseYamlScalar('[]'), []);
  });

  it('parses nested mappings/lists and scans repos fields', () => {
    const doc = parseYamlSubset('reposDir: repos\nplugins:\n  - vscode\nrepos:\n  api:\n    enabled: false\n    path: svc/api\n');
    assert.equal(doc.reposDir, 'repos');
    assert.deepEqual(doc.plugins, ['vscode']);
    assert.equal(doc.repos.api.enabled, false);

    const fields = scanYamlRepoFields('repos:\n  api:\n    path: "svc/api"\n    enabled: false\nplugins:\n  claude:\n    enabled: false\n');
    assert.equal(fields.get('api')?.get('path'), 'svc/api');
    assert.equal(fields.get('api')?.get('enabled'), 'false');
    assert.equal(fields.has('claude'), false);
  });
});
