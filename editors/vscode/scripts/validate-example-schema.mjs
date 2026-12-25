#!/usr/bin/env node
/**
 * Zero-dependency JSON Schema Draft-07 validator for templates/rnex.example.yaml
 * against editors/vscode/schemas/rnex.schema.json.
 */
import { readFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { parseYamlSubset } from '../src/utils/yamlSubset.ts';

const __dirname = dirname(fileURLToPath(import.meta.url));
const repoRoot = resolve(__dirname, '..', '..', '..');
const schemaPath = resolve(repoRoot, 'editors', 'vscode', 'schemas', 'rnex.schema.json');
const examplePath = resolve(repoRoot, 'templates', 'rnex.example.yaml');

function resolveRef(rootSchema, ref) {
  if (!ref.startsWith('#/')) {
    throw new Error(`External schema ref not supported: ${ref}`);
  }
  let cur = rootSchema;
  for (const part of ref.slice(2).split('/')) {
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
    if (!anyValid) errors.push(`${pathLabel}: failed all oneOf branches`);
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

  if (typeof val === 'number' && schema.minimum !== undefined && val < schema.minimum) {
    errors.push(`${pathLabel}: ${val} < minimum ${schema.minimum}`);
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
const exampleDoc = parseYamlSubset(readFileSync(examplePath, 'utf8'));

const errors = [];
validateValue(exampleDoc, schema, schema, '$', errors);

if (errors.length > 0) {
  console.error('templates/rnex.example.yaml failed schema validation against rnex.schema.json:');
  for (const err of errors) console.error(`  - ${err}`);
  process.exit(1);
}

console.log('Validated templates/rnex.example.yaml against editors/vscode/schemas/rnex.schema.json cleanly.');
