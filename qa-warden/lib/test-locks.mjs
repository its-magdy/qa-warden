#!/usr/bin/env node
// test-locks.mjs — the Playwright `lock:` names in spec files, for doctor Check 9l. Plugin-only; no
// dependencies; writes nothing.
//
//   node test-locks.mjs < <list of files, one per line>
//        one "<file>\t<kind>\t<name>" line per occurrence, in order. kind:
//          details  a lock in a test's or describe's details: test('title', { lock: 'x' }, …)
//          other    any other `lock: 'x'` in code, usually test data ({ lock: 'front-door' })
//        exit 3 when a file could not be read (named on stderr); the others are still listed
//
// Check 9l used to grep for `lock: '…'` and so failed a suite whose test data has a `lock` field. A name
// this cannot see (a variable, a computed value, details imported from another file) is not reported.
import { readFileSync } from 'node:fs';
import { closing, constant, items, mask, strings } from './ts-scan.mjs';

/** [index, names] of every `lock:` with a literal value in code: a string, or an array of them. */
function lockKeys(source, code) {
  return [...code.matchAll(/(?<![\w$.])lock\s*:\s*(?=(['"`[]))/g)].map((m) => {
    const at = m.index + m[0].length;
    const end = m[1] === '[' ? closing(code, at) : code.indexOf(m[1], at + 1) + 1;
    return [m.index, strings(source, code, at, end)];
  });
}

/** The start of every object that is a test's details: the argument between the title and the body. */
function detailObjects(code) {
  // A test function by name, as the assertion hook reads it (hooks/assertion-scan.awk): test, or a
  // project's own adminTest; else a name this file gives one.
  const own = new Set(['it', 'setup', 'describe']);
  for (const m of code.matchAll(/[tT]est\s+as\s+([\w$]+)|(?<![\w$.])([\w$]+)\s*=\s*(?:[\w$.]+\.extend|mergeTests)\b/g)) own.add(m[1] ?? m[2]);
  const objects = new Set();
  /** Adds the object at <start>, or the one the constant named there holds, and any it spreads. */
  const add = (start, end) => {
    const at = start + /^\s*/.exec(code.slice(start, end))[0].length;
    if (code[at] === '{') {
      if (objects.has(at)) return;
      objects.add(at);
      for (const [from, to] of items(code, at)) {
        const spread = /^\s*\.\.\./.exec(code.slice(from, to));
        if (spread) add(from + spread[0].length, to);
      }
      return;
    }
    const name = /^([\w$]+)\s*$/.exec(code.slice(at, end))?.[1];
    const value = name && constant(code, name);
    if (value !== undefined && code[value] === '{') add(value, code.length);
  };
  for (const m of code.matchAll(/(?<![\w$.])([\w$]+)((?:\s*\.\s*[\w$]+)*)\s*\(/g)) {
    if (!/(^t|T|_t)est$/.test(m[1]) && !own.has(m[1])) continue;
    const args = items(code, m.index + m[0].length - 1);
    if (args.length >= 3) add(...args[1]);
  }
  return objects;
}

const lines = [];
for (const file of readFileSync(0, 'utf8').split('\n').filter(Boolean)) {
  let source;
  try {
    source = readFileSync(file, 'utf8');
  } catch (error) {
    console.error(String(error.message));
    process.exitCode = 3;
    continue;
  }
  const code = mask(source);
  const inDetails = [...detailObjects(code)].flatMap((open) => items(code, open));
  for (const [at, names] of lockKeys(source, code)) {
    const kind = inDetails.some(([start, end]) => at >= start && at < end && code.slice(start, at).trim() === '') ? 'details' : 'other';
    for (const name of names) lines.push(`${file}\t${kind}\t${name}`);
  }
}
if (lines.length) console.log(lines.join('\n'));
