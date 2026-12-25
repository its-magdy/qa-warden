# `hooks/` — the enforcement layer

`hooks.json` registers two `PreToolUse` hooks on `Edit|Write`,
`assertion-contract.sh` guards the healer and the verifier, `spec-lint.sh` guards writes
into `tests/**` and `page-objects/**`. It also registers `session-check.sh` on `SessionStart`: it
denies nothing and only tells the user when the other two cannot run (no working `jq`).
`hook-lib.sh` holds what they share, and `assertion-scan.awk` is the tokenizer both gates (and the
diff-wide check below) read the code with: which statements are assertions, what governs each one, and which banned calls are there.

## Why this exists, and why it did not until now

This toolkit shipped **no hooks** from its first day, as a stated decision rather than an
oversight (`MERGE-NOTES.md` decision 1, 2026-07): the reviewer was the backstop, *by
discipline*. That decision was right for the reason it gave — **a hook that blocks wrongly
breaks every session**, and a plugin hook fires in every repository its owner opens, not
just in a QA project. A false deny is not a warning an agent can reason past; it is a wall.

What changed is not the risk calculus. It is that the 2026-09-06 audit put a number on the
exposure: the moat holds, and the single thing left exposed is that **the gate is prose**.
Two contracts in particular were load-bearing and unenforced —

- `healer.md` said, in as many words, *"There is no real-time hook enforcing this — the
  reviewer's assertion-coverage checks are the backstop at PR time."*
- `verifier.md` Hard rule 1, shipped only in session 7, is the rule the whole
  generator→verifier split rests on. It was one paragraph of prose one trim pass away
  from vanishing.

So the reversal is **scoped, not wholesale**. A check earns a hook only if it is decidable
from the proposed text alone, with no repository context and no judgment call. Everything
else stays exactly where it was. The reviewer is still the backstop; what moved is the
timing of four lint FAILs and the enforcement of one contract.

## What IS hooked

| Hook | Fires for | Denies |
|---|---|---|
| `assertion-contract.sh` | `agent_type` = `healer` or `verifier`, editing `tests/**/*.spec.ts` | An edit that **removes or rewrites** an assertion that existed before it |
| `assertion-contract.sh` | the same | An edit that leaves an existing assertion's text alone but **neutralises** it (next section) |
| `assertion-contract.sh` | `agent_type` = `healer` or `verifier`, editing `tests/**/*.oracle.ts` | An edit that **removes or rewrites** any code line of the oracle module (the expected values the spec imports, generator.md F-33). Adding an export stays allowed |
| `assertion-contract.sh` | `agent_type` = `healer` **only** | An edit that **introduces** a network stub (`.route` / `.routeFromHAR` / `.routeWebSocket`, on a page or a context) or a `.clock.*` call where the before-text had none |
| `spec-lint.sh` | any write to `tests/**/*.ts` or `page-objects/**/*.ts` | reviewer Check 1 (assert on a literal), Check 5 (`waitForTimeout` / `networkidle`), Check 9 (raw CSS/XPath), Check 11 (`.only`, `routeFromHAR`) |

The healer stub/clock arm is the newest and is a **different shape** from the others: it guards
against an addition, not a removal, because both constructs turn a red test green *without touching
a single assertion* — so the subset test above cannot see either. A backend that is genuinely down
is the most valuable signal the nightly produces, and `page.clock.runFor(2000)` is a sleep the
`waitForTimeout` ban does not lexically catch. It is **scoped to the healer alone, deliberately**:
the verifier's step-8b fault injection *is* a `page.route`, so widening this arm by one agent would
deny the negative control the whole oracle-defense layer rests on. It compares **counts**, so
healing a locator inside a scenario that legitimately declares a `fault:` step stays allowed.

`routeFromHAR` is the one construct in the network family that is banned outright rather than
governed: a suite served from a recorded HAR asserts the frontend against a frozen backend and
stays green through every server-side regression. It is purely lexical and has no legitimate use
here, so it clears the same bar as the other four. **`page.route` itself is NOT hooked for anyone
but the healer** — a declared `fault:` step compiles to one.

Both are **subset** tests, never equality: adding an assertion passes, removing one does not.
Neither can make an unrelated correct edit unblockable over something that was already in the
file: both compare the whole file before the edit with the whole file after it, so only a difference
counts. For `spec-lint.sh` that means a banned construct is denied when it occurs more often after
the write than before it. An old CSS locator on the edited line passes; a second copy of it, a new
selector in its place or a sleep of another length does not.

### What `spec-lint.sh` lets through

- **A waived line.** `// reviewer-skip-check-<N>: bugs/<file>.md` (`agents/reviewer.md`, "Escape hatch")
  on the statement's line, or alone on the line above it. The `bugs/` file must exist, as the reviewer
  requires, so file the bug first. Removing the comment later adds the violation back and is denied.
- **`locator('iframe')`, `'canvas'` and `'meta'`**, also with their own attributes, id or class: no
  `getBy…` factory reaches those elements. A descendant (`'iframe .btn'`) is still raw CSS. Check 9 in
  `agents/reviewer.md` names no such exception, so expect the reviewer to ask for a waiver.
- **`page.locator(x)`**, unless `x` is a name this file only ever sets to raw CSS (`const ROW = '.row'`,
  a class field, an object key). The hook cannot tell a Locator from a selector defined elsewhere.
  Neither can it follow `locator(SELECTORS[0])`, `locator(css('.x'))` or a concatenation of names.
- **A file with a line over 20,000 characters**, or several nearly as long. It is not scanned: macOS awk
  would need too long.
- **Text that only names a banned word**: a test title, `getByText('networkidle')`, an expected string.

### Why the whole file

An `Edit` carries `old_string` and `new_string`, and an agent usually sends the shortest
`old_string` that is unique. Until 0.6.1 the hook compared those two strings, so
`Invalid credentials` → `Something else` passed: neither string contains an `expect`. The hook now
applies the replacement to the file (first match, or every match with `replace_all`; CRLF and
curly quotes are read the way the Edit tool reads them) and compares the two versions. When the
file does not contain `old_string` the tool will refuse the edit anyway; the hook then falls back
to comparing the two strings.

### What counts as neutralising

For an assertion that existed before the edit, any of these is denied:

| Form | Example |
|---|---|
| swallowed | inside a new `try` that has a `catch` (or a `finally` that jumps out), a `.catch()` on the `test.step` around it, a new `Promise.allSettled` / `race` / `any`, or a `test.step` / `Promise.all` that lost its `await` |
| conditional | inside a new `if`, `else`, loop, `switch` or `catch` block, braces or not; `cond &&` or `? :` in front of it |
| jumped over | a new `return` before it in the same function, or `break` / `continue` in the same loop |
| not run | in a block comment or a template string; in a function no test, hook or `test.step` runs, or a generator; in `expect(async () => …)` without `.toPass()` |
| skipped | `test.skip`, `.fixme` or `.fail` on its test or `describe`, in its body before it, or in a hook; `test.skip('reason')` skips too |
| moved | dropped from one test and repeated in another, also when the edit renames one of them |
| constant | its `expect(...)` argument, or what `expect.poll` returns, replaced by a constant expression |

Removing one of these passes, and so does everything the agents are told to do:

- the verifier may add `test.fixme(true, 'bugs/…')` **inside the body of the one test** whose oracle
  it proved BLIND (step 8b). At `describe` or file level the same marker skips the sibling tests
  too, so it is denied there. **The healer has no marker of its own:** parking a red test is a
  human's decision (`reference/parking.md`), so every `test.fail` / `fixme` / `skip` it adds is
  denied. A marker that is already there stays, and the healer can still heal that test. The main
  session has no `agent_type`, so it can add the marker once the user says so;
- the verifier's step 8b probe (a `page.route` or `page.evaluate` call), multi-line or not, goes in
  and comes out, also inside an `expect(async () => …).toPass()` body. Every other statement in
  such a body is part of the assertion, and the verifier may not change it;
- a wrapper around an optional *action* (`if (dialog is visible) close it`, a `try` around a cookie
  banner), a `try … finally`, a `test.step`, a barrier assert, a wider matcher `timeout`.

## What is NOT hooked, and why

The audit's framing invites "turn the reviewer into a hook." Most of the reviewer cannot be
one, and saying so precisely is the point of this section.

| Check | Left with the reviewer because |
|---|---|
| 2, 2b, 6, 14 | Need the **paired spec YAML**, the `bugs/` tree or a Playwright run. A `PreToolUse` hook sees one tool call's input. |
| 2c, 2d, 2e | Explicitly judgment. 2c is a WARN *because* it is a judgment call; 2d asks whether a literal matches the oracle's real value. |
| 3 (unlinked `fixme`/`skip`/`fail`) | Decidable at rest, but **order-dependent at write time**: the verifier writes its marker and `bugs/<slug>.md` in some order, and a hook denying the marker-first ordering would break the sanctioned path. `/qa-warden:doctor` Check 11c already covers it deterministically once both files exist. |
| 11, credential regex | `reviewer.md` documents this one against itself: *"a deterministic CI running this regex false-FAILs a spec the LLM reviewer would (correctly) reason past."* It carries three carve-outs (presence sentinels, `WRONG_`/`INVALID_` negative fixtures, comment lines) and its own note that the regex is "the floor, not the whole gate" — positional secrets need judgment. Denying on it would block a correct wrong-password test every time, which trains bypass. |
| 11, inline base URLs | `toHaveAttribute('href', 'https://…')` on an external link is a legitimate oracle, not a navigation target. Same false-FAIL shape. |
| 7, 8, 12, 13, 15 | Repository-wide reads (context freshness, `sites[]` table, consumer counts, diff direction). Not available at write time. |
| 2, `fault:` fired-proof | Needs the paired spec: the question is whether a `fault:` step has a `network_response_status` oracle backing it. Lexically invisible. |
| 5, undeclared `page.clock` | Same reason, and it is the arm that matters most for the clock: the *call* is legal, and only the paired spec's `steps:` says whether it was declared. The hook can only catch the healer **introducing** one (which it does); a generator emitting an undeclared clock call is the reviewer's. |
| 11, `page.route`/`page.clock` in `page-objects/**` | Decidable from the text alone, and a candidate — left out to keep this layer small and its deny surface predictable. A POM stub is rare, and the reviewer FAILs it. Revisit if it ever shows up in practice. |

## Safety properties

Every one of these is a deliberate constraint, not an accident of implementation.

1. **Fail-open, always.** No working `jq`, unparseable payload, any internal error → `exit 0`,
   write proceeds. A bug in this layer degrades to "the reviewer catches it at PR time", never to
   "the agent cannot write a file". **But not silently for `jq`:** the hooks run every `jq` on
   `PATH` and then `/usr/bin/jq` until one works (an x86-only build on an arm64 Mac is on `PATH`
   and cannot run). With none, `session-check.sh` tells the user when a session starts in a QA
   project (or up to two directories above one), and a write the hook would have checked prints a `systemMessage` saying it was not
   checked. The user sees that second message only for an edit in the main session. For a subagent's
   edit (the healer and the verifier always are) Claude Code writes it to that agent's transcript.
   `/qa-warden:doctor` Check 0 reports the same state.
2. **No-op outside a QA project.** The guard is `playwright.config.ts` **and**
   `scripts/prod-guard.ts` in the directory above `tests/`. `playwright.config.ts` alone
   would make this plugin lint every Playwright repository its owner opens.
3. **Comments are stripped before scanning.** The generated specs name the banned
   constructs in their own comments ("settle on the post-condition, never `networkidle`").
   A raw grep would deny the generator for documenting the rule it is obeying. Both gates read the
   code through `assertion-scan.awk`, which also sees block comments and strings.
4. **One escape hatch, `QA_HOOKS_OFF=1`**, disabling the whole layer for a session. One
   greppable variable rather than N per-check toggles. It is *not* fail-closed on a
   placeholder the way `prod-guard` is: this layer protects a review contract, not a
   production database, and an operator who cannot switch a linter off routes around it.
   It must be set in the environment **Claude Code itself was launched with**, or in
   `.claude/settings.json`'s `env` block — a hook process is spawned by the harness and
   never sources the project's `.env`, so putting it there does nothing. This is also why
   it is deliberately absent from `templates/.env.example`.
5. **Deny reasons are actionable.** Each names the reviewer check, quotes the offending
   line, and says what to do instead — for the assertion hook, which agent to hand back to.

## Known limitation

`assertion-contract.sh` keys on the payload's `agent_type`, which the hook schema marks
optional. When it is absent — the main thread, or a harness that stops sending it — the
hook does not fire and the contract is prose again. It is **defence in depth for two known
agents, never the backstop.** `bin/qa-selfcheck` Check 9h guards the wiring; nothing can guard
the field's presence from inside a hook.

## The diff-wide check

The hooks judge one edit by one of two agents. `skills/review/scripts/assertion-diff.mjs` judges the
result: it compares the working tree with the merge base, so it does not matter who made an edit or with
which tool. `/qa-warden:review` runs it, and `qa-assertion-diff.yml.example` runs it on a pull request.
It reads assertions with the same `assertion-scan.awk` (`mode=list`), and it **only warns**.

| It warns about | How |
|---|---|
| An assertion removed, rewritten or loosened | The healer's reading (locators masked, but not a condition such as `expect(total === 89).toBe(true)`), per test, plus page objects, fixtures and helpers per function. A test keeps its identity through a rename or a move to another file |
| A helper call dropped | `expect…()`, and `assert… / verify… / check… / should… / ensure… / validate…()` when the function holds an `expect` |
| A test deleted, or given `test.skip` / `fixme` / `fail` | Also on a `describe` or in a fixture, a spec renamed to something Playwright does not run, and an added `.only`. A sanctioned marker is listed too, with its `bugs/` file |
| An expected value changed | Everything in an `.oracle.ts`; elsewhere, a constant, a table of cases or an imported JSON file that an assertion compares with; a snapshot baseline |
| A helper that stopped looking | A function, a fixture's `use(…)` or the variable in `expect(got)` whose value came from the page or its arguments and now is always a constant |
| A spec oracle value the test lost | `scripts/oracle-keys.txt` names the keys. A value counts as held when the test, or a file it imports, has it in code. It warns when this branch lost it, or changed the spec and not the test |

Notes, printed apart, are changes that lose no assertion: a re-pointed locator, a move into a helper the
test calls, a stricter matcher, a loop around an assertion, an oracle value a new test may compute.

What it does **not** see: a locator that now always matches (a note at most), the condition of an `if` or
a skip that was already there, a helper that returns the expected value on one path only (a note), through
arithmetic, `? :` or `.then()`, an assertion helper whose name starts with none of the words above, a `let`
that is assigned later, a list another function fills or that is filled with literals, a replaced `expect` import, a new network stub, `testIgnore` or `grepInvert` in the
Playwright config, a condition around a helper's own call of another helper, and whether an oracle value is asserted on the right element. It reads names, not scopes.

Where it warns for nothing: a test that gets a new title and a new locator in one edit counts as deleted;
the same URL pattern written another way counts as rewritten; an oracle value the test used to spell out
and now computes counts as lost; an assertion moved into `beforeEach`, tests split or merged, and the call of an
`expect…` helper that was inlined count as removed. The reviewer stays the judge.

## Testing a change here

The hooks are pure stdin→stdout filters, so table-test them directly rather than by
driving an agent:

```bash
jq -nc '{tool_name:"Edit",agent_type:"healer",cwd:"'$PWD'",
         tool_input:{file_path:"'$PWD'/tests/a/b.spec.ts",
                     old_string:"await expect(x).toHaveText(\"42\");",
                     new_string:"await expect(x).toContainText(\"4\");"}}' \
  | ./hooks/assertion-contract.sh | jq .
```

Empty output = allowed. `bin/qa-hooktest` tests the hooks and `bin/qa-difftest` the diff-wide check; run
both after a change to `assertion-scan.awk`. Run the same case with the edit inverted (nothing removed) and
confirm it comes back empty — a gate that never allows is as broken as one that never denies.

For the healer stub/clock arm specifically, the ALLOW cases are the ones worth keeping in a
regression table, because they are what a too-eager pattern would break: the **verifier** adding a
`page.route` probe, the healer re-pointing a locator inside a scenario that already stubs, and a
healer comment that merely *names* `page.route(`. All three must come back empty.

## Known limits (stateless by design — read before "fixing" a deny)

- **The hook cannot tell the verifier's own `expect` from the author's.** It compares the text
  before and after one edit, with no memory of earlier edits. So a step-8b probe that carries an
  `expect` line (or an `expect*` helper call) is allowed IN and denied OUT — through `Edit` and
  through a `Write` of the pre-probe file alike (run-01, O-59). `agents/verifier.md` therefore
  keeps probes injection-only and reverts them with one `Edit` of the inserted lines; the two
  `qa-hooktest` cases "verifier reverts an expect-free probe" / "…carries an expect" pin this.
- **Ways to weaken a test that this hook still allows.** It reads one file and does not evaluate
  code. The reviewer is the backstop for all of these:
  - changing the *condition* of an `if`, a `test.skip(<condition>)` or a `test.fail(<condition>)`
    that was already there. The hook does not check that the verifier's `bugs/` file exists either
    (it writes the two in either order);
  - changing what an `expect.poll` or `toPass` callback computes, as long as it does not return a
    constant (masked for the healer, who may need to re-point a locator there);
  - retyping a value the assertion only *names*: a `const EXPECTED = '…'` in the spec;
  - in an `expect…()` helper call, swapping a first argument that is only a name or a call
    (`expectTotal(line.amount)`): it looks the same as a locator, so it is masked for the healer. The
    other arguments are compared, and so is a first argument that cannot be a locator: a literal,
    arithmetic, a name from the oracle module or, when it is the only one, a name starting with
    `expected`;
  - changing what a helper *does*, such as a text-to-number parser that now always returns the expected
    value. The change is in a function that holds no assertion, often in a page object. The diff-wide
    check below warns about it;
  - re-pointing a locator at something that always matches (the healer's locators are masked);
  - weakening an `expect…()` helper in `page-objects/**`, or replacing the imported `expect`;
  - introducing a stub or a clock through an alias (`const { clock } = page`): the healer arm looks
    for the call on the page or the context;
  - making the test exit or skip through a helper, a fixture, or the Playwright config, or parking it
    through a destructured name (`const { fail } = test`);
  - a new file: with no text before the write there is no assertion to lose, so a spec the healer
    creates is not compared with anything;
  - in an oracle module, inserting a line into the middle of an existing multi-line value.
- **A test function with an unusual name.** The hook knows `test`, `it`, `setup`, any name ending in
  `test`/`Test`, and a name the same file gives to `test.extend(…)`, `mergeTests(…)` or
  `import { test as … }`. For another name it cannot tell a test body from a `describe`, so the
  verifier's own marker is denied there.
- **Bash writes are invisible to the hooks** (the diff-wide check sees their result). The matcher is `Edit|Write`. A `python3 - <<EOF`, `node -e`,
  `perl -i` or `cat > tests/x.spec.ts <<EOF` rewrite never reaches this hook, and the last one
  needs no permission prompt either: Claude Code checks a redirect target against the `Edit`
  allow rules, and the scaffold allows `Edit(tests/**)`. The agents are told to touch `tests/**`
  only with `Edit`/`Write`; the reviewer remains the backstop, as the first paragraph says.
- Any identifier containing `expect` followed by `(` counts as an assertion (`expectLoggedIn(`,
  `reportUnexpectedError(`). That is deliberate: a helper named `expect…` usually wraps one, and
  a false deny costs a handoff sentence while a false allow costs the moat. For the same reason the
  healer is denied when it re-points a helper's second or later argument that is a plain name or a
  string (`expectSame(cart.total, cart.due)`, `expectAmount(page, 'total', 154)`), or widens a timeout
  passed as a bare number, or re-points a page-object locator inside a one-line callback there
  (`() => report.export.click()`): only a call such as `page.getByTestId(…)` shows a locator, and only
  `{ timeout: … }` shows a timeout.
