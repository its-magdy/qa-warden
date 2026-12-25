// ts-scan.mjs — just enough of a TypeScript lexer to look for a key in a user's spec or config without
// reading comments and strings as code. Imported by lib/test-locks.mjs, lib/own-config.mjs and
// skills/review/scripts/assertion-diff.mjs (which also uses the functions and returns at the end).
// Plugin-only; no dependencies. A scanner, not a parser: it blanks out comments, strings and regexes,
// and callers match brackets in what is left. Every offset is the same in the source and in the mask.

const REGEX_BEFORE = /^$|[(,=:[!&|?{};+\-*%~^<>]$|^(return|typeof|case|in|of|await)$/;
// After `)` a slash is nearly always a division; `if (ok) /x/.test(s)` is the exception worth reading.
const REGEX_CALL = /^\/(?:\\.|\[(?:\\.|[^\]\\\n])*\]|[^/\\\n[])+\/[a-z]*\s*\.\s*(?:test|exec)\b/;

/** <source> with every comment, and the inside of every string, template and regex, blanked. */
export function mask(source) {
  const out = source.split('');
  const blank = (from, to) => {
    for (let i = from; i < to && i < out.length; i++) if (out[i] !== '\n') out[i] = ' ';
  };

  /** Lexes code from <i>: to the end, or inside a template to the `}` that closes its `${`. */
  function code(i, inTemplate) {
    let last = ''; // the last code character or word, which decides whether `/` opens a regex
    let depth = 0;
    while (i < source.length) {
      const c = source[i];
      if (source.startsWith('//', i) || source.startsWith('/*', i)) {
        const end = source[i + 1] === '/' ? source.indexOf('\n', i) : source.indexOf('*/', i + 2) + 2;
        const stop = end < i + 2 ? source.length : end;
        blank(i, stop);
        i = stop;
        continue;
      }
      const regex = c === '/' && (REGEX_BEFORE.test(last) || (last === ')' && REGEX_CALL.test(source.slice(i, i + 500))));
      if (regex || c === "'" || c === '"' || c === '`') {
        const end = literal(i, c);
        blank(i + 1, end);
        i = end + 1;
        last = 'x';
        continue;
      }
      if (inTemplate && c === '{') depth++;
      if (inTemplate && c === '}' && depth-- === 0) return i;
      const word = /^[\w$]+/.exec(source.slice(i, i + 200));
      if (word) last = word[0];
      else if (!/\s/.test(c)) last = c;
      i += word ? word[0].length : 1;
    }
    return source.length;
  }

  /** The index of the character that ends the string, template or regex opened by <quote> at <start>. */
  function literal(start, quote) {
    let inClass = false;
    for (let i = start + 1; i < source.length; i++) {
      const c = source[i];
      if (c === '\\') i++;
      else if (quote === '`') {
        if (c === '`') return i;
        if (source.startsWith('${', i)) i = code(i + 2, true);
      } else if (c === '\n') return i; // unterminated: a misread costs this line, not the file
      else if (quote === '/' && c === '[') inClass = true;
      else if (quote === '/' && c === ']') inClass = false;
      else if (c === quote && !inClass) return i;
    }
    return source.length;
  }

  code(0, false);
  return out.join('');
}

/** The index of the bracket closing the one at <open>, in masked code. */
export function closing(code, open) {
  let depth = 0;
  for (let i = open; i < code.length; i++) {
    if ('([{'.includes(code[i])) depth++;
    else if (')]}'.includes(code[i]) && --depth === 0) return i;
  }
  return code.length;
}

/** The [start, end) ranges between the top-level commas inside the bracket at <open>. */
export function items(code, open) {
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

/** The index of the value a constant <name> is given in the same file; undefined if none. */
export function constant(code, name) {
  const quoted = name.replace(/[\\^$.*+?()[\]{}|]/g, '\\$&');
  const m = new RegExp(`(?<![\\w$.])(?:const|let|var)\\s+${quoted}\\s*(?::[^=;]*)?=\\s*`).exec(code);
  return m ? m.index + m[0].length : undefined;
}

/** The text of every quoted string in <from, to). A template with a `${}` is computed, so left out. */
export function strings(source, code, from, to) {
  return [...code.slice(from, to).matchAll(/(['"`])[ \n]*\1/g)]
    .map((m) => source.slice(from + m.index, from + m.index + m[0].length))
    .filter((s) => !(s[0] === '`' && s.includes('${')))
    .map((s) => s.slice(1, -1));
}

// --- functions and what they return (assertion-diff.mjs) ---------------------------------------
// Good enough for page objects, fixtures and test helpers; what is not recognised is left out.

const NOT_A_NAME = /^(if|for|while|switch|catch|function|return|await|new|typeof|super|constructor|else|do|in|of|void|yield|delete)$/;
/** A function from an offset to its line number, without counting from the top every time. */
function lineIndex(code) {
  const ends = [...code.matchAll(/\n/g)].map((m) => m.index);
  return (i) => {
    let [lo, hi] = [0, ends.length];
    while (lo < hi) {
      const mid = (lo + hi) >> 1;
      if (ends[mid] < i) lo = mid + 1;
      else hi = mid;
    }
    return lo + 1;
  };
}
const skip = (code, i) => {
  while (/\s/.test(code[i] ?? '')) i++;
  return i;
};

/** Where the body starts after the `)` before <i>: past `: Promise<{ a: number }>` and `=>`. */
function bodyStart(code, i, arrow) {
  i = skip(code, i);
  if (code[i] === ':') {
    let last = ':';
    for (i++; i < code.length; i++) {
      const c = code[i];
      if (/\s/.test(c)) continue;
      if (code.startsWith('=>', i)) break;
      if ('([{'.includes(c)) {
        if (c === '{' && !':|&<,'.includes(last)) break;
        i = closing(code, i);
      } else if (c === ';' || c === '}' || c === '=') return -1; // an overload, an abstract method, a type
      last = c;
    }
  }
  if (!arrow) return code[i] === '{' ? i : -1;
  return code.startsWith('=>', i) ? skip(code, i + 2) : -1;
}

/** Where the expression at <i> ends: `;`, `,`, a closing bracket, or a line end nothing continues. */
export function expressionEnd(code, i) {
  for (let last = ''; i < code.length; i++) {
    const c = code[i];
    if ('([{'.includes(c)) i = closing(code, i);
    else if (';,)]}'.includes(c)) return i;
    if (c === '\n' && last && !/[=+\-*/%&|^?:<>.!~]/.test(last)) {
      const next = skip(code, i);
      const word = /^(as|satisfies|instanceof|in|of)\b/.test(code.slice(next, next + 12));
      if (!word && !/[.?:+\-*/%&|^<>=,]/.test(code[next] ?? '')) return i;
    }
    if (!/\s/.test(c)) last = c;
  }
  return code.length;
}

/** Every named function, method and arrow in masked code: { name, params, body: [from, to), line, endLine }. */
export function functions(code) {
  const found = [];
  const lineOf = lineIndex(code);
  const add = (name, at, open, arrow) => {
    if (NOT_A_NAME.test(name)) return;
    const close = closing(code, open);
    const from = bodyStart(code, close + 1, arrow);
    if (from < 0) return;
    const block = code[from] === '{';
    const to = block ? closing(code, from) + 1 : expressionEnd(code, from);
    const params = items(code, open).flatMap(([a, b]) => [...code.slice(a, b).replace(/=.*$/s, '').matchAll(/[A-Za-z_$][\w$]*/g)].map(([w]) => w));
    found.push({ name, params, body: [from, to], block, async: /\basync\b[^;{}]*$|Promise\s*</.test(code.slice(Math.max(0, at - 40), from)), line: lineOf(at), endLine: lineOf(to) });
  };
  for (const m of code.matchAll(/\bfunction\s*\*?\s+([A-Za-z_$][\w$]*)\s*(?:<[^>(]*>)?\s*\(/g)) add(m[1], m.index, m.index + m[0].length - 1, false);
  // A method: only a modifier may stand between its name and the line start, `{`, `}`, `;` or `,`.
  const METHOD = /(?:^|[{};,\n])\s*(?:(?:public|private|protected|static|override|async|get|set)\s+)*\*?\s*$/;
  for (const m of code.matchAll(/(?<![\w$.#])(#?[A-Za-z_$][\w$]*)\s*(?:<[^>(]*>)?\s*\(/g))
    if (METHOD.test(code.slice(Math.max(0, m.index - 80), m.index))) add(m[1], m.index, m.index + m[0].length - 1, false);
  for (const m of code.matchAll(/([A-Za-z_$][\w$]*)\s*(?::[^=;(){}]*)?[=:]\s*(?:\[\s*)?(?:async\s*)?(?:<[^>(]*>\s*)?\(/g)) add(m[1], m.index, m.index + m[0].length - 1, true);
  for (const m of code.matchAll(/([A-Za-z_$][\w$]*)\s*=\s*(?:async\s+)?([A-Za-z_$][\w$]*)\s*=>\s*/g)) {
    const from = m.index + m[0].length;
    const block = code[from] === '{';
    const to = block ? closing(code, from) + 1 : expressionEnd(code, from);
    found.push({ name: m[1], params: [m[2]], body: [from, to], block, async: /\basync\b/.test(m[0]), line: lineOf(m.index), endLine: lineOf(to) });
  }
  const seen = new Set();
  return found.filter((f) => !seen.has(f.body[0]) && seen.add(f.body[0])).sort((a, b) => a.body[0] - b.body[0]);
}

/** The [from, to) of every expression <fn> itself returns; a function inside it returns to someone else. */
export function returned(code, fn) {
  const [from, to] = fn.body;
  if (!fn.block) return [[from, to]];
  let own = code.slice(from + 1, to - 1);
  for (const m of own.matchAll(/(?:=>\s*|\bfunction\b[^{;]*)\{/g)) {
    const open = m.index + m[0].length - 1;
    const end = closing(own, open);
    own = own.slice(0, open) + own.slice(open, end).replace(/[^\n]/g, ' ') + own.slice(end);
  }
  return [...own.matchAll(/(?<![\w$.])return(?![\w$])/g)].map((m) => {
    const start = from + 1 + m.index + 6;
    const line = code.indexOf('\n', start);
    if (!code.slice(start, line < 0 ? to : line).trim()) return [start, start];
    return [skip(code, start), expressionEnd(code, skip(code, start))];
  });
}

/** Every variable, class field and enum-like constant given a value: { name, value, end, constant, top, line }. */
export function variables(code, from = 0) {
  const found = [];
  const lineOf = lineIndex(code);
  const depth = new Int32Array(code.length + 1);
  for (let i = 0; i < code.length; i++) depth[i + 1] = depth[i] + ('{('.includes(code[i]) ? 1 : ')}'.includes(code[i]) ? -1 : 0);
  const add = (m, name, constant, field = false) => {
    const value = m.index + m[0].length;
    const top = depth[m.index] === 0;
    found.push({ name, start: m.index, value, end: expressionEnd(code, value), constant, field, top, line: lineOf(m.index) });
  };
  for (const m of code.matchAll(/(?<![\w$.])(const|let|var)\s+([A-Za-z_$][\w$]*)\s*(?::(?:(?!\n[ \t]*(?:const|let|var|await|for|if|try|return|test|expect|export|readonly|static|private|protected|public)\b)[^=;{()]|=>|\([^()]*\)|\{(?:[^{}]|\{[^{}]*\})*\})*)?=(?![=>])\s*/g)) if (m.index >= from) add(m, m[2], m[1] === 'const');
  for (const m of code.matchAll(/(?<![\w$.])(?:static|readonly)\s+(?:readonly\s+)?([A-Za-z_$][\w$]*)\s*(?::(?:(?!\n[ \t]*(?:const|let|var|await|for|if|try|return|test|expect|export|readonly|static|private|protected|public)\b)[^=;{()]|=>|\([^()]*\)|\{(?:[^{}]|\{[^{}]*\})*\})*)?=(?![=>])\s*/g)) if (m.index >= from) add(m, m[1], true, true);
  return found.sort((a, b) => a.value - b.value);
}

/** Every `const { a, b: c, d: { e = 1 } } = …` and `const [a] = …`, one entry per name, in the shape of variables(). */
export function destructured(code) {
  const lineOf = lineIndex(code);
  return [...code.matchAll(/(?<![\w$.])(const|let|var)\s+(\{(?:[^{};]|\{[^{};]*\})*\}|\[[^[\];]*\])\s*(?::[^=;\n]*)?=(?![=>])\s*/g)].flatMap((m) => {
    const value = m.index + m[0].length;
    const names = m[2].replace(/=[^,{}\]]*/g, '').replace(/[A-Za-z_$][\w$]*\s*:/g, '').match(/[A-Za-z_$][\w$]*/g) ?? [];
    return names.map((name) => ({ name, start: m.index, value, end: expressionEnd(code, value), constant: m[1] === 'const', line: lineOf(m.index) }));
  });
}

const CONSTANT_WORD = /^(true|false|null|undefined|NaN|Infinity|new|as|const|satisfies|void|typeof|string|number|boolean|unknown|any|never|String|Number|Boolean|Math|JSON|RegExp|Array|Object|Promise|parseInt|parseFloat|readonly|Record)$/;
/**
 * Does [from, to) read nothing but literals and <names>? A template with a `${}` does read something. With
 * <callbacks>, rows.filter((r) => r.open) is as fixed as rows.
 */
export function isFixed(source, code, from, to, names = new Set(), callbacks = false) {
  let text = code.slice(from, to);
  if (callbacks) {
    const own = [...text.matchAll(/(?:\(([^()]*)\)|([A-Za-z_$][\w$]*))\s*=>/g)].flatMap(([, a, b]) => (a ?? b).match(/[A-Za-z_$][\w$]*/g) ?? []);
    names = new Set([...names, ...own]);
    text = text.replace(/=>/g, ', ');
  }
  for (const m of text.matchAll(/`\s*`/g)) if (source.slice(from + m.index, from + m.index + m[0].length).includes('${')) return false;
  const words = text
    .replace(/\/ +\/[a-z]*/g, '0') // a regex and its flags
    .replace(/\b0[xob][\da-f_]+n?|\b\d[\w.]*/gi, '0')
    .replace(/\??\.\s*[A-Za-z_$][\w$]*/g, '')
    .replace(/([{,]\s*)[A-Za-z_$][\w$]*\s*:/g, '$1');
  if (/=>|\bfunction\b|\bawait\b|\bthis\b/.test(words)) return false;
  return [...words.matchAll(/[A-Za-z_$][\w$]*/g)].every(([w]) => CONSTANT_WORD.test(w) || names.has(w));
}
