export function stripYamlInlineComment(line: string): string {
  let quote: '"' | "'" | undefined;
  for (let i = 0; i < line.length; i += 1) {
    const ch = line[i];
    if (quote) {
      if (quote === '"' && ch === '\\') {
        i += 1;
        continue;
      }
      if (ch === quote) {
        quote = undefined;
      }
    } else if (ch === '"' || ch === "'") {
      quote = ch;
    } else if (ch === '#' && (i === 0 || line[i - 1] === ' ' || line[i - 1] === '\t')) {
      return line.slice(0, i);
    }
  }
  return line;
}

export function unquoteYamlScalar(raw: string): string {
  const trimmed = raw.trim();
  if (trimmed.length >= 2) {
    const first = trimmed[0];
    const last = trimmed[trimmed.length - 1];
    if ((first === '"' && last === '"') || (first === "'" && last === "'")) {
      return trimmed.slice(1, -1);
    }
  }
  return trimmed;
}

export function parseYamlScalar(raw: string): unknown {
  const t = raw.trim();
  if (t === '' || t === 'null' || t === '~') return null;
  if (t === 'true') return true;
  if (t === 'false') return false;
  if (t === '[]') return [];
  if (t === '{}') return {};
  if (/^-?[0-9]+$/.test(t) && !t.startsWith('"') && !t.startsWith("'")) return Number(t);
  return unquoteYamlScalar(t);
}

export function parseYamlSubset(text: string): unknown {
  const tokens: { indent: number; text: string }[] = [];
  for (const line of text.split(/\r?\n/)) {
    const clean = stripYamlInlineComment(line).replace(/\s+$/, '');
    if (!clean.trim()) continue;
    tokens.push({ indent: clean.length - clean.trimStart().length, text: clean.trim() });
  }

  let idx = 0;
  function parseNode(expectedIndent: number): unknown {
    const head = tokens[idx];
    if (!head) return {};
    if (head.text.startsWith('- ')) {
      const arr: unknown[] = [];
      while (idx < tokens.length) {
        const cur = tokens[idx];
        if (!cur || cur.indent !== expectedIndent || !cur.text.startsWith('- ')) break;
        const rest = cur.text.slice(2).trim();
        idx += 1;
        arr.push(parseYamlScalar(rest));
      }
      return arr;
    }

    const obj: Record<string, unknown> = {};
    while (idx < tokens.length) {
      const tok = tokens[idx];
      if (!tok || tok.indent !== expectedIndent || tok.text.startsWith('- ')) break;
      const m = /^("(?:[^"\\]|\\.)*"|'(?:[^'\\]|\\.)*'|[^:]+):\s*(.*)$/.exec(tok.text);
      if (!m) {
        throw new Error(`Unsupported YAML line near "${tok.text}"`);
      }
      const key = unquoteYamlScalar(m[1] ?? '');
      const valRaw = (m[2] ?? '').trim();
      idx += 1;

      const next = tokens[idx];
      if (valRaw !== '') {
        obj[key] = parseYamlScalar(valRaw);
      } else if (next && next.indent > expectedIndent) {
        obj[key] = parseNode(next.indent);
      } else {
        obj[key] = null;
      }
    }
    return obj;
  }

  return parseNode(tokens[0]?.indent ?? 0);
}

export function scanYamlRepoFields(yamlContent: string): ReadonlyMap<string, ReadonlyMap<string, string>> {
  const fields = new Map<string, Map<string, string>>();
  let inRepos = false;
  let currentRepo: string | undefined;
  let repoIndent = -1;

  for (const rawLine of yamlContent.split(/\r?\n/)) {
    const withoutComment = stripYamlInlineComment(rawLine);
    if (withoutComment.trim().length === 0) continue;

    const indent = rawLine.length - rawLine.trimStart().length;
    const trimmed = withoutComment.trim();

    if (indent === 0) {
      inRepos = /^repos\s*:/.test(trimmed);
      currentRepo = undefined;
      repoIndent = -1;
      continue;
    }
    if (!inRepos) continue;

    if (repoIndent === -1 || indent <= repoIndent) {
      const repoMatch = /^([A-Za-z0-9._-]+)\s*:/.exec(trimmed);
      if (repoMatch?.[1]) {
        currentRepo = repoMatch[1];
        repoIndent = indent;
        if (!fields.has(currentRepo)) fields.set(currentRepo, new Map());
      } else {
        currentRepo = undefined;
      }
      continue;
    }

    if (currentRepo && indent > repoIndent) {
      const propMatch = /^([A-Za-z0-9._-]+)\s*:\s*(.*)$/.exec(trimmed);
      if (propMatch?.[1]) {
        fields.get(currentRepo)?.set(propMatch[1], unquoteYamlScalar(propMatch[2] ?? ''));
      }
    }
  }

  return fields;
}
