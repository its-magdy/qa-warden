// ts-scan.mjs — just enough of a TypeScript lexer to look for a key in a user's spec or config without
// reading comments and strings as code. Imported by lib/test-locks.mjs and lib/own-config.mjs.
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
