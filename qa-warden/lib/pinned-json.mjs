#!/usr/bin/env node
// pinned-json.mjs — package.json and package-lock.json are shared files: the toolkit pins some keys,
// the user adds their own (a dependency, an npm script). This is the one place that knows which is
// which. doctor Check 9 (detection) and bin/qa-scaffold --resync (repair) both ask it, so a file
// doctor calls current is one resync leaves alone, and the reverse (M-8, manifests/resync-set.txt).
//
//   node pinned-json.mjs diff  <templates-dir> <project-dir> package.json|package-lock.json
//        exit 0 current; 3 drifted, stdout names what; 4 cannot be judged, stdout says why
//   node pinned-json.mjs merge <templates-dir> <project-dir> package.json|package-lock.json
//        exit 0, stdout is the repaired file; 4 cannot be repaired, stdout says why
//   node pinned-json.mjs playwright <templates-dir> <project-dir>
//        stdout "<old> <new>" when repairing the project changes its Playwright version, else nothing
//   node pinned-json.mjs unlocked <templates-dir> <project-dir>
//        stdout the dependencies package.json declares and package-lock.json has no entry for
//   node pinned-json.mjs missing <templates-dir> <project-dir>
//        before the first init of a project with its own package.json: stdout one npm command that adds
//        the toolkit packages it lacks, else nothing; 3 when the project's own versions rule that out,
//        stdout names them; 4 package.json cannot be read, stdout says why
// Any other exit code is a crash. It never writes a file. Plugin-only; no dependencies.
//
// package.json — every leaf of the template is pinned, except the project's identity (IDENTITY).
// Anything else is the user's and is neither reported nor changed. A pin the toolkit stopped
// shipping therefore stays in the project: it cannot be told from one the user added.
//
// package-lock.json — pinned: the versions the template locks, and the ranges its root entry
// declares. Versions, not bytes: adding any dependency rewrites the file, and npm drops two
// `"peer": true` lines from the shipped one, so a byte compare would report every project and, now
// that backups are never overwritten, leave a new one on each resync. A package the user declares
// or overrides is theirs even when the template locks another version of it.
// Merge package.json first: the lockfile is built to match the one in <project-dir>.
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { isDeepStrictEqual } from "node:util";

const IDENTITY = ["name", "version", "description"];
const SECTIONS = ["dependencies", "devDependencies", "optionalDependencies", "peerDependencies"];

const [cmd, templatesDir, projectDir, rel] = process.argv.slice(2);
const isObject = (v) => v !== null && typeof v === "object" && !Array.isArray(v);
const has = (o, k) => isObject(o) && Object.hasOwn(o, k);

/** Print <text> and end with <code>. The code is set, not forced, so a piped stdout is flushed. */
class Done extends Error {}
function finish(code, text) {
  if (text) process.stdout.write(text);
  process.exitCode = code;
  throw new Done();
}

/** The object in <dir>/<file>; undefined when it is missing or holds no JSON object. */
function read(dir, file) {
  try {
    const value = JSON.parse(readFileSync(join(dir, file), "utf8").replace(/^\uFEFF/, ""));
    return isObject(value) ? value : undefined;
  } catch {
    return undefined;
  }
}

// --- package.json ----------------------------------------------------------------------------

function pinnedKeys(template) {
  const pinned = { ...template };
  for (const key of IDENTITY) delete pinned[key];
  return pinned;
}

/** Dotted paths of the template's leaves whose value in <project> differs. */
function driftedKeys(template, project, prefix = "") {
  return Object.entries(template).flatMap(([key, value]) => {
    if (isObject(value) && isObject(project[key])) return driftedKeys(value, project[key], `${prefix}${key}.`);
    return has(project, key) && isDeepStrictEqual(value, project[key]) ? [] : [prefix + key];
  });
}

function mergeKeys(template, project) {
  const merged = { ...project };
  for (const [key, value] of Object.entries(template)) {
    merged[key] = isObject(value) && isObject(project[key]) ? mergeKeys(value, project[key]) : value;
  }
  return merged;
}

// --- package-lock.json -----------------------------------------------------------------------

const nameOf = (path) => path.slice(path.lastIndexOf("node_modules/") + "node_modules/".length);
const pinnedNames = (pkg) => new Set([...Object.keys(pkg.devDependencies ?? {}), ...Object.keys(pkg.overrides ?? {})]);

/** Every package name in an `overrides` block, nested ones included, without its @range. */
function overriddenNames(overrides) {
  return Object.entries(overrides ?? {}).flatMap(([key, value]) => [
    key.replace(/(.)@.*$/, "$1"),
    ...(isObject(value) ? overriddenNames(value) : []),
  ]);
}

/** Packages the user overrides, the toolkit's own forced ones left out. */
function userOverridden(pkg, pins) {
  return new Set(overriddenNames(pkg.overrides).filter((name) => !pins.has(name)));
}

/** Packages the user declares: dependencies in any section that are not one of the toolkit's pins. */
function userDeclared(pkg, pins) {
  return new Set(SECTIONS.flatMap((s) => Object.keys(pkg[s] ?? {})).filter((name) => !pins.has(name)));
}

function driftedLock(template, lock, templatePkg, pkg) {
  const pins = pinnedNames(templatePkg);
  const theirs = new Set([...userDeclared(pkg, pins), ...userOverridden(pkg, pins)]);
  const locked = new Set(Object.entries(lock.packages).map(([path, entry]) => `${nameOf(path)}@${entry.version}`));
  const drifted = [];
  for (const [path, entry] of Object.entries(template.packages)) {
    if (path === "") {
      for (const [name, range] of Object.entries(entry.devDependencies)) {
        if (lock.packages[""]?.devDependencies?.[name] !== range) drifted.push(`${name} range`);
      }
      continue;
    }
    const name = nameOf(path);
    if (theirs.has(name)) continue;
    // A pin has to be the copy the project itself resolves; anything else may be nested.
    const current = pins.has(name) ? lock.packages[path]?.version === entry.version : locked.has(`${name}@${entry.version}`);
    if (!current) drifted.push(`${name} version`);
  }
  return drifted;
}

/** The path <name> resolves to from the package at <from>, by Node's lookup; undefined if none. */
function resolve(packages, from, name) {
  for (let dir = from; ; dir = dir.includes("/") ? dir.slice(0, dir.lastIndexOf("/")) : "") {
    const path = `${dir && `${dir}/`}node_modules/${name}`;
    if (has(packages, path)) return path;
    if (dir === "") return undefined;
  }
}

/**
 * True when <range> certainly accepts <version>. Only the plain forms npm writes (1.2.3, ^1.2, ~1.2.3,
 * >=1, *) are read; anything else is "not certain", and the caller then keeps the locked version.
 */
function accepts(range, version) {
  if (range === "*" || range === "") return true;
  const wanted = /^(\^|~|>=)?(\d+)(?:\.(\d+))?(?:\.(\d+))?$/.exec(range);
  const actual = /^(\d+)\.(\d+)\.(\d+)$/.exec(version);
  if (!wanted || !actual) return false;
  const [operator, given] = [wanted[1], wanted.slice(2).filter((n) => n !== undefined)];
  if (!operator) return given.length === 3 && range === version;
  const [low, have] = [[...given, 0, 0].slice(0, 3).map(Number), actual.slice(1).map(Number)];
  const first = have.findIndex((n, i) => n !== low[i]);
  if (first === -1) return true;
  if (have[first] < low[first]) return false;
  if (operator === ">=") return true;
  // The part that differs must come after the last one the operator fixes.
  const firstNonZero = low.findIndex((n) => n !== 0);
  const fixed = operator === "~" ? Math.min(given.length, 2) - 1 : firstNonZero === -1 ? 2 : firstNonZero;
  return first > fixed;
}

/**
 * The shipped lockfile plus the user's packages at the versions their lockfile holds, so both sets
 * keep their exact versions and `npm ci` accepts it before any `npm install`. Each user package is
 * walked in <lock> and placed so that everything it needs resolves to the version it had. Where the
 * shipped tree holds another version, it gets a nested copy.
 * What <lock> does not hold is left out, and `npm install` adds it.
 */
function mergeLock(template, lock, templatePkg, pkg) {
  const old = lock.packages;
  const packages = { ...template.packages };
  const pins = pinnedNames(templatePkg);
  const forced = new Set(Object.keys(templatePkg.overrides ?? {}));
  const declared = userDeclared(pkg, pins);
  const overridden = userOverridden(pkg, pins);

  const root = { ...old[""] };
  for (const key of ["name", "version", "workspaces", ...SECTIONS, "engines"]) {
    delete root[key];
    if (has(pkg, key)) root[key] = pkg[key];
  }
  packages[""] = root;

  const same = (a, b) => a.version === b.version && a.resolved === b.resolved && !a.link === !b.link;
  const placed = new Set();
  const queue = [];
  const place = (from, to) => {
    packages[to] = old[from];
    placed.add(to);
    if (!old[from].link) return queue.push([from, to]);
    const target = old[from].resolved;
    if (has(old, target) && !has(packages, target)) place(target, target);
  };

  // Where the user overrides a package, their lockfile decides every copy of it: npm may have nested it
  // under a package of the toolkit's, so the shipped copies go and theirs return to where they were.
  const theirCopies = Object.keys(old).filter((p) => p !== "" && overridden.has(nameOf(p)));
  for (const path of Object.keys(packages)) {
    if (theirCopies.some((p) => nameOf(p) === nameOf(path))) delete packages[path];
  }
  for (const path of theirCopies) {
    const parent = path.slice(0, Math.max(0, path.lastIndexOf("/node_modules/")));
    if (has(packages, parent)) place(path, path);
  }

  // The project's own packages go to the top level first: declared ones, then workspace links.
  const top = Object.keys(old).filter((p) => p.startsWith("node_modules/") && nameOf(p) === p.slice("node_modules/".length));
  for (const path of top) {
    const name = nameOf(path);
    if (pins.has(name) || !(declared.has(name) || old[path].link)) continue;
    const shipped = packages[path];
    if (shipped && same(shipped, old[path])) continue;
    if (shipped) {
      // The user declares a package the template only uses indirectly: hand its users their own copy.
      for (const [user, entry] of Object.entries(packages)) {
        if (user === "" || placed.has(user) || !has(entry.dependencies, name) || resolve(packages, user, name) !== path) continue;
        packages[`${user}/node_modules/${name}`] = shipped;
      }
    }
    place(path, path);
  }

  while (queue.length) {
    const [from, to] = queue.shift();
    for (const section of ["dependencies", "optionalDependencies", "peerDependencies", "devDependencies"]) {
      for (const name of Object.keys(old[from][section] ?? {})) {
        const source = resolve(old, from, name);
        if (!source) continue;
        const present = resolve(packages, to, name);
        if (present && same(packages[present], old[source])) continue;
        // Shared with the toolkit before, so shared now if the range allows the shipped version (two
        // copies of @playwright/test, say, do not work together); and a peer is never a private copy.
        const shared = forced.has(name) || (pins.has(name) && source === `node_modules/${name}`
          && accepts(old[from][section][name], packages[present]?.version));
        if (present && (shared || section === "peerDependencies")) continue;
        let path = present ? `${to}/node_modules/${name}` : `node_modules/${name}`;
        if (from === to && !has(packages, source)) {
          const trial = { ...packages, [source]: old[source] };
          if (resolve(trial, to, name) === source) path = source;
        }
        place(source, path);
      }
    }
  }

  const { name, version } = pkg;
  const sorted = Object.fromEntries(Object.entries(packages).sort(([a], [b]) => a.localeCompare(b, "en")));
  return { ...(name && { name }), ...(version && { version }), lockfileVersion: template.lockfileVersion, requires: true, packages: sorted };
}

// --- commands --------------------------------------------------------------------------------

function main() {
  const templatePkg = read(templatesDir, "package.json");
  const templateLock = read(templatesDir, "package-lock.json");
  if (!templatePkg || !templateLock) return finish(4, "the plugin's own template is unreadable; reinstall the plugin");
  const pkg = read(projectDir, "package.json");
  const lock = read(projectDir, "package-lock.json");

  if (cmd === "playwright") {
    const core = "node_modules/playwright-core";
    const wanted = templatePkg.overrides["playwright-core"];
    // The locked version is the one installed; a range in package.json only counts without a lockfile.
    const pin = pkg?.overrides?.["playwright-core"] ?? pkg?.devDependencies?.["@playwright/test"];
    const found = String(lock?.packages?.[core]?.version ?? pin ?? wanted).replace(/^[~^]|\s/g, "");
    return finish(0, found === wanted ? "" : `${found} ${wanted}\n`);
  }

  if (cmd === "unlocked") {
    // Peers are left out: an optional one is legitimately absent.
    const names = SECTIONS.filter((s) => s !== "peerDependencies").flatMap((s) => Object.keys(pkg?.[s] ?? {}));
    return finish(0, names.filter((name) => !lock?.packages?.[`node_modules/${name}`]).join(", "));
  }

  if (cmd === "missing") {
    if (!pkg) return finish(4, "package.json is not valid JSON");
    const declares = (name) => SECTIONS.some((s) => has(pkg[s], name));
    // What init itself runs. Without them npx downloads whatever version is newest.
    if (["@playwright/test", "@playwright/cli", "dotenv"].every(declares)) return finish(0);
    // Adding ours beside these would break the project: npm refuses an override that differs from a
    // direct dependency (EOVERRIDE), a runner on another version skews from the forced core, and
    // zod-fixture throws on zod 4 (doctor Checks 7b and 8b).
    const exact = { ...templatePkg.overrides, "@playwright/test": templatePkg.devDependencies["@playwright/test"] };
    const conflicts = Object.entries(exact).flatMap(([name, version]) =>
      [...SECTIONS.map((s) => pkg[s]?.[name]), pkg.overrides?.[name]]
        .filter((theirs) => theirs !== undefined && theirs !== version)
        .map((theirs) => `${name} is ${JSON.stringify(theirs)}, QA Warden needs ${version}`));
    const zod = SECTIONS.map((s) => pkg[s]?.zod).find((v) => v !== undefined);
    if (zod !== undefined && !/^[~^]?3\./.test(zod)) conflicts.push(`zod is ${JSON.stringify(zod)}, QA Warden needs ${templatePkg.devDependencies.zod}`);
    if (conflicts.length) return finish(3, conflicts.join("; "));
    const wanted = [
      ...Object.entries(templatePkg.devDependencies).filter(([name]) => !declares(name)).map(([k, v]) => `devDependencies.${k}=${v}`),
      ...Object.entries(templatePkg.overrides).filter(([name]) => !has(pkg.overrides, name)).map(([k, v]) => `overrides.${k}=${v}`),
    ];
    return finish(0, `npm pkg set ${wanted.map((w) => `"${w}"`).join(" ")}`);
  }

  if (!["diff", "merge"].includes(cmd) || !["package.json", "package-lock.json"].includes(rel)) {
    throw new Error(`unknown request: ${cmd} ${rel}`);
  }
  // Without a readable package.json nobody can say which packages are the user's.
  if (!pkg) return finish(4, "package.json is not valid JSON");

  if (rel === "package.json") {
    const pinned = pinnedKeys(templatePkg);
    if (cmd === "merge") return finish(0, `${JSON.stringify(mergeKeys(pinned, pkg), null, 2)}\n`);
    const drifted = driftedKeys(pinned, pkg);
    return drifted.length ? finish(3, drifted.join(", ")) : finish(0);
  }
  if (!lock) return finish(4, "package-lock.json is not valid JSON. Run npm install, which can repair a merge conflict in it, or delete it");
  if (!isObject(lock.packages)) return finish(4, "package-lock.json is in the old npm 6 format. Run npm install, which converts it");
  if (cmd === "merge") return finish(0, `${JSON.stringify(mergeLock(templateLock, lock, templatePkg, pkg), null, 2)}\n`);
  const drifted = driftedLock(templateLock, lock, templatePkg, pkg);
  return drifted.length ? finish(3, drifted.join(", ")) : finish(0);
}

try {
  main();
} catch (error) {
  if (!(error instanceof Done)) throw error;
}
