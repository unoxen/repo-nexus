#!/usr/bin/env node
/**
 * Zero-dependency JSON Schema Draft-07 validator for templates/rnex.example.yaml
 * against editors/vscode/schemas/rnex.schema.json.
 */
import { readFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = dirname(fileURLToPath(import.meta.url));
const repoRoot = resolve(__dirname, '..', '..', '..');
const schemaPath = resolve(repoRoot, 'editors', 'vscode', 'schemas', 'rnex.schema.json');
const examplePath = resolve(repoRoot, 'templates', 'rnex.example.yaml');

function stripInlineComment(raw) {
  let quote = null;
  for (let i = 0; i < raw.length; i += 1) {
    const ch = raw[i];
    if (quote) {
      if (quote === '"' && ch === '\\') {
        i += 1;
        continue;
      }
      if (ch === quote) quote = null;
    } else if (ch === '"' || ch === "'") {
      quote = ch;
    } else if (ch === '#' && (i === 0 || raw[i - 1] === ' ' || raw[i - 1] === '\t')) {
      return raw.slice(0, i);
    }
  }
  return raw;
}

function unquote(s) {
  const t = s.trim();
  if (t.length >= 2) {
    if ((t[0] === '"' && t[t.length - 1] === '"') || (t[0] === "'" && t[t.length - 1] === "'")) {
      return t.slice(1, -1);
    }
  }
  return t;
}

function parseScalar(raw) {
  const t = raw.trim();
  if (t === '' || t === 'null' || t === '~') return null;
  if (t === 'true') return true;
  if (t === 'false') return false;
  if (t === '[]') return [];
  if (t === '{}') return {};
  if (/^-?[0-9]+$/.test(t) && !/^"/.test(t) && !/^'/.test(t)) return Number(t);
  return unquote(t);
}

function parseYamlSubset(text) {
  const tokens = [];
  for (const line of text.split(/\r?\n/)) {
    const clean = stripInlineComment(line).replace(/\s+$/, '');
    if (!clean.trim()) continue;
    const indent = clean.length - clean.trimStart().length;
    tokens.push({ indent, text: clean.trim() });
  }

  let idx = 0;
  function parseNode(expectedIndent) {
    if (idx >= tokens.length) return {};
    if (tokens[idx].text.startsWith('- ')) {
      const arr = [];
      while (idx < tokens.length && tokens[idx].indent === expectedIndent && tokens[idx].text.startsWith('- ')) {
        const rest = tokens[idx].text.slice(2).trim();
        idx += 1;
        arr.push(parseScalar(rest));
      }
      return arr;
    }

    const obj = {};
    while (idx < tokens.length && tokens[idx].indent === expectedIndent) {
      const tok = tokens[idx];
      if (tok.text.startsWith('- ')) break;
      const m = /^("(?:[^"\\]|\\.)*"|'(?:[^'\\]|\\.)*'|[^:]+):\s*(.*)$/.exec(tok.text);
      if (!m) {
        throw new Error(`Unsupported YAML line near "${tok.text}"`);
      }
      const key = unquote(m[1]);
      const valRaw = m[2].trim();
      idx += 1;

      if (valRaw !== '') {
        obj[key] = parseScalar(valRaw);
      } else if (idx < tokens.length && tokens[idx].indent > expectedIndent) {
        obj[key] = parseNode(tokens[idx].indent);
      } else {
        obj[key] = null;
      }
    }
    return obj;
  }

  return parseNode(tokens[0]?.indent ?? 0);
}

function resolveRef(rootSchema, ref) {
  if (!ref.startsWith('#/')) {
    throw new Error(`External schema ref not supported: ${ref}`);
  }
  const parts = ref.slice(2).split('/');
  let cur = rootSchema;
  for (const part of parts) {
    cur = cur?.[part];
  }
  if (!cur) throw new Error(`Broken schema ref: ${ref}`);
  return cur;
}

function typeMatches(val, expected) {
  if (expected === 'null') return val === null;
  if (expected === 'boolean') return typeof val === 'boolean';
  if (expected === 'integer') return typeof val === 'number' && Number.isInteger(val);
  if (expected === 'number') return typeof val === 'number' && Number.isFinite(val);
  if (expected === 'string') return typeof val === 'string';
  if (expected === 'array') return Array.isArray(val);
  if (expected === 'object') return val !== null && typeof val === 'object' && !Array.isArray(val);
  return false;
}

function validateValue(val, nodeSchema, rootSchema, pathLabel, errors) {
  const schema = nodeSchema.$ref ? resolveRef(rootSchema, nodeSchema.$ref) : nodeSchema;

  if (schema.oneOf) {
    const anyValid = schema.oneOf.some((sub) => {
      const subErrs = [];
      validateValue(val, sub, rootSchema, pathLabel, subErrs);
      return subErrs.length === 0;
    });
    if (!anyValid) {
      errors.push(`${pathLabel}: failed all oneOf branches`);
    }
    return;
  }

  if (schema.type !== undefined) {
    const allowed = Array.isArray(schema.type) ? schema.type : [schema.type];
    if (!allowed.some((t) => typeMatches(val, t))) {
      errors.push(`${pathLabel}: expected type ${allowed.join('|')}, got ${val === null ? 'null' : typeof val}`);
      return;
    }
  }

  if (val === null) return;

  if (typeof val === 'string') {
    if (schema.minLength !== undefined && val.length < schema.minLength) {
      errors.push(`${pathLabel}: length ${val.length} < minLength ${schema.minLength}`);
    }
    if (schema.pattern !== undefined && !new RegExp(schema.pattern).test(val)) {
      errors.push(`${pathLabel}: value "${val}" does not match pattern ${schema.pattern}`);
    }
    if (schema.enum !== undefined && !schema.enum.includes(val)) {
      errors.push(`${pathLabel}: value "${val}" not in enum [${schema.enum.join(', ')}]`);
    }
  }

  if (typeof val === 'number') {
    if (schema.minimum !== undefined && val < schema.minimum) {
      errors.push(`${pathLabel}: ${val} < minimum ${schema.minimum}`);
    }
  }

  if (Array.isArray(val) && schema.items) {
    for (let i = 0; i < val.length; i += 1) {
      validateValue(val[i], schema.items, rootSchema, `${pathLabel}[${i}]`, errors);
    }
  }

  if (val && typeof val === 'object' && !Array.isArray(val)) {
    const propNamesPattern = schema.propertyNames?.pattern ? new RegExp(schema.propertyNames.pattern) : null;
    if (Array.isArray(schema.required)) {
      for (const req of schema.required) {
        if (!(req in val)) errors.push(`${pathLabel}: missing required key "${req}"`);
      }
    }
    for (const [k, v] of Object.entries(val)) {
      if (propNamesPattern && !propNamesPattern.test(k)) {
        errors.push(`${pathLabel}.${k}: key fails propertyNames pattern ${schema.propertyNames.pattern}`);
      }
      if (schema.properties && Object.prototype.hasOwnProperty.call(schema.properties, k)) {
        validateValue(v, schema.properties[k], rootSchema, `${pathLabel}.${k}`, errors);
      } else if (schema.additionalProperties === false) {
        errors.push(`${pathLabel}: unexpected property "${k}"`);
      } else if (schema.additionalProperties && typeof schema.additionalProperties === 'object') {
        validateValue(v, schema.additionalProperties, rootSchema, `${pathLabel}.${k}`, errors);
      }
    }
  }
}

const schema = JSON.parse(readFileSync(schemaPath, 'utf8'));
const exampleRaw = readFileSync(examplePath, 'utf8');
const exampleDoc = parseYamlSubset(exampleRaw);

const errors = [];
validateValue(exampleDoc, schema, schema, '$', errors);

if (errors.length > 0) {
  console.error('templates/rnex.example.yaml failed schema validation against rnex.schema.json:');
  for (const err of errors) {
    console.error(`  - ${err}`);
  }
  process.exit(1);
}

console.log('Validated templates/rnex.example.yaml against editors/vscode/schemas/rnex.schema.json cleanly.');
