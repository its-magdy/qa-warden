#!/usr/bin/env node
// own-config.mjs — does a Playwright config load the enforced production guard? bin/qa-scaffold asks it
// about a config the project had before init. Plugin-only; no dependencies; writes nothing.
//
//   node own-config.mjs <playwright.config.ts>
//        exit 0  its globalSetup names scripts/prod-guard; exit 1  it does not, as far as can be read
//
// The value may be a string, an array of them, or a constant of the same file. A config that takes its
// globalSetup from another file reads as "does not", a needless warning. It does not
// evaluate the config, so a globalSetup set under a condition counts.
import { readFileSync } from 'node:fs';
import { constant, items, mask, strings } from './ts-scan.mjs';

const source = readFileSync(process.argv[2], 'utf8');
const code = mask(source);

/** True when the value at <from, to), or the constant it names, holds the guard's path. */
function namesGuard(from, to) {
  if (strings(source, code, from, to).some((s) => /(^|\/)scripts\/prod-guard(\.[cm]?[jt]s)?$/.test(s))) return true;
  const name = /^\s*([\w$]+)\s*$/.exec(code.slice(from, to))?.[1];
  const value = name && constant(code, name);
  if (value === undefined || value === '') return false;
  const end = /;|\n\s*(?=(?:const|let|var|export|import)\b)|$/.exec(code.slice(value));
  return strings(source, code, value, value + end.index).some((s) => /(^|\/)scripts\/prod-guard(\.[cm]?[jt]s)?$/.test(s));
}

/** True when an object in the file has a globalSetup entry that names the guard. */
function loadsGuard() {
  for (let open = code.indexOf('{'); open !== -1; open = code.indexOf('{', open + 1)) {
    for (const [from, to] of items(code, open)) {
      const text = source.slice(from, to);
      const lead = /^\s*/.exec(code.slice(from, to))[0].length; // comments before the key are blank here
      const key = /^(['"]?)globalSetup\1\s*(:?)/.exec(text.slice(lead));
      if (!key) continue;
      if (key[2] ? namesGuard(from + lead + key[0].length, to) : namesGuard(from + lead, to)) return true;
    }
  }
  return false;
}

process.exitCode = loadsGuard() ? 0 : 1;
