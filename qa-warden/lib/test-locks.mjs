#!/usr/bin/env node
// test-locks.mjs — the Playwright `lock:` names in spec files, for doctor Check 9l. Plugin-only; no
// dependencies; reads the files it is given and writes nothing.
//
//   node test-locks.mjs <file>...
//        one "<file>\t<kind>\t<name>" line per occurrence, in order. kind:
//          details  a lock in a test's or describe's details: test('title', { lock: 'x' }, …)
//          other    any other `lock: 'x'` in code, usually test data ({ lock: 'front-door' })
//
// Check 9l used to grep for `lock: '…'` and so failed a suite whose test data has a `lock` field. This
// is a scanner, not a TypeScript parser: it blanks out comments, strings and regexes, then matches
// brackets. A name it cannot see (a variable, a computed value) is not reported.
import { readFileSync } from 'node:fs';

/** <source> with every comment, and the inside of every string, template and regex, blanked. */
function mask(source) {
  const out = source.split('');
  const blank = (from, to) => {
    for (let i = from; i < to && i < out.length; i++) if (out[i] !== '\n') out[i] = ' ';
  };
  let i = 0;
  let last = ''; // the last code character or keyword, which decides whether `/` opens a regex
  while (i < source.length) {
    const c = source[i];
    const start = i;
    if (source.startsWith('//', i) || source.startsWith('/*', i)) {
      const end = c + source[i + 1] === '//' ? source.indexOf('\n', i) : source.indexOf('*/', i + 2) + 2;
      i = end < start + 2 ? source.length : end;
      blank(start, i);
      continue;
    }
    if (c === "'" || c === '"' || c === '`' || (c === '/' && /^$|[(,=:[!&|?{};+\-*%~^<>]$|^(return|typeof|case|in|of|await)$/.test(last))) {
      let inClass = false;
      for (i++; i < source.length; i++) {
        if (source[i] === '\\') i++;
        else if (c === '`' && source.startsWith('${', i)) i = closeOfExpression(source, i + 2);
        else if (c === '/' && source[i] === '[') inClass = true;
        else if (c === '/' && source[i] === ']') inClass = false;
        else if ((source[i] === c && !inClass) || (c !== '`' && source[i] === '\n')) break;
      }
      blank(start + 1, i);
      i++;
      last = 'x';
      continue;
    }
    const word = /^[\w$]+/.exec(source.slice(i, i + 200));
    if (word) last = word[0];
    else if (!/\s/.test(c)) last = c;
    i += word ? word[0].length : 1;
  }
  return out.join('');
}

/** The index of the `}` that closes a template's `${`, nested templates and strings included. */
function closeOfExpression(source, from) {
  let depth = 0;
  for (let i = from; i < source.length; i++) {
    const c = source[i];
    if (c === '\\') i++;
    else if (c === "'" || c === '"' || c === '`') {
      for (i++; i < source.length && source[i] !== c; i++) {
        if (source[i] === '\\') i++;
        else if (c === '`' && source.startsWith('${', i)) i = closeOfExpression(source, i + 2);
      }
    } else if (c === '{') depth++;
    else if (c === '}' && depth-- === 0) return i;
  }
  return source.length;
}

/** The index of the bracket closing the one at <open>, in masked code. */
function closing(code, open) {
  let depth = 0;
  for (let i = open; i < code.length; i++) {
    if ('([{'.includes(code[i])) depth++;
    else if (')]}'.includes(code[i]) && --depth === 0) return i;
  }
  return code.length;
}

/** The [start, end) ranges between the top-level commas inside the bracket at <open>. */
function items(code, open) {
  const end = closing(code, open);
  const found = [];
  let start = open + 1;
  for (let i = start; i < end; i++) {
    if ('([{'.includes(code[i])) i = closing(code, i);
    else if (code[i] === ',') {
      found.push([start, i]);
      start = i + 1;
    }
  }
  found.push([start, end]);
  return found;
}

/** [index, names] of every `lock:` with a literal value in code: a string, or an array of them. */
function lockKeys(source, code) {
  return [...code.matchAll(/(?<![\w$.])lock\s*:\s*(?=(['"[]))/g)].map((m) => {
    const at = m.index + m[0].length;
    const strings = (from, to) => [...code.slice(from, to).matchAll(/(['"]) *\1/g)]
      .map((s) => source.slice(from + s.index + 1, from + s.index + s[0].length - 1));
    if (m[1] === '[') return [m.index, strings(at, closing(code, at))];
    return [m.index, strings(at, code.indexOf(m[1], at + 1) + 1)];
  });
}

/** The start of every object that is a test's details: the argument between the title and the body. */
function detailObjects(code) {
  const names = new Set(['test', 'it', 'setup']);
  for (const m of code.matchAll(/\btest\s+as\s+([\w$]+)|\b([\w$]+)\s*=\s*[\w$.]+\.extend\b/g)) names.add(m[1] ?? m[2]);
  const objects = new Set();
  for (const m of code.matchAll(/(?<![\w$.])([\w$]+)((?:\s*\.\s*[\w$]+)*)\s*\(/g)) {
    if (!names.has(m[1])) continue;
    const args = items(code, m.index + m[0].length - 1);
    if (args.length < 3) continue;
    const [start, end] = args[1];
    const text = code.slice(start, end);
    const object = /^\s*\{/.exec(text);
    if (object) objects.add(start + object[0].length - 1);
    // Details kept in a constant of the same file.
    const name = /^\s*([\w$]+)\s*$/.exec(text)?.[1];
    if (!name) continue;
    const quoted = name.replace(/\$/g, '\\$&');
    const declared = new RegExp(`(?<![\\w$.])(?:const|let|var)\\s+${quoted}\\s*(?::[^=;]*)?=\\s*\\{`).exec(code);
    if (declared) objects.add(declared.index + declared[0].length - 1);
  }
  return objects;
}

const lines = [];
for (const file of process.argv.slice(2)) {
  const source = readFileSync(file, 'utf8');
  const code = mask(source);
  const inDetails = [...detailObjects(code)].flatMap((open) => items(code, open));
  for (const [at, names] of lockKeys(source, code)) {
    const kind = inDetails.some(([start, end]) => at >= start && at < end && code.slice(start, at).trim() === '') ? 'details' : 'other';
    for (const name of names) lines.push(`${file}\t${kind}\t${name}`);
  }
}
if (lines.length) console.log(lines.join('\n'));
