#!/usr/bin/env node
// assertion-diff.mjs — what a branch does to the assertions that were there before it.
//
// Compares the tests, page objects, fixtures and oracle modules of a QA project with the merge base
// and prints every assertion that is gone, rewritten or can no longer fail the test, every test that is
// deleted or parked, every changed expected value, and every spec oracle value its test no longer
// holds. It does not matter who made the edit, or how: the PreToolUse hooks (hooks/README.md) see an
// agent's Edit and Write, this sees the result.
//
// No model call, no network, no dependency, and it never runs project code: it reads files and git
// objects. /qa-warden:review runs it; templates/.github/workflows/qa-assertion-diff.yml.example runs
// it on a pull request.
//
//   node assertion-diff.mjs [--base <ref>] [--github]       from the QA project root
//     --base    compare with the merge base of <ref> and HEAD. Default: origin/main, origin/master,
//               main or master, the first that has one (the order agents/reviewer.md uses).
//     --github  GitHub Actions output: one annotation per finding, the report in the job summary.
//
// WARNING ONLY: findings exit 0. Exit 2 means nothing was compared (no git repository, no merge
// base, a file that could not be read), which is never the same as "no findings".
//
// It compares the merge base with the working tree, uncommitted and untracked files included. The
// tokenizer is hooks/assertion-scan.awk (mode=list), so an assertion is the same thing here as in
// the hook. Known limits: hooks/README.md, "The diff-wide check".

import { spawnSync } from 'node:child_process';
import { appendFileSync, lstatSync, readFileSync } from 'node:fs';
import { dirname, join, posix } from 'node:path';
import { fileURLToPath } from 'node:url';
import { destructured, functions, isFixed, items, mask, returned, variables } from '../../../lib/ts-scan.mjs';
import { oracleItems, oracleKeys } from '../../../lib/spec-oracle.mjs';

const PLUGIN = join(dirname(fileURLToPath(import.meta.url)), '../../..');
const SCANNER = join(PLUGIN, 'hooks/assertion-scan.awk');
const ROOTS = ['tests', 'page-objects', 'fixtures', 'specs'];
const CODE = /^(tests|page-objects|fixtures)\/.*\.[cm]?[jt]sx?$/;
const TEST = /\.(spec|test|setup)\.[cm]?[jt]sx?$/;
/** Does Playwright pick this file up? templates/playwright.config.ts ignores every `_…` file and folder. */
const runs = (path) => /^tests\//.test(path) && TEST.test(path) && !/\/_/.test(path);
const ORACLE = /\.oracle\.[cm]?[jt]s$/;
const DATA = /^(tests|page-objects|fixtures)\/.*\.json$/;
const BASELINE = /^tests\/.*-snapshots\//;
const SPEC = /^specs\/(?!_context\/).*\.md$/;
const GOVERNED = ['cond', 'swallow', 'uncalled', 'exit', 'skip', 'always', 'loop']; // the order the scanner prints
const WHY = {
  cond: 'now runs only on a condition',
  loop: 'now runs in a loop: with nothing to loop over it never runs',
  swallow: 'its failure is now swallowed (a catch, allSettled / race / any, or a step nothing awaits)',
  uncalled: 'is now in a function that no test, hook or test.step is seen to run',
  exit: 'a new return / break / continue can now leave before it',
  skip: 'its test can now be skipped or expected to fail before it',
  always: 'its test is now always skipped or expected to fail before it',
};

function refuse(why) {
  console.error(`assertion-diff: ${safe(String(why))}. Nothing was compared; this is NOT a clean result.`);
  process.exit(2);
}

// --- git and files ----------------------------------------------------------------------

function run(cmd, args, input, encoding = 'utf8') {
  const r = spawnSync(cmd, args, { input: input && Buffer.from(input), encoding, maxBuffer: 1 << 28, timeout: 120_000, env: { ...process.env, LC_ALL: 'C' } });
  return { ok: !r.error && r.status === 0, out: r.stdout ?? '', err: String(r.error?.message ?? r.stderr ?? '').trim() };
}
function git(...args) {
  const r = run('git', args);
  if (!r.ok) refuse(`git ${args[0]} failed: ${r.err}`);
  return r.out;
}

function mergeBase(asked) {
  if (!run('git', ['rev-parse', '--verify', '--quiet', 'HEAD^{commit}']).ok) refuse('this is not a git repository with a commit');
  for (const ref of asked ? [asked] : ['origin/main', 'origin/master', 'main', 'master']) {
    if (ref.startsWith('-')) refuse(`"${ref}" is not a ref`);
    const r = run('git', ['merge-base', ref, 'HEAD']);
    if (r.ok) return { ref, sha: r.out.trim() };
  }
  return refuse(
    asked
      ? `no merge base between "${asked}" and HEAD (a shallow clone? fetch the full history)`
      : 'no merge base with origin/main, origin/master, main or master (pass --base <ref>)',
  );
}

/** Both versions of every path under ROOTS, read once. A path a version does not have is undefined. */
class Tree {
  constructor(sha) {
    this.sha = sha;
    this.cache = new Map();
    const list = (...args) => git(...args, '--', ...ROOTS).split('\0').filter(Boolean);
    // `<mode> blob <id>\t<path>`; a symlink (120000) and a submodule are not files to read.
    const blobs = list('ls-tree', '-r', '-z', sha).map((l) => /^100\d+ blob (\S+)\t([\s\S]*)$/.exec(l)).filter(Boolean);
    this.inBase = new Set(blobs.map(([, , p]) => p));
    // A symlink could point outside the project, and in CI the pull request chooses where. Not followed.
    this.inHead = new Set(list('ls-files', '-z', '--cached', '--others', '--exclude-standard').filter((p) => lstatSync(p, { throwIfNoEntry: false })?.isFile()));
    if (!this.inBase.size && !this.inHead.size) refuse(`there is no ${ROOTS.join('/, ')}/ here; run it from the QA project root`);
    this.changes = []; // { before, after }: one path, or both after a rename
    const raw = list('diff', '--name-status', '--relative', '--no-ext-diff', '-M', '-z', sha);
    for (let i = 0; i < raw.length; ) {
      const [status, ...score] = raw[i++];
      const before = raw[i++];
      if (status === 'R' || status === 'C') this.changes.push({ before: status === 'R' ? before : undefined, after: raw[i++], same: score.join('') === '100' });
      else this.changes.push({ before: status === 'A' ? undefined : before, after: status === 'D' ? undefined : before });
    }
    this.readBase(blobs.filter(([, , p]) => CODE.test(p) || SPEC.test(p) || DATA.test(p)));
    for (const p of this.inHead) if (!this.inBase.has(p) && !this.changes.some((c) => c.after === p)) this.changes.push({ after: p });
  }
  /** Every base file in one git call: a process per file is what makes this slow. */
  readBase(blobs) {
    const r = run('git', ['cat-file', '--batch'], blobs.map(([, id]) => `${id}\n`).join(''), 'buffer');
    if (!r.ok) refuse(`git cat-file failed: ${r.err}`);
    let at = 0;
    for (const [, , path] of blobs) {
      const start = r.out.indexOf(10, at) + 1;
      const size = Number(r.out.toString('latin1', at, start).split(' ')[2]);
      if (!start || !Number.isInteger(size)) refuse(`git cat-file could not read ${path} (a partial clone? fetch the full history)`);
      this.cache.set(`base:${path}`, r.out.toString('utf8', start, start + size).replace(/\r\n/g, '\n'));
      at = start + size + 1;
    }
  }
  paths(side) {
    return side === 'base' ? this.inBase : this.inHead;
  }
  text(side, path) {
    const key = `${side}:${path}`;
    if (!this.cache.has(key)) this.cache.set(key, this.read(side, path));
    return this.cache.get(key);
  }
  /** A JSON file in the shape lostValues() reads: a file and the one value in it. */
  data(side, path) {
    const text = this.text(side, path);
    return text === undefined ? undefined : { text, code: mask(text), value: text.search(/\S/), end: text.length };
  }
  read(side, path) {
    if (side === 'base' || !path || !this.inHead.has(path)) return undefined;
    return readFileSync(path, 'utf8').replace(/\r\n/g, '\n');
  }
}

// --- reading one version of a file --------------------------------------------------------

// The scanner prints stand-ins for the blanks and commas inside a literal.
const readable = (s) => s.replace(/[\x04-\x07]/g, (c) => ' \t, '[c.charCodeAt(0) - 4]);

/** 'x', "x" and `x` are one literal. Only for comparing. */
const unquote = (s) => s.replace(/'(?:[^'\\]|\\.)*'|"((?:[^"\\]|\\.)*)"|`((?:[^`\\]|\\.)*)`/gs, (all, a, b) => {
  const inside = a ?? b;
  return inside === undefined || /['"`\\]|\$\{/.test(inside) ? all : `'${inside}'`;
});

/** The code of an assertion, whatever its quotes and line breaks. */
const exactly = (s) => tidy(readable(s)).replace(/,\s*\)/g, ')').replace(/'[^']*'|"[^"]*"|`[^`]*`|\s+\.(?=\w)/g, (m) => (/^\s/.test(m) ? '.' : m));

function scan(text, mode, also = []) {
  const r = run('awk', ['-v', `mode=${mode}`, '-v', `also=${also.join(' ')}`, '-f', SCANNER], text.endsWith('\n') ? text : `${text}\n`);
  if (!r.ok) refuse(`the scanner failed: ${r.err}`);
  return r.out;
}

const EXPECTS = /\bexpect\w*\s*[(.]/;
const bodyOf = (fn) => fn.file.code.slice(fn.body[0], fn.body[1]);

/** One version (base or head) of the project's test code. */
class Side {
  constructor(tree, name) {
    this.tree = tree;
    this.name = name;
    this.files = new Map();
  }
  code() {
    return [...this.tree.paths(this.name)].filter((p) => CODE.test(p));
  }
  /** { text, code (masked), fns } of a path, or undefined. */
  file(path) {
    if (!this.files.has(path)) {
      const text = this.tree.text(this.name, path);
      const code = text === undefined ? '' : mask(text);
      this.files.set(path, text === undefined ? undefined : { path, text, code, fns: functions(code) });
    }
    return this.files.get(path);
  }
  /** Every named function of the project's test code, by name. */
  get index() {
    if (!this.byName) {
      this.byName = new Map();
      for (const p of this.code()) {
        const f = this.file(p);
        for (const fn of f?.fns ?? []) this.byName.set(fn.name, [...(this.byName.get(fn.name) ?? []), { ...fn, file: f }]);
      }
    }
    return this.byName;
  }
  /** Helpers that assert but do not have `expect` in their name: verifyTotal(), assertLoggedIn(). */
  get asserting() {
    this.names ??= [...this.index]
      .filter(([name, fns]) => /^(assert|verify|check|should|ensure|validate)/i.test(name) && !/expect\w*$/.test(name)
        && fns.some((fn) => EXPECTS.test(bodyOf(fn)) || [...this.reaches(bodyOf(fn))].some((n) => this.index.get(n).some((f) => EXPECTS.test(bodyOf(f))))))
      .map(([name]) => name);
    return this.names;
  }
  /** The tests, assertions and skip markers of a path. */
  assertions(path) {
    const f = this.file(path);
    const found = { tests: [], loose: [], parked: [] };
    if (!f) return found;
    const byNumber = new Map();
    for (const line of scan(f.text, 'list', this.also).split('\n')) {
      const [kind, n, at, x, y, z] = line.split('\t');
      if (kind === 'T') {
        const test = { path, line: +at, end: +x, title: y, asserts: [] };
        byNumber.set(n, test);
        found.tests.push(test);
      } else if (kind === 'A') {
        const counts = x.split(',').map(Number);
        const a = { path, line: +at, counts: Object.fromEntries(GOVERNED.map((k, i) => [k, counts[i]])), same: unquote(y), source: readable(z), exact: exactly(z) };
        (byNumber.get(n)?.asserts ?? found.loose).push(a);
      }
    }
    for (const line of scan(f.text, 'parked').split('\n').filter(Boolean)) {
      const [, at, marker, bug, title] = line.split('\t');
      found.parked.push({ path, line: +at, marker, bug, title: readable(title) });
    }
    return found;
  }
  /** Every call of a project function in a path, with what governs it, as if it were an assertion. */
  calls(path) {
    this.called ??= new Map();
    if (!this.called.has(path)) {
      const names = [...new Set(namesIn(this.file(path).code))].filter((n) => this.index.has(n));
      this.called.set(path, scan(this.file(path).text, 'list', names).split('\n').filter((l) => l[0] === 'A').map((l) => {
        const [, , line, counts, , source] = l.split('\t');
        const call = { line: +line, counts: Object.fromEntries(counts.split(',').map((n, i) => [GOVERNED[i], +n])), source: exactly(source) };
        if (/\)\.catch\(/.test(call.source)) call.counts.swallow++;
        return call;
      }));
    }
    return this.called.get(path);
  }
  /** Every function a piece of code can reach by name, through other named functions too. */
  reaches(code, seen = new Set()) {
    for (const [name] of code.matchAll(/[A-Za-z_$][\w$]*/g)) {
      if (seen.has(name) || !this.index.has(name)) continue;
      seen.add(name);
      for (const fn of this.index.get(name)) this.reaches(fn.file.code.slice(fn.body[0], fn.body[1]), seen);
    }
    return seen;
  }
  /** What the constants a file can name hold: its own, and those of the project files it imports. */
  constants(path) {
    this.known ??= new Map();
    if (!this.known.has(path)) {
      const values = new Map();
      for (const p of [...this.imports(path), path]) {
        const f = this.file(p);
        for (const v of f ? variables(f.code) : []) if (v.top && isFixed(f.text, f.code, v.value, v.end)) {
          values.set(v.name, piece(f, v.value, v.end));
          if (f.code[v.value] === '{') for (const x of parts(f, v.value)) if (x.key) values.set(`${v.name}.${x.key}`, piece(f, x.value, x.end));
        }
      }
      this.known.set(path, values);
    }
    return this.known.get(path);
  }
  /** Every project file a file imports, directly or not. */
  imports(path, seen = new Set()) {
    const f = this.file(path);
    for (const m of f?.code.matchAll(/\b(?:from|import)\s*\(?\s*(['"])/g) ?? []) {
      const at = m.index + m[0].length;
      const to = f.text.slice(at, f.code.indexOf(m[1], at));
      if (!to.startsWith('.')) continue;
      const target = posix.join(posix.dirname(path), to).replace(/\.js$/, '');
      const p = [target, `${target}.ts`, `${target}.tsx`, `${target}.js`, `${target}/index.ts`].find((x) => this.file(x));
      if (p && !seen.has(p)) this.imports(p, seen.add(p));
    }
    return seen;
  }
  lines(path, from, to) {
    return (this.file(path)?.code ?? '').split('\n').slice(from - 1, to).join('\n');
  }
  enclosing(path, line) {
    const inside = (this.file(path)?.fns ?? []).filter((fn) => fn.line <= line && line <= fn.endLine);
    return inside.sort((a, b) => b.line - a.line)[0]?.name;
  }
}

// --- comparing ----------------------------------------------------------------------------

const findings = [];
const notes = [];
/** <code> without its type arguments and arrows, so that `<` and `>` left in it compare. */
const untyped = (code) => {
  let t = code.replace(/=>/g, '');
  for (let was; was !== t;) t = (was = t).replace(/(?<=\w)<(?:(?!&&|\|\|)[^<>()])*>(?=\s*(?:[()>,[\]{};|&]|$))/g, '');
  return t.replace(/\bas\s+[\w$.]+\s*<[^<>]*$/, ''); // the value ends at the comma of Record<string, …
};
/** <s> as the literal text of a regex: names and file names come from the branch under review. */
const escaped = (s) => s.replace(/[\\^$.*+?()[\]{}|/-]/g, '\\$&');
const short = (s, n = 180) => {
  const t = s.replace(/\s+/g, ' ').trim();
  return t.length > n ? `${t.slice(0, n - 1)}…` : t;
};
const named = (test) => readable(test.title);
/** where: { path, line } in the version the reader has open (head), or the deleted file. */
function report(kind, where, what, details = [], into = findings) {
  into.push({ kind, path: where.path, line: where.line ?? 1, what, details: details.map((d) => short(d, 400)) });
}
const note = (kind, where, what, details) => report(kind, where, what, details, notes);

function groupBy(list, key) {
  const groups = new Map();
  for (const x of list) {
    const k = key(x);
    if (groups.has(k)) groups.get(k).push(x);
    else groups.set(k, [x]);
  }
  return groups;
}

/** The share of <a>'s assertions that <b> has too. */
function likeness(a, b) {
  if (!a.asserts.length || !b.asserts.length) return 0;
  const left = b.asserts.map((x) => x.same);
  let common = 0;
  for (const { same } of a.asserts) if (left.includes(same)) common++, left.splice(left.indexOf(same), 1);
  return common / Math.max(a.asserts.length, b.asserts.length);
}

/** Two tests that differ in title or file are one only if half of the old expects are there word for word. */
function kin(a, b) {
  // expectOpen() with no more said is in many tests, so it proves nothing unless there is nothing else.
  const own = a.asserts.filter((x) => /^(await |return )*expect\b/.test(x.exact));
  const of = own.length ? own : a.asserts;
  return of.filter((x) => b.asserts.some((y) => y.exact === x.exact)).length >= of.length / (own.length ? 2 : 1);
}

/** Pairs every old test with what it is now: same title, then a rename, then a move to another file. */
function pairTests(before, after, renamed) {
  const pairs = [];
  const free = new Set(after);
  let left = before;
  const pass = (score) => {
    left = left.filter((b) => {
      let best;
      let top = 0;
      for (const a of free) {
        if (runs(b.path) && !runs(a.path)) continue;
        const s = score(b, a);
        if (s > top) [top, best] = [s, a];
      }
      if (!best) return true;
      free.delete(best);
      pairs.push([b, best]);
      return false;
    });
  };
  const here = (b, a) => (renamed.get(b.path) ?? b.path) === a.path;
  const last = (t) => t.title.split(' > ').pop();
  pass((b, a) => (here(b, a) && a.title === b.title ? 1 + likeness(b, a) : 0));
  pass((b, a) => (here(b, a) && last(a) === last(b) ? 1 + likeness(b, a) : 0));
  pass((b, a) => (last(a) === last(b) && likeness(b, a) >= 0.5 && kin(b, a) ? likeness(b, a) : 0));
  pass((b, a) => (here(b, a) && likeness(b, a) >= 0.5 && kin(b, a) ? likeness(b, a) : 0));
  pass((b, a) => (b.asserts.length > 1 && likeness(b, a) >= 0.8 && kin(b, a) ? likeness(b, a) : 0));
  return { pairs, deleted: left };
}

/** What <after> no longer holds of <before>, matching equal statements by how much governs them. */
function compare(before, after) {
  const now = groupBy(after, (a) => a.same);
  const lost = [];
  const weakened = [];
  const repointed = [];
  const used = new Set();
  for (const [same, olds] of groupBy(before, (a) => a.same)) {
    const news = now.get(same) ?? [];
    // Prefer the partner with the same source, so only a real leftover counts as lost or re-pointed.
    const pool = [...news];
    const rest = [];
    const matched = [];
    for (const o of olds) {
      const i = pool.findIndex((x) => x.exact === o.exact);
      if (i < 0) rest.push(o);
      else matched.push([o, ...pool.splice(i, 1)]);
    }
    for (const o of rest) {
      if (pool.length) {
        const n = pool.shift();
        matched.push([o, n]);
        repointed.push([o, n]);
      } else lost.push(o);
    }
    for (const [, n] of matched) used.add(n);
    // As in the hook: the k-th smallest count before against the k-th smallest after.
    for (const kind of GOVERNED) {
      const was = matched.map(([o]) => o.counts[kind]).sort((x, y) => x - y);
      const is = matched.map(([, n]) => n).sort((x, y) => x.counts[kind] - y.counts[kind]);
      const k = is.findIndex((n, i) => n.counts[kind] > was[i]);
      if (k >= 0) weakened.push({ kind, now: is[k] });
    }
  }
  return { lost, weakened, repointed, added: after.filter((a) => !used.has(a)) };
}

const matcherOf = (s) => /\)\s*\.(?:not\.)?(to[A-Z]\w*)\((.*)$/.exec(s);
/** The only rewrites that count as stronger: the new one cannot pass where the old one would fail. */
function stronger(o, n) {
  const a = matcherOf(o.same);
  const b = matcherOf(n.same);
  if (!a || !b || /\.not\./.test(o.same + n.same)) return false;
  if (o.same.replace('expect.soft(', 'expect(') === n.same) return true;
  if (o.same.slice(0, a.index) !== n.same.slice(0, b.index)) return false;
  const text = (s) => /^(['"`])(.*)\1\);?$/.exec(s)?.[2];
  if (a[1] === 'toContainText' && (b[1] === 'toHaveText' || b[1] === 'toContainText')) return !!text(a[2]) && !!text(b[2])?.includes(text(a[2]));
  return /^to(BeDefined|BeTruthy)$/.test(a[1]) && /^to(Be|Equal|StrictEqual)$/.test(b[1]) && !/^(undefined|null|false|0|NaN|''|"")\)/.test(b[2]);
}

/** Pairs each lost assertion with the added one it most likely became. */
function rewrites(lost, added, values) {
  const free = [...added];
  const subject = (a) => a.source.replace(/\)\s*\.(not\.)?to[A-Z][\s\S]*$/, '').replace(/^(return |await )+/, '').replace(/^expect\.soft\(/, 'expect(');
  const take = (o, test) => {
    const i = free.findIndex((n) => test(o, n));
    return i < 0 ? undefined : free.splice(i, 1)[0];
  };
  const found = new Map();
  for (const test of [
    (o, n) => core(o, values[0]) === core(n, values[1]),
    (o, n) => subject(o) === subject(n),
    (o, n) => o.same.split('(')[0] === n.same.split('(')[0] && matcherOf(o.same)?.[1] === matcherOf(n.same)?.[1],
  ]) for (const o of lost) if (!found.has(o)) {
    const n = take(o, test);
    if (n) found.set(o, n);
  }
  return found;
}

/** <s> with the constants it names replaced by their values, so renaming one changes nothing. */
const resolved = (s, values) => values && s.replace(/(?<![\w$.'"])[A-Za-z_$][\w$]*(?:\.[\w$]+)*(?![\w$(])/g, (w) => values.get(w) ?? values.get(w.replace(/^[^.]*\./, '')) ?? w);

/**
 * An assertion without the names in front of its locator: cart.total in a test is this.total in a helper.
 * What it compares with keeps its names: LIMITS.max is not LIMITS.min, and not another object's max.
 */
function core(a, values) {
  const s = readable(resolved(a.exact, values) ?? a.exact).replace(/^(await |return )+/, '').replace(/;$/, '');
  const at = /^expect\b/.test(s) ? s.search(/\)\.(?:not\.)?to[A-Z]\w*\(/) : s.indexOf('(');
  const end = at < 0 ? s.length : at;
  const bare = (t) => t.replace(/(?<![\w$.])(?:[A-Za-z_$][\w$]*\.)+(?=[A-Za-z_$])/g, '');
  if (/^expect\b/.test(s) || at < 0) return bare(s.slice(0, end)) + s.slice(end);
  // expectTotal(cart.total, 98): with more than one argument the first is the locator.
  const [first, ...more] = items(mask(s), at);
  return more.length ? bare(s.slice(0, first[1])) + s.slice(first[1]) : bare(s.slice(0, at)) + s.slice(at);
}
const rose = (now, was) => GOVERNED.find((k) => k !== 'uncalled' && k !== 'loop' && now[k] > was[k]);

/** Where <o> went among <candidates>: the same check, locator included, each used once. how(a) says how, or no. */
function destination(o, candidates, taken, how, values) {
  const a = candidates.find((x) => !taken.has(x) && core(x, values?.[1]) === core(o, values?.[0]) && how(x));
  if (!a) return undefined;
  taken.add(a);
  // A helper is a function nobody is "seen" to run, so that count says nothing here.
  return { path: a.path, line: a.line, how: how(a), worse: rose(a.counts, o.counts) };
}

/** Constants whose assertions still compare with the same value (settled), or do not (open). */
const settled = new Set();
const open = new Set();
const namesIn = (s) => s.match(/[A-Za-z_$][\w$]*/g) ?? [];

// `?? ''` and `|| 0` only satisfy the type checker.
const fallback = (s) => [...mask(s).matchAll(/\|\||\?(?!\.)\??/g)].filter((m) => !/^\s*(''|""|``|0|null|undefined|false|\[\]|\{\})\s*[),;]/.test(s.slice(m.index + m[0].length))).length;
/** Does this code decide something, and the same code without what its locators are given. */
const logic = (s) => /[<>]|[!=]==?|&&|\|\||\?|\.(includes|test|some|every|startsWith|endsWith|match)\s*\(/.test(mask(s).replace(/=>/g, ''));
const unlocated = (s) => s.replace(/\.(?:locator|frameLocator|getBy\w+)\((?:[^()'"`]|'[^']*'|"[^"]*"|`[^`]*`)*\)/g, '.locator()');

function compareScope(before, after, where, label, moved, values) {
  const { lost, weakened, repointed, added } = compare(before, after);
  const taken = new Set();
  const became = rewrites(lost, added, values);
  const gone = [];
  for (const o of lost) {
    const to = moved(o, taken);
    if (to?.worse) report('loosened', to, `${label}: an assertion moved ${to.how}, where ${/^(its|a new) /.test(WHY[to.worse]) ? '' : 'it '}${WHY[to.worse]}`, [o.source]);
    else if (to) note('moved', to, `${label}: an assertion moved ${to.how}`, [o.source]);
    else gone.push(o);
  }
  for (const o of gone) {
    const n = became.get(o);
    const equal = (k) => readable(resolved(o[k], values[0])) === readable(resolved(n[k], values[1]));
    const same = n && (equal('same') || equal('exact'));
    for (const name of namesIn(o.same)) (same ? settled : open).add(name);
    if (same) note('renamed', n, `${label}: a constant changed its name, not its value`, [`- ${o.source}`, `+ ${n.source}`]);
    else if (n && core(o, values[0]) === core(n, values[1])) note('re-pointed', n, `${label}: the same check through another name`, [`- ${o.source}`, `+ ${n.source}`]);
    else if (n && stronger(o, n)) note('stronger', n, `${label}: an assertion got stricter`, [`- ${o.source}`, `+ ${n.source}`]);
    else if (n) report('changed', n, `${label}: an assertion was rewritten`, [`- ${o.source}`, `+ ${n.source}`]);
    else report('removed', where, `${label}: an assertion was removed`, [`- ${o.source}`]);
  }
  for (const [kind, list] of groupBy(weakened, (w) => w.kind)) {
    if (kind === 'skip' && weakened.some((w) => w.kind === 'always')) continue;
    const n = list.length;
    report(kind === 'loop' ? 'in a loop' : 'loosened', list[0].now, `${label}: ${n > 1 ? `${n} assertions: ` : 'an assertion '}${n > 1 ? WHY[kind].replace(/^its /, 'their ') : WHY[kind]}`, list.slice(0, 3).map((w) => w.now.source), kind === 'loop' ? notes : findings);
  }
  for (const [o, n] of [...repointed]) {
    // expect(total === 89).toBe(true): what is compared stands in the argument, not in the matcher.
    const boolean = /\.(toBe\((true|false)\)|toBe(Truthy|Falsy)\()/.test(n.same) && (logic(o.source) || logic(n.source));
    if (o.exact === n.exact || /\.toPass\(/.test(n.same) || !(boolean || fallback(n.source) > fallback(o.source))) continue;
    if (unlocated(readable(resolved(o.exact, values[0]))) === unlocated(readable(resolved(n.exact, values[1])))) continue;
    report('changed', n, `${label}: the condition an assertion checks was rewritten`, [`- ${o.source}`, `+ ${n.source}`]);
    repointed.splice(repointed.indexOf(repointed.find((x) => x[1] === n)), 1);
  }
  for (const [o, n] of repointed) if (o.exact !== n.exact) note('re-pointed', n, `${label}: an assertion checks something else now`, [`- ${o.source}`, `+ ${n.source}`]);
}

// --- expected values ----------------------------------------------------------------------

/** The names an assertion compares with: what is left of a statement once its locator is masked. */
function expectedNames(asserts) {
  const names = new Set();
  for (const { same } of asserts)
    for (const [w] of mask(same.replace(/[\x04-\x07]/g, ' ')).matchAll(/\.?[A-Za-z_$][\w$]*/g)) names.add(w); // .WANT for CartPage.WANT: a class field
  return names;
}
/**
 * Where a compared name gets its value: for (const c of CASES), Object.entries(CASES), data.cases.map((c) => …),
 * const { total } = data, const want = PRICES.max. Adds CASES, data and PRICES to <names>.
 */
function addSources(names, code) {
  const links = [];
  const link = (to, from) => links.push([namesIn(to), namesIn(from).find((n) => !/^(Object|Array|entries|values|keys|from|await)$/.test(n))]);
  for (const [, to, from] of code.matchAll(/\bfor\s*(?:await\s*)?\(\s*(?:const|let|var)\s+([^;()]*?)\s+of\s+([^\n{]*)/g)) link(to, from);
  for (const [, from, to] of code.matchAll(/((?:[A-Za-z_$][\w$]*\.)*(?:Object\s*\.\s*\w+\s*\([^()]*\)|[A-Za-z_$][\w$]*))\s*\.\s*(?:forEach|map|entries)\s*\(\s*(?:async\s*)?\(?([^()=]*)\)?\s*=>/g)) link(to, from);
  for (const [, to, from] of code.matchAll(/\b(?:const|let|var)\s+(\{[^{}=]*\}|\[[^[\]=]*\]|[A-Za-z_$][\w$]*)\s*(?::[^=;\n]*)?=\s*([A-Za-z_$][\w$]*(?:\.[\w$]+|\[[^\]\n]*\])*)\s*(?:;|\n)/g)) link(to, from);
  for (let more = true; more; ) {
    more = false;
    for (const [to, from] of links) if (from && !names.has(from) && to.some((n) => names.has(n))) more = !!names.add(from);
  }
}

const tidy = (s) => unquote(s).replace(/\s+/g, ' ').replace(/,\s*([}\]])/g, '$1').replace(/([[{(])\s+/g, '$1').replace(/\s+([\]})])/g, '$1').trim();
/** <text> from..to without its comments, tidied: the clean text has the same offsets as <code>. */
function piece(file, from, to) {
  file.clean ??= uncomment(file);
  return tidy(file.clean.slice(from, to));
}
/** The source with comments blanked but strings kept. In <code> a comment is blank from its first character. */
function uncomment({ text, code }) {
  let out = '';
  for (let i = 0; i < text.length; ) {
    if (code[i] === ' ' && text[i] === '/' && (text[i + 1] === '/' || text[i + 1] === '*')) {
      const end = text[i + 1] === '/' ? text.indexOf('\n', i) : text.indexOf('*/', i + 2) + 2;
      const stop = end < i + 2 ? text.length : end;
      out += text.slice(i, stop).replace(/[^\n]/g, ' ');
      i = stop;
    } else if ('\'"`/'.includes(code[i])) {
      let end = i + 1;                    // a literal: its inside is blank in <code>, its closing quote is not
      while (end < code.length && (code[end] === ' ' || code[end] === '\n')) end++;
      if (code[end] !== code[i]) end = i; // a division
      out += text.slice(i, end + 1);
      i = end + 1;
    } else out += text[i++];
  }
  return out;
}

const keyOf = (s) => /^['"]?([\w$]+)['"]?\s*:/.exec(s)?.[1];
/** The parts of the array or object literal at <from>: { text, key, value } with <value> the offset of what it holds. */
function parts(file, from) {
  if (!'[{'.includes(file.code[from])) return undefined;
  file.parts ??= new Map();
  if (!file.parts.has(from)) file.parts.set(from, readParts(file, from));
  return file.parts.get(from);
}
function readParts(file, from) {
  return items(file.code, from).map(([a, b]) => {
    const text = piece(file, a, b);
    const key = file.code[from] === '{' ? keyOf(text) : undefined;
    let value = key ? file.code.indexOf(':', a) + 1 : a;
    while (/\s/.test(file.code[value] ?? '')) value++;
    return { text, key, value, end: b };
  }).filter((p) => p.text);
}

/** What a value held that it no longer holds, as [old, new] texts. Adding a row or a field loses nothing. */
function lostValues(b, o, h, n) {
  const typeless = (t) => t?.replace(/ (as const|satisfies [\w<>[\], ]+)$/, '');
  const [was, is] = [typeless(piece(b, o.value, o.end)), n && typeless(piece(h, n.value, n.end))];
  if (was === is) return [];
  const old = parts(b, o.value);
  const now = n && parts(h, n.value);
  // [min, max] and other short plain lists read better whole.
  if (!old || !now || (b.code[o.value] === '[' && old.every((p) => p.text.length < 30 && !'[{'.includes(b.code[p.value])))) return [[was, is]];
  const equal = groupBy(now, (q) => q.text);
  const kept = new Set();
  const rest = old.filter((p) => {
    const q = equal.get(p.text)?.pop();
    if (q) kept.add(q);
    return !q;
  });
  const free = now.filter((q) => !kept.has(q));
  // Matching rows by likeness takes rows times rows; so many changed at once are one change to look at.
  if (rest.length * free.length > 40_000) return [[`${rest.length} of ${old.length} rows`, undefined]];
  return rest.flatMap((p) => {
    // The row it became: the same key, or the row that shares most of its fields.
    const share = (q) => {
      const mine = parts(b, p.value)?.map((x) => x.text) ?? [];
      return mine.length ? mine.filter((t) => parts(h, q.value)?.some((x) => x.text === t)).length / mine.length : 0;
    };
    const q = p.key ? free.find((x) => x.key === p.key) : free.map((x) => [share(x), x]).filter(([x]) => x >= 0.5).sort((x, y) => y[0] - x[0])[0]?.[1];
    if (!q) return [[p.text, undefined]];
    free.splice(free.indexOf(q), 1);
    const inner = lostValues(b, p, h, q);
    return p.key ? inner.map(([x, y]) => [`${p.key}: ${x}`, y && `${p.key}: ${y}`]) : inner;
  });
}

/** What an oracle module holds outside its constants (a function, an enum, export default), as statements. */
function restOf(file) {
  let text = uncomment(file).replace(/\bimport\b[^;'"]*['"][^'"\n]*['"]/g, (m) => m.replace(/[^\n]/g, ' '));
  for (const v of variables(file.code)) text = text.slice(0, v.start) + text.slice(v.start, v.end).replace(/[^\n]/g, ' ') + text.slice(v.end);
  const code = mask(text);
  const found = [];
  for (let at = 0, i = 0, depth = 0; i <= text.length; i++) {
    if ('([{'.includes(code[i] ?? ' ')) depth++;
    else if (')]}'.includes(code[i] ?? ' ')) depth--;
    if (i < text.length && (depth > 0 || code[i] !== '\n')) continue;
    const lines = text.slice(at, i).split('\n').map((l) => tidy(l).replace(/,$/, '')).filter(Boolean);
    if (/\w/.test(lines.join('')) && !/^(export (type|interface|\*|\{)|export$|type |interface )/.test(lines[0])) found.push({ lines, text: tidy(lines.join(' ')).replace(/, ?/g, ' ') });
    at = i;
  }
  return found;
}

/** Is <value> in <text>, and not as a part of a longer word or number (890 in 1890)? */
function holdsWhole(text, value) {
  for (let i = text.indexOf(value); i >= 0; i = text.indexOf(value, i + 1))
    if (!(/^\w/.test(value) && /[\w.]/.test(text[i - 1] ?? '')) && !(/\w$/.test(value) && /\w/.test(text[i + value.length] ?? ''))) return true;
  return false;
}

function compareValues(b, h, relevant, where, texts, constants) {
  const oracle = ORACLE.test(b.path);
  if (!h && oracle) return note('expected value', where, 'the oracle module was deleted; whatever still imports it no longer compiles');
  if (oracle) {
    // Re-wrapped, or only added to: the statement or each of its lines is still there.
    const now = restOf(h);
    const lines = now.flatMap((x) => x.lines);
    const lost = restOf(b).filter((x) => !now.some((y) => y.text === x.text)).flatMap((x) => x.lines.filter((l) => !lines.includes(l)));
    const grown = restOf(b).filter((x) => !now.some((y) => y.text === x.text));
    if (!lost.length && grown.length) note('expected value', where, 'code was added inside a statement of the oracle module', grown.slice(0, 3).map((x) => x.text));
    if (lost.length) report('expected value', where, 'code of the oracle module changed or was removed', lost.slice(0, 5).map((l) => `- ${l}`));
  }
  const now = groupBy(h ? variables(h.code) : [], (v) => v.name);
  const fixedHere = fixedNames(b);
  // test(row.name, …) or test(`… ${row.name}`, …): that field names the test, it is not compared.
  const titles = [...b.text.matchAll(/\b(?:test|it)\s*\(\s*(?:[\w$]+\.(\w+)|`[^`]*`)/g)].flatMap(([t, k]) => (k ? [k] : [...t.matchAll(/\$\{[\w$]+\.(\w+)\}/g)].map(([, x]) => x)));
  const isTitle = ([x]) => titles.includes(keyOf(x));
  for (const [name, olds] of groupBy(variables(b.code), (v) => v.name)) {
    if (!oracle && !relevant(name) && !(olds.some((o) => o.field) && relevant(`.${name}`))) continue;
    const news = [...(now.get(name) ?? [])];
    for (const o of olds) {
      if (!o.constant && !oracle) continue; // a counter's start value
      const literal = '[{'.includes(b.code[o.value]);
      if (!literal && !oracle && !isFixed(b.text, b.code, o.value, o.end, fixedHere)) continue;
      const i = Math.max(0, news.findIndex((n) => !lostValues(b, o, h, n).filter((x) => !isTitle(x)).length));
      const [n] = news.splice(i, 1);
      const lost = lostValues(b, o, h, n).filter((x) => !isTitle(x));
      if (!lost.length) continue;
      const at = { path: where.path, line: n?.line ?? 1 };
      // A constant that is gone, but whose value the changed code still holds, was inlined or renamed.
      const value = piece(b, o.value, o.end);
      const moved = !n && constants?.get(name);
      const alone = (text) => [{ text, code: mask(text) }, { value: 0, end: text.length }];
      // `as const`, or a field more, is still the same value.
      if (moved && !lostValues(...alone(value), ...alone(moved)).length) continue;
      if (moved) {
        report('expected value', at, `${name}: an expected value changed on its way to another file`, [`- ${value}`, `+ ${moved}`]);
        continue;
      }
      if (!n && value.length > 2 && holdsWhole(texts(), value)) continue;
      // Moved to a module this file imports, or every assertion that named it still compares with the same.
      if (!n && (constants?.get(name) === value || (settled.has(name) && !open.has(name)))) continue;
      const known = groupBy(variables(b.code), (v) => v.name);
      if (!n && h && variables(h.code).some((v) => !known.has(v.name) && piece(h, v.value, v.end) === value)) continue;
      report('expected value', at, `${name}: an expected value ${n ? 'changed' : 'was removed'}`,
        lost.slice(0, 5).flatMap(([x, y]) => (y ? [`- ${x}`, `+ ${y}`] : [`- ${x}`])));
    }
  }
}

// --- helpers that stopped looking ----------------------------------------------------------

/** Is <v> assigned or filled again before the offset <until>? */
function changedLater(file, v, until) {
  // let raw = '' is filled in later; a let nobody assigns again is a constant.
  const set = !v.constant && new RegExp(`(?<![\\w$.])${escaped(v.name)}\\s*(?:(?:<<|>>>?|\\*\\*|&&|\\|\\||\\?\\?|[-+*/%&|^])?=(?![=>])|\\+\\+|--)`).test(file.code.slice(v.end, until));
  // const seen = []; … seen.push(x), got.total = x: filled in later.
  const id = escaped(v.name);
  const filled = new RegExp(`(?<![\\w$.])${id}(?:\\.(?:push|unshift|splice|set|add|append)\\s*\\(|(?:\\.[\\w$]+|\\[[^\\]\\n]*\\])+\\s*[-+*/]?=(?![=>]))|Object\\.assign\\(\\s*${id}\\b`).test(file.code.slice(v.end, until));
  return set || filled;
}

/** Names that hold a constant: top-level literals, and what is imported from an oracle module or in CAPITALS. */
function fixedNames(file) {
  if (file.fixed) return file.fixed;
  const names = (file.fixed = new Set());
  for (const m of file.code.matchAll(/\bimport\s+(?:type\s+)?([^;'"]*?)\s*from\s*(['"])/g)) {
    const from = file.text.slice(m.index + m[0].length, file.code.indexOf(m[2], m.index + m[0].length));
    for (const [w] of m[1].matchAll(/[A-Za-z_$][\w$]*/g)) if (/\.oracle(\.[cm]?[jt]s)?$/.test(from) || /^[A-Z][A-Z0-9_]+$/.test(w)) names.add(w);
  }
  for (const v of variables(file.code)) if (v.top && isFixed(file.text, file.code, v.value, v.end, names) && !changedLater(file, v)) names.add(v.name);
  return names;
}

/** Every declaration of one scope (which ends at the offset <until>) in order, with whether its value is fixed there, and the names fixed after it. */
function declarations(file, inside, until, names = new Set(fixedNames(file))) {
  file.vars ??= [...variables(file.code), ...destructured(file.code)].sort((a, b) => a.value - b.value);
  const own = file.vars.filter(inside);
  const found = own.map((v) => {
    const later = changedLater(file, v, until);
    const fixed = !later && isFixed(file.text, file.code, v.value + (/^await\s+/.exec(file.code.slice(v.value, v.end))?.[0].length ?? 0), v.end, names, true);
    if (fixed) names.add(v.name);
    else names.delete(v.name);
    return { ...v, fixed };
  });
  return { found, names };
}

/** The returns of a function: [text, does it depend on nothing the function reads]. */
function returnsOf(file, fn) {
  const [from, to] = fn.body;
  const start = new Set([...fixedNames(file)].filter((n) => !fn.params.includes(n)));
  const { names } = declarations(file, (v) => from <= v.value && v.value < to, to, start);
  // A fixture hands its value over with use(…).
  const uses = fn.params.includes('use')
    ? [...file.code.slice(from, to).matchAll(/(?<![\w$.])use\s*\(/g)].map((m) => items(file.code, from + m.index + m[0].length - 1)[0]).filter(([a, b]) => file.code.slice(a, b).trim())
    : [];
  return [...(uses.length ? uses : returned(file.code, fn))].map(([a, b]) => {
    // A custom matcher answers with { pass, message }: only pass decides.
    const pass = parts(file, a)?.find((x) => x.key === 'pass');
    return pass ? [pass.value, pass.end] : [a + (/^await\s+/.exec(file.code.slice(a, b))?.[0].length ?? 0), b];
  }).map(([a, b]) => ({ text: piece(file, a, b), fixed: isFixed(file.text, file.code, a, b, names, true) }));
}
const EMPTY = /^(null|undefined|false|true|0|-1|NaN|''|""|``|\[\]|\{\}|)$/;

/** The functions of a file with what they are now. Two classes may each have an amount(): equal bodies first, then in order. */
function pairFunctions(b, h, alias) {
  const now = groupBy(h.fns, (f) => f.name);
  const pairs = [];
  for (const [name, olds] of groupBy(b.fns, (f) => alias.get(f.name) ?? f.name)) {
    const free = [...(now.get(name) ?? [])];
    const rest = olds.filter((o) => {
      const i = free.findIndex((n) => piece(h, ...n.body) === piece(b, ...o.body));
      if (i >= 0) pairs.push([o, ...free.splice(i, 1)]);
      return i < 0;
    });
    rest.forEach((o, i) => free[i] && pairs.push([o, free[i]]));
  }
  return pairs;
}

function compareHelpers(b, h, alias) {
  for (const [o, n] of pairFunctions(b, h, alias)) {
    const { name } = n;
    if (piece(b, ...o.body) === piece(h, ...n.body)) continue;
    const was = returnsOf(b, o);
    const is = returnsOf(h, n);
    const at = { path: h.path, line: n.line };
    const fixed = is.filter((r) => r.fixed && !was.some((w) => w.fixed && w.text === r.text));
    if (!fixed.length || !was.some((r) => !r.fixed)) continue;
    if (is.every((r) => r.fixed)) report('helper', at, `${name}() returns a fixed value now, whatever the page shows`, fixed.slice(0, 3).map((r) => `+ return ${r.text}`));
    else if (fixed.some((r) => !EMPTY.test(r.text))) note('helper', at, `${name}() can return a fixed value now`, fixed.slice(0, 3).map((r) => `+ return ${r.text}`));
  }
}

/**
 * const got = await …, then expect(got): the variable an assertion checks is part of the check. Compared
 * inside one test or function (inOld and inNew say which lines), because every test has its `total`.
 */
function compareSubjects(b, h, inOld, inNew, checked) {
  const end = (f, inside) => {
    const lines = (f.lines ??= f.code.split('\n'));
    let n = lines.length;
    while (n > 1 && !inside(n)) n--;
    f.starts ??= lines.reduce((all, l) => (all.push(all[all.length - 1] + l.length + 1), all), [0]);
    return f.starts[n];
  };
  const own = (f, inside) => groupBy(declarations(f, (v) => inside(v.line), end(f, inside)).found.filter((v) => checked.has(v.name)), (v) => v.name);
  const now = own(h, inNew);
  for (const [name, all] of own(b, inOld)) {
    const news = (now.get(name) ?? []).map((n) => [n, piece(h, n.value, n.end)]);
    const olds = all.map((o) => [o, piece(b, o.value, o.end)]);
    const pairs = [];
    const rest = olds.filter(([o, t]) => {
      const i = news.findIndex(([, x]) => x === t);
      if (i >= 0) pairs.push([o, t, ...news.splice(i, 1)[0]]);
      return i < 0;
    });
    rest.forEach(([o, t], i) => news[i] && pairs.push([o, t, ...news[i]]));
    for (const [o, was, n, is] of pairs) {
      const at = { path: h.path, line: n.line };
      if (n.fixed && !o.fixed)
        report('changed', at, `${name}: an assertion checks a fixed value now, whatever the page shows`, was === is ? [`  ${is}`] : [`- ${was}`, `+ ${is}`]);
      else if (unlocated(was) !== unlocated(is) && !'[{'.includes(b.code[o.value])
        && (/[<>]|[!=]==?|&&|\|\|/.test(untyped(mask(was))) || fallback(`${is};`) > fallback(`${was};`)))
        report('changed', at, `${name}: the condition an assertion checks was rewritten`, [`- ${was}`, `+ ${is}`]);
    }
  }
}

// --- the spec's oracle --------------------------------------------------------------------

/** The code a test runs on, its own and what it imports, as one comment-free text. */
const corpus = (side, path) => [...new Set([path, ...side.imports(path)])].map((p) => side.file(p)).map((f) => piece(f, 0, f.text.length)).join('\n');
const plain = (s) => s.replace(/\\(?=[^\w\s]|[dwsb])/g, '').replace(/\s+/g, ' ');

/** The oracle values of a spec that its test does not hold, as `key: value`. */
function unmatched(side, spec, keys) {
  const test = spec.replace(/^specs\//, 'tests/').replace(/\.md$/, '.spec.ts');
  const text = side.tree.text(side.name, spec);
  if (text === undefined || !side.file(test)) return undefined;
  const all = plain(corpus(side, test));
  return { test, all, missing: missingFrom(all, text, keys), ids: new Set(pinned(text, keys).map((v) => v.id)) };
}
/** Every value a spec pins, one by one, named `key: value`. */
const pinned = (spec, keys) => oracleItems(spec, keys).flatMap(({ key, line, values }) => values.map((value) => ({ id: `${key}: ${JSON.stringify(value)}`, key, line, value })));
/** What <all> does not hold of them. */
function missingFrom(all, text, keys) {
  const numbers = new Set([...all.matchAll(/\d[\d_]*(?:\.\d+)?/g)].map(([n]) => Number(n.replace(/_/g, ''))));
  // `Cart (${n})` holds "Cart (2)": what a template computes matches anything, if enough of it is fixed.
  const templates = [...all.matchAll(/`((?:[^`$]|\$(?!\{)|\$\{[^{}`]*\})*)`/g)].map(([, t]) => t.split(/\$\{[^{}]*\}/))
    .filter((t) => t.length > 1 && t.join('').replace(/\W/g, '').length > 2);
  // The fixed parts, in order. Not a regex: many `${}` in a row would make one backtrack for minutes.
  const fits = (t, v) => t.reduce((at, part) => (at < 0 || v.indexOf(part, at) < 0 ? -1 : v.indexOf(part, at) + part.length), 0) >= 0;
  const holds = (v) => all.includes(plain(v)) || templates.some((t) => fits(t, plain(v)));
  const missing = new Map();
  for (const { id, key, line, value: v } of pinned(text, keys)) {
    const there = (n) => numbers.has(Math.abs(n));
    // A narrow range is often compiled from its middle: 247.00 for [246.99, 247.01].
    const found = Array.isArray(v) ? v.every(there) || there(Number(((v[0] + v[1]) / 2).toFixed(6))) : typeof v === 'number' ? there(v) : holds(v);
    if (!found) missing.set(id, { line, key });
  }
  return missing;
}

function compareOracle(base, head, changed) {
  // From the merge base: a branch must not be able to switch the check off by editing the list.
  const own = run('git', ['cat-file', 'blob', `${base.tree.sha}:./scripts/oracle-keys.txt`]);
  const listed = own.ok ? oracleKeys(own.out) : [];
  const keys = listed.length ? listed : oracleKeys(readFileSync(join(PLUGIN, 'templates/scripts/oracle-keys.txt'), 'utf8'));
  for (const spec of head.tree.inHead) {
    if (!SPEC.test(spec)) continue;
    const now = unmatched(head, spec, keys);
    if (!now?.missing.size) continue;
    // Only what this branch did: a value the test already lacked for the same oracle is not news.
    const was = unmatched(base, changed.get(spec) ?? spec, keys);
    const fresh = [...now.missing].filter(([v]) => !was?.missing.has(v));
    // Certain: the test held the value and lost it, or the spec left a value the test still holds. Else
    // the test may compute it (89 + 89 + 69) or write it another way, and that is only worth a look.
    const had = was && missingFrom(was.all, head.tree.text('head', spec), keys);
    const left = was && pinned(base.tree.text('base', changed.get(spec) ?? spec), keys).filter((v) => !was.missing.has(v.id) && !now.ids.has(v.id));
    const sure = ([v, m]) => had && (!had.has(v) || (was.all === now.all && left.some((o) => o.key === m.key)));
    for (const [list, into] of [[fresh.filter(sure), findings], [fresh.filter((f) => !sure(f)), notes]])
      if (list.length) report('spec oracle', { path: spec, line: list[0][1].line }, `${now.test} does not hold ${list.length > 1 ? `${list.length} values` : 'a value'} of this spec's oracle${into === notes ? ' (it may compute it)' : ''}`, list.slice(0, 8).map(([v]) => v), into);
  }
}

// --- the whole comparison -----------------------------------------------------------------

function compareTrees(tree) {
  const base = new Side(tree, 'base');
  const head = new Side(tree, 'head');
  // One list for both sides: a helper that lost its expect is still called.
  base.also = head.also = [...new Set([...base.asserting, ...head.asserting])];
  const code = tree.changes.filter((c) => CODE.test(c.before ?? c.after) || CODE.test(c.after ?? c.before));
  const renamed = new Map(tree.changes.filter((c) => c.before && c.after).map((c) => [c.before, c.after]));
  const was = new Map(code.filter((c) => c.before).map((c) => [c.before, base.assertions(c.before)]));
  // A helper with a new name and the same body: its calls and what it holds are read under the new name.
  const alias = new Map();
  for (const c of code) {
    const [b, h] = [base.file(c.before), head.file(c.after)];
    if (!b || !h) continue;
    const fresh = h.fns.filter((f) => !b.fns.some((x) => x.name === f.name));
    for (const f of b.fns) if (!head.index.has(f.name)) {
      const same = fresh.find((x) => piece(h, ...x.body) === piece(b, ...f.body));
      if (same) alias.set(f.name, same.name);
    }
  }
  if (alias.size) for (const a of [...was.values()].flatMap((f) => [...f.loose, ...f.tests.flatMap((t) => t.asserts)]))
    for (const k of ['same', 'exact']) a[k] = a[k].replace(/[A-Za-z_$][\w$]*(?=\()/g, (w) => alias.get(w) ?? w);
  const is = new Map(code.filter((c) => c.after).map((c) => [c.after, head.assertions(c.after)]));
  const flat = (m, k) => [...m.values()].flatMap((f) => f[k]);

  for (const c of tree.changes) {
    if (!c.before || !BASELINE.test(c.before)) continue;
    if (!c.after) report('baseline', { path: c.before }, 'a snapshot baseline was deleted');
    else if (!c.same) report('baseline', { path: c.after }, 'a snapshot baseline changed: it is the expected value of its test');
  }

  // Tests.
  const { pairs, deleted } = pairTests(flat(was, 'tests'), flat(is, 'tests'), renamed);
  for (const t of deleted) {
    const at = renamed.get(t.path) ?? t.path;
    const n = t.asserts.length;
    const parkedFile = at !== t.path && !runs(at) && runs(t.path);
    report('deleted test', { path: at, line: tree.inHead.has(at) ? 1 : t.line }, `${named(t)}: ${parkedFile ? `${t.path} was renamed, and Playwright does not run a file of this name: ` : ''}the test is gone, with ${n} assertion${n === 1 ? '' : 's'}`, t.asserts.slice(0, 3).map((a) => `- ${a.source}`));
  }
  const parkedBefore = groupBy(flat(was, 'parked'), (p) => `${p.marker} ${p.title}`);
  const newlyParked = flat(is, 'parked').filter((p) => !parkedBefore.get(`${p.marker} ${p.title}`)?.pop());
  // The same marker on a test that only changed its name is not new.
  const old = [...parkedBefore.values()].flat();
  const parked = newlyParked.filter((p) => {
    const pair = pairs.find(([, a]) => named(a) === p.title);
    const i = pair ? old.findIndex((o) => o.marker === p.marker && o.title === named(pair[0])) : -1;
    if (i >= 0) old.splice(i, 1);
    return i < 0;
  });
  const ONLY = /(?<![\w$])(?:test|it|setup|describe)(?:\s*\.\s*\w+)*\s*\.\s*only\s*\(/g;
  for (const path of is.keys()) {
    const f = head.file(path);
    const now = [...(f?.code ?? '').matchAll(ONLY)];
    const before = (base.file([...renamed].find(([, a]) => a === path)?.[0] ?? path)?.code ?? '').match(ONLY)?.length ?? 0;
    if (now.length > before) report('parked', { path, line: f.code.slice(0, now[0].index).split('\n').length }, 'an .only was added: every test without it is not run');
  }
  for (const p of parked) report('parked', p, `${p.title}: ${p.marker} was added, ${p.bug === '-' ? 'with no bugs/ file named' : `for ${p.bug}`}`);
  const parks = (t) => parked.some((p) => p.path === t.path && (p.title === 'every test in the file' || `${named(t)} > `.startsWith(`${p.title} > `)));

  // An assertion that left a test for a helper the test still reaches has only moved.
  const added = groupBy(flat(is, 'loose'), (a) => a.same);
  // What the same function held before is not newly there.
  for (const a of flat(was, 'loose')) {
    const at = renamed.get(a.path) ?? a.path;
    const list = added.get(a.same) ?? [];
    const i = list.findIndex((x) => x.path === at && head.enclosing(at, x.line) === (alias.get(base.enclosing(a.path, a.line)) ?? base.enclosing(a.path, a.line)));
    if (i >= 0) list.splice(i, 1);
  }
  const reachedBy = new Map();
  const reach = (test) => {
    if (!reachedBy.has(test)) reachedBy.set(test, head.reaches(head.lines(test.path, test.line, test.end)));
    return reachedBy.get(test);
  };
  /** What governs the call through which a test runs the helper <fn>: the best call, or undefined. */
  const callOf = (test, fn) => {
    const calls = head.calls(test.path).filter((c) => test.line <= c.line && c.line <= test.end);
    const through = calls.filter((c) => namesIn(c.source).some((n) => n === fn || head.reaches(n).has(fn)));
    // An async helper called without await has not finished when the test ends.
    const late = (c) => /^(void )?(?:[\w$]+\.)*[\w$]+\(/.test(c.source) && head.index.get(namesIn(c.source.split('(')[0]).pop())?.some((f) => f.async)
      && !/[[,(>]\s*$/.test(head.lines(test.path, test.line, c.line).split(c.source.split('(')[0])[0]);
    return through.filter((c) => !late(c)).sort((x, y) => GOVERNED.reduce((n, k) => n + x.counts[k] - y.counts[k], 0))[0];
  };
  const intoHelper = (test, values) => (o, taken) => {
    const enclosing = (a) => head.enclosing(a.path, a.line);
    let call;
    const to = destination(o, added.get(o.same) ?? [], taken, (a) => {
      const fn = enclosing(a);
      if (!fn || !reach(test).has(fn) || !(call = callOf(test, fn))) return false;
      return `into ${fn}()`;
    }, values);
    if (to) to.worse ??= rose(call.counts, o.counts);
    return to;
  };
  for (const [b, a] of pairs) {
    if (parks(a)) for (const x of a.asserts) x.counts.skip = x.counts.always = 0;   // reported once, above
    compareScope(b.asserts, a.asserts, a, named(a), intoHelper(a, [base.constants(b.path), head.constants(a.path)]), [base.constants(b.path), head.constants(a.path)]);
  }

  // Helpers, page objects, fixtures, and what a spec holds outside its tests.
  const gained = new Map(pairs.map(([b, a]) => [a, compare(b.asserts, a.asserts).added.map((x) => x.same)]));
  const gone = new Set();
  for (const [path, f] of was) {
    const to = renamed.get(path) ?? path;
    const after = is.get(to)?.loose ?? [];
    const elsewhere = (o) => {
      // To another file, or into a helper of its own that the function calls.
      const from = base.enclosing(path, o.line);
      const own = head.file(to)?.fns.find((f2) => f2.name === from);
      const calls = own ? head.reaches(head.file(to).code.slice(...own.body)) : new Set();
      const users = pairs.filter(([b]) => from && base.reaches(base.lines(b.path, b.line, b.end)).has(from));
      const a = destination(o, added.get(o.same) ?? [], gone, (x) => {
        const fn = head.enclosing(x.path, x.line);
        if (x.path === to) return fn !== from && calls.has(fn) && `into ${fn}()`;
        // Whoever ran it before has to run it still.
        const still = !from || fn === from || calls.has(fn) || (users.length && users.every(([, t]) => reach(t).has(fn)));
        return still && `to ${x.path}`;
      }, [base.constants(path), head.constants(to)]);
      if (a) return a;
      // Inlined: every test that ran the helper has the assertion itself now.
      if (users.length && users.every(([, t]) => gained.get(t).includes(o.same)) && !head.index.has(from)) return { path: users[0][1].path, line: users[0][1].line, how: 'into the tests that used it' };
      return undefined;
    };
    // By function, so an assertion cannot leave one helper and turn up in another unseen.
    const scope = (side, p) => (a) => side.enclosing(p, a.line) ?? '';
    const news = groupBy(after, scope(head, to));
    for (const [fn, list] of groupBy(f.loose, (a) => alias.get(scope(base, path)(a)) ?? scope(base, path)(a))) {
      const now = news.get(fn) ?? [];
      const line = head.file(to)?.fns.find((x) => x.name === fn)?.line ?? now[0]?.line ?? 1;
      const at = head.file(to) ? { path: to, line } : { path, line: list[0].line };
      compareScope(list, now, at, fn ? `${fn}()` : 'outside the tests', elsewhere, [base.constants(path), head.constants(to)]);
    }
  }

  // Expected values, and helpers that return them.
  const names = expectedNames([...flat(was, 'loose'), ...flat(was, 'tests').flatMap((t) => t.asserts)]);
  for (const path of was.keys()) addSources(names, base.file(path)?.code ?? '');
  // expect(got): what stands between the page and the assertion.
  const checked = new Set([...flat(was, 'loose'), ...flat(was, 'tests').flatMap((t) => t.asserts)].flatMap((a) => /\bexpect(?:\.soft)?\(\s*([A-Za-z_$][\w$]*)\s*[,).![?]/.exec(a.source)?.[1] ?? []));
  for (const [b, a] of pairs) compareSubjects(base.file(b.path), head.file(a.path), (l) => b.line <= l && l <= b.end, (l) => a.line <= l && l <= a.end, checked);
  let joined;
  const texts = () => (joined ??= [...is.keys()].map((p) => head.file(p)).map((f) => piece(f, 0, f.text.length)).join('\n'));
  let everywhere;
  const usedAnywhere = (name) => {
    if (names.has(name)) return true;
    if (!everywhere) {
      everywhere = new Set();
      for (const p of base.code()) if (!was.has(p) && /\bexpect/.test(base.file(p)?.code ?? '')) {
        const f = base.assertions(p);
        const own = expectedNames([...f.loose, ...f.tests.flatMap((t) => t.asserts)]);
        addSources(own, base.file(p).code);
        for (const n of own) everywhere.add(n);
      }
    }
    return everywhere.has(name);
  };
  for (const { before, after } of code) {
    const b = base.file(before);
    const h = head.file(after);
    if (!b) continue;
    // A deleted test file's own constants went with its tests, which are reported already.
    if (h || !TEST.test(before)) compareValues(b, h, TEST.test(before) ? (n) => names.has(n) : usedAnywhere, { path: h ? after : before }, texts, h && head.constants(after));
    if (h) compareHelpers(b, h, alias);
    if (h) {
      const fns = pairFunctions(b, h, alias);
      const [bt, ht] = [was.get(before).tests, is.get(after).tests].map((tests) => tests.map((t) => [t.line, t.end]));
      const within = (ranges) => (line) => ranges.some(([x, y]) => x <= line && line <= y);
      for (const [o, n] of fns) if (!within(bt)(o.line)) compareSubjects(b, h, within([[o.line, o.endLine]]), within([[n.line, n.endLine]]), checked);
      // And the rest of the file: beforeEach, a describe.
      const [bf, hf] = [b, h].map((f) => f.fns.map((x) => [x.line, x.endLine]));
      compareSubjects(b, h, (l) => !within(bt)(l) && !within(bf)(l), (l) => !within(ht)(l) && !within(hf)(l), checked);
    }
  }

  for (const c of tree.changes) {
    if (!c.before || !DATA.test(c.before)) continue;
    // import data from './expected.json': its values are expected ones when an assertion compares with data.
    const file = escaped(posix.basename(c.before));
    const from = new RegExp(`(?:import\\s+([^;'"]*?)\\s*from\\s*|(?:const|let|var)\\s+([^;=]*?)=[^;\\n]*)(?:require\\()?['"][^'"]*${file}['"]`, 'g');
    const bound = base.code().flatMap((p) => [...(base.file(p)?.text ?? '').matchAll(from)]).flatMap(([, x, y]) => (x ?? y).match(/[A-Za-z_$][\w$]*/g) ?? []);
    if (!bound.some((n) => n !== 'as' && usedAnywhere(n))) continue;
    const [b, h] = [tree.data(base.name, c.before), tree.data(head.name, c.after)];
    const lost = b && lostValues(b, b, h, h);
    if (lost?.length) report('expected value', { path: c.after ?? c.before }, 'an expected value changed or was removed', lost.slice(0, 5).flatMap(([x, y]) => (y ? [`- ${x}`, `+ ${y}`] : [`- ${x}`])));
  }

  compareOracle(base, head, new Map([...renamed].map(([b, a]) => [a, b])));
  return tree.changes.length;
}

// --- output -------------------------------------------------------------------------------

// The text comes from the branch under review: nothing in it may move the cursor or start a command.
// eslint-disable-next-line no-control-regex
const safe = (s) => s.replace(/[\x00-\x1f\x7f-\x9f\u2028\u2029\u202a-\u202e\u2066-\u2069]/g, ' ');

function render(base, files) {
  const out = [`assertion-diff: ${files} changed file${files === 1 ? '' : 's'} against ${base.ref} (${base.sha.slice(0, 8)})`];
  const section = (title, list) => {
    if (!list.length) return;
    out.push('', `${title}: ${list.length}`);
    for (const [path, all] of groupBy(list, (f) => f.path)) {
      out.push('', `  ${safe(path)}`);
      for (const f of all) {
        out.push(`    ${f.line}  [${f.kind}] ${safe(short(f.what, 300))}`);
        for (const d of f.details) out.push(`          ${safe(d)}`);
      }
    }
  };
  section('WARNINGS', findings);
  section('NOTES (probably fine, worth a look)', notes);
  out.push('', findings.length
    ? `RESULT: ${findings.length} warning${findings.length === 1 ? '' : 's'}. Each needs a reason a human accepts: a wanted contract change, or a weakened test.`
    : 'RESULT: no assertion was removed or loosened, and no test was deleted or parked.');
  return out.join('\n');
}

function main() {
  const args = process.argv.slice(2);
  let asked;
  let github = false;
  while (args.length) {
    const a = args.shift();
    if (a === '--github') github = true;
    else if (a === '--base' && args[0]) asked = args.shift();
    else {
      console.error('usage: node assertion-diff.mjs [--base <ref>] [--github]');
      process.exit(2);
    }
  }
  const base = mergeBase(asked);
  const text = render(base, compareTrees(new Tree(base.sha)));
  if (!github) return console.log(text);
  // Annotations only on stdout: a runner also reads commands out of ordinary log lines.
  const esc = (s) => s.replace(/%/g, '%25').replace(/\r/g, '%0D').replace(/\n/g, '%0A');
  const prop = (s) => esc(s).replace(/:/g, '%3A').replace(/,/g, '%2C');
  const root = git('rev-parse', '--show-prefix').trim();
  for (const f of findings) console.log(`::warning file=${prop(safe(root + f.path))},line=${f.line},title=${prop(`assertion-diff: ${f.kind}`)}::${esc(safe(f.what) + f.details.map((d) => `\n${safe(d)}`).join(''))}`);
  console.log(`assertion-diff: ${findings.length} warning(s), ${notes.length} note(s). The full report is in the job summary.`);
  const fence = '`'.repeat(Math.max(3, ...[...text.matchAll(/`+/g)].map(([t]) => t.length + 1)));
  if (process.env.GITHUB_STEP_SUMMARY) appendFileSync(process.env.GITHUB_STEP_SUMMARY, `## Assertion diff\n\n${fence}text\n${Buffer.from(text).subarray(0, 900_000).toString()}\n${fence}\n`);
}

try {
  main();
} catch (e) {
  refuse(`it failed on this input: ${e.message}`);
}
