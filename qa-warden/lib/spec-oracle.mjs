// spec-oracle.mjs — the oracle values a spec (specs/**/*.md) pins, for skills/review/scripts/assertion-diff.mjs.
// Plugin-only; no dependencies.
//
// The keys come from scripts/oracle-keys.txt, the same manifest coverage.sh and doctor read, and their
// argument shapes from the test-case-contract skill. This is not a YAML parser: it looks for the closed
// keys wherever they stand inside a ```yaml block (a mapping, a list of one-key maps, a scenario's own
// oracle:, flow or block style), so a new field around them changes nothing here.

/** The rows of the oracle-keys.txt manifest; lib/manifest.sh, manifest_rows, is the shell twin. */
export function oracleKeys(manifest) {
  return manifest.split('\n').map((l) => l.replace(/#.*$/, '').trim()).filter((k) => /^[a-z][a-z0-9_]*$/.test(k));
}

/** <yaml> with comments and the inside of quoted strings blanked; every offset stays the same. */
function mask(yaml) {
  const out = yaml.split('');
  let before = '\n'; // the last character that is not a blank: a quote opens a string only at a value's start
  for (let i = 0; i < yaml.length; i++) {
    const c = yaml[i];
    if (c === '#' && /\s/.test(yaml[i - 1] ?? '\n')) {
      while (i < yaml.length && yaml[i] !== '\n') out[i++] = ' ';
      i--;
    } else if ((c === '"' || c === "'") && /[\n:{[,-]/.test(before)) {
      for (i++; i < yaml.length; i++) {
        if (c === '"' && yaml[i] === '\\') out[i++] = ' ';
        else if (yaml[i] === c && !(c === "'" && yaml[i + 1] === c)) break;
        else if (yaml[i] === c) out[i++] = ' ';
        if (out[i] !== '\n') out[i] = ' ';
      }
      before = c;
    } else if (c === '\n' || c.trim()) before = c;
  }
  return out.join('');
}

function unquote(s) {
  const t = s.trim();
  if (t[0] === "'") return t.slice(1, -1).replace(/''/g, "'");
  if (t[0] !== '"') return t;
  return t.slice(1, -1).replace(/\\u([\da-fA-F]{4})|\\(.)/g, (_, u, c) => (u ? String.fromCharCode(parseInt(u, 16)) : { n: '\n', t: '\t' }[c] ?? c));
}

/** The [from, to) of the value after a `key:` that ends at <at>, in masked yaml. */
function extent(code, at, column) {
  let from = at;
  while (code[from] === ' ') from++;
  const c = code[from];
  if (c === '{' || c === '[') {
    let depth = 0;
    for (let i = from; i < code.length; i++) {
      if ('{['.includes(code[i])) depth++;
      else if ('}]'.includes(code[i]) && --depth === 0) return [from, i + 1];
    }
    return [from, code.length];
  }
  if (c === '"' || c === "'") return [from, code.indexOf(c, from + 1) + 1 || code.length];
  if (c === undefined || c === '\n' || c === '|' || c === '>') {
    // A block: every following line indented deeper than the key.
    let to = code.indexOf('\n', from);
    if (to < 0) return [from, code.length];
    while (to < code.length) {
      const next = code.indexOf('\n', to + 1);
      const line = code.slice(to + 1, next < 0 ? code.length : next);
      if (line.trim() && line.search(/\S/) <= column) break;
      to = next < 0 ? code.length : next;
    }
    return [from, to];
  }
  const rest = /^[^\n,}\]]*/.exec(code.slice(from))[0];
  return [from, from + rest.length];
}

// Which part of a key's argument the test has to hold. The keys not listed pin a state, not a value.
const TEXT = { text_visible: '', error_shown: '', clipboard_contains: '', url_matches: '', response_body_contains: 'text', attribute_equals: 'value' };
const NUMBER = { count_equals: 'n', network_response_status: 'status' };

function field(raw, code, name) {
  const m = new RegExp(`(?<![\\w-])${name}\\s*:`).exec(code);
  if (!m) return undefined;
  const column = m.index - (code.lastIndexOf('\n', m.index) + 1);
  return raw.slice(...extent(code, m.index + m[0].length, column));
}

function values(key, raw, code) {
  if (key in TEXT) {
    const text = TEXT[key] ? field(raw, code, TEXT[key]) : raw;
    if (text === undefined || /^\s*[{[|>]/.test(text)) return [];
    const v = unquote(text);
    // {{base_url}} is filled in at run time, "<non-null>" is a sentinel, and a boolean is a state.
    if (!v || v.includes('{{') || /^<.*>$/.test(v) || /^(true|false|null)$/.test(v)) return [];
    // An anchor or a delimiter is not part of what is matched.
    return [key === 'url_matches' ? v.replace(/^\/(.*)\/[a-z]*$/, '$1').replace(/^\^|\$$/g, '') : v];
  }
  if (key in NUMBER) {
    const n = Number(field(raw, code, NUMBER[key])?.trim() || NaN);
    return n > 1 ? [n] : []; // 0 and 1 compile to toBeHidden() and toBeVisible() too
  }
  if (key === 'value_between') {
    const range = /range\s*:\s*\[([^\]]*)\]/.exec(code)?.[1].split(',').map((x) => Number(x.trim() || NaN)) ?? [];
    return range.length === 2 && range.every(Number.isFinite) ? [range] : [];
  }
  return [];
}

/** Every oracle item of a spec that pins a value: { key, line, values }. */
export function oracleItems(spec, keys) {
  const found = [];
  if (!keys.length) return found;
  const key = new RegExp(`(?<=(?:^|\\n|[{,]|-\\s)\\s*)(${keys.join('|')})\\s*:`, 'g');
  for (const block of spec.matchAll(/^([ \t]*)```ya?ml[^\n]*\n([\s\S]*?)^\1```/gm)) {
    const start = block.index + block[0].indexOf('\n') + 1;
    const yaml = block[2];
    const code = mask(yaml);
    for (const m of code.matchAll(key)) {
      const column = m.index - (code.lastIndexOf('\n', m.index) + 1);
      const [from, to] = extent(code, m.index + m[0].length, column);
      const pinned = values(m[1], yaml.slice(from, to), code.slice(from, to));
      if (pinned.length) found.push({ key: m[1], line: spec.slice(0, start + m.index).split('\n').length, values: pinned });
    }
  }
  return found;
}
