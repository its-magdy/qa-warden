# QA Warden — Design rationale (the *why*)

This is the small, durable "why" behind the QA Warden plugin. It deliberately does **not**
restate operational facts — the oracle vocabulary, the reviewer's checks, the command
catalog, the argument shapes, the page-object rules. Those live in exactly one home each
(see [Where the operational facts live](#where-the-operational-facts-live)) and change as
the agents change. Everything here is meant to survive those mechanics changing.

If you want to *use* the plugin, read `README.md` and run `/qa-warden:help`. This doc is for
maintainers deciding whether a design decision still holds.

## Contents
- [The economic thesis](#the-economic-thesis)
- [Why the oracle defenses exist](#why-the-oracle-defenses-exist)
  - [The generator does not grade itself](#the-generator-does-not-grade-itself)
- [How we differ from — and complement — official Playwright Test Agents](#how-we-differ-from--and-complement--official-playwright-test-agents)
- [Why context is tiered and dated](#why-context-is-tiered-and-dated)
- [CLI vs MCP: why the split](#cli-vs-mcp-why-the-split)
- [Honest limits & decisions that didn't pan out](#honest-limits--decisions-that-didnt-pan-out)
- [Site routing is tag-based, not path-based](#site-routing-is-tag-based-not-path-based)
- [Where the operational facts live](#where-the-operational-facts-live)

---

## The economic thesis

**AI authors, Playwright replays, AI triages only on failure.**

The expensive thing about an LLM-driven test is running the LLM. A pure-agentic nightly
suite (an agent drives the browser live for every test, every night) is expensive, flaky,
leaks memory, and — when wired through a consumer subscription — violates ToS. A
100-test nightly run that way costs on the order of **$3,000/month**.

So we only run the LLM where it is genuinely irreplaceable — **authoring** a spec and its
test, and **triaging** a failure. The nightly regression run is plain `npx playwright
test`: deterministic, no agent in the loop, **~$0 LLM cost**. Generate once, replay
forever. That single decision is ~90% of the cost win and takes the same suite to roughly
**$5–50/month** at API rates (or a flat subscription).

The corollary is a hard rule: **do not run an LLM on a green build.** The healer is
invoked *only* on a failing test. Running an agent over passing tests is the single
biggest wasted token budget in naïve AI-QA rollouts.

This pattern is not ours alone — Meta (TestGen-LLM), Airbnb, Microsoft (Playwright
Agents: Planner/Generator/Healer), Stripe, and Uber all converged on "AI authors +
deterministic replay" independently. Where it is the *wrong* model: pure behavioral
simulation (does a realistic shopper convert?) keeps agents live at runtime — that is a
different oracle (economic/behavioral, not correctness) and belongs in separate infra.

---

## Why the oracle defenses exist

The most dangerous failure is **not** a flaky test. It is a test that stays **green while
no longer exercising what it claims to test** — the "green-but-empty" or silent
false-pass. LLM-authored tests are especially prone to it: an agent will happily find a
new UI path that turns green, or quietly weaken an assertion, or write
`expect(true).toBe(true)` and call it a smoke test. (This is the most-reported failure
mode in the practitioner literature — the "93% coverage, 34% mutation score" genre.)

Every oracle defense in the toolkit is a specific answer to *that* problem. The **why**
behind each — the operational lists themselves live in CLAUDE.md, the `test-case-contract` skill and `agents/reviewer.md`:

- **A closed oracle vocabulary** exists so an assertion cannot be free-form. "Should look
  right" is unfalsifiable; a fixed set of keys forces every assertion to mean something a
  reviewer can check.
- **Step→assertion coverage** exists because the cheapest way to fake a passing test is to
  perform the steps and assert nothing. Requiring a real, failable `expect()` per step is
  the primary structural defense.
- **Assert intent, not observed behavior.** The oracle is written from what *correct*
  means (captured at intake as the test basis), not from what the app happens to do today.
  Encoding observed behavior means encoding today's bug as tomorrow's expected result — a
  passing test that certifies the defect. This is why the assertion contract is authored by
  the planner and is *sacred*: the healer may fix selectors and waits but must never touch
  assertions, and a changed-text failure escalates back to the planner rather than being
  "healed" away.
- **Metamorphic relations** exist as a check that needs no ground-truth answer. Instead of
  "is this output correct?" they ask "does an invariant-preserving transform of the input
  keep the output equal?" (reorder a cart → total unchanged; add-then-remove → identical
  state). That property makes them unusually well-suited to LLM-authored oracles, which
  cannot be trusted to know the right answer but *can* be trusted to preserve an invariant.
- **A structured output schema** exists so `passed=true` is not a word the agent can just
  emit — it must be backed by populated evidence fields (order id, observed total, …).
  (Convention — not mechanically validated; see CLAUDE.md §"Oracle defense".)

The toolkit ships a **narrow** `PreToolUse` hook layer (`hooks/`, 2026-09-20). It is not the
reviewer in a script, and it was deliberately withheld for most of this toolkit's life: a hook
that blocks wrongly breaks every session, and a plugin hook fires in every repository its owner
opens, not just in a QA project. A false deny is not a warning an agent can reason past; it is
a wall. So a check earns a hook only when it is **decidable from the proposed text alone** —
no paired spec, no `bugs/` tree, no Playwright run, no judgment call.

Two things clear that bar. `spec-lint.sh` denies the four lexical reviewer FAILs (Check 1's
assertion-on-a-literal, Check 5's `waitForTimeout`/`networkidle`, Check 9's raw CSS/XPath,
Check 11's `.only`/`routeFromHAR`), which only moves an existing FAIL earlier. `assertion-contract.sh` is the
one that matters: it denies the **healer** and the **verifier** an edit that removes or
rewrites an assertion that existed before it, or that leaves its text alone and disarms it (a
`try/catch`, an `if`, an early `return`, an unsanctioned skip). It also guards `tests/**/*.oracle.ts`, where the
generator keeps expected values (no code line there may be removed or rewritten), and has a
healer-only arm that denies introducing a `page.route`/`context.route` network stub or a
`page.clock.*` call (see [`hooks/README.md`](../hooks/README.md), which also lists the edits it misses). The two assertion prohibitions — `healer.md`'s
"assertion contract is sacred" and `verifier.md`'s Hard rule 1, the rule the whole
generator→verifier split rests on — were prose-only until then, and a prose-only rule is one
trim pass from vanishing.

Everything else stays where it was, and most of the reviewer cannot move: Checks 2/2b/6/14 need
repository state a hook never sees, 2c/2d/2e are explicitly judgment, and Check 11's credential
regex is documented *in reviewer.md itself* as false-FAILing valid specs when run
deterministically. **The reviewer is still the backstop, by discipline.** What changed is that
two of the contracts it backstops are now also enforced at write time. `hooks/README.md` records
the per-check reasoning and the fail-open guarantees; `bin/qa-selfcheck` Check 9h guards the wiring.

### The generator does not grade itself

The oracle defenses above are only worth what their *evidence* is worth, and one piece of
that evidence used to be produced by an interested party. Until the compiler/verifier split,
a single `generator` agent both wrote the `expect(...)` and then decided, at its own steps
8b/8c, whether that `expect` catches an injected defect. Three properties made that
arrangement worse than it looks:

1. **The cheapest path is CATCHES.** A BLIND verdict costs the agent a bug file, a
   `test.fixme`, a withheld manifest and an escalation it must justify; CATCHES costs one
   comment. The incentive points the wrong way at exactly the moment the toolkit is deciding
   whether an assertion is real.
2. **The output is durable and trusted, not transient.** The `// verified: must_fail_when
   "…" → CATCHES` annotation persists in the test file. Reviewer **Check 2b** reads it as
   evidence; `/qa-warden:doctor` Check 15b re-checks it — but only against the *spec's* invariant
   text, never against any record that a probe actually ran. **Nothing in the toolkit can
   detect a fabricated stamp.** A self-serving verdict therefore does not decay; it hardens
   into the record.
3. **The same blind spot writes both the test and its twin.** Metamorphic twins are supposed
   to be an independent restatement of the invariant. Authored by the agent that wrote the
   parent, a twin inherits that agent's model of the invariant and agrees with the parent
   *for the wrong reason* — which the reviewer then reads as corroboration. That is strictly
   worse than having no twin.

So `agents/verifier.md` is a separate agent, with its own `model: opus` pin, and one
prohibition that is the whole point: **it may not edit any `expect(...)`, locator, matcher or
asserted value.** When an oracle comes back BLIND it must diagnose and hand back — a
mis-compile to the generator, a decorative oracle to the planner — rather than adjusting the
assertion until the probe reads the way it wants. An agent that can rewrite what it is
grading is not a verifier.

This is the one place the toolkit buys an epistemic improvement rather than another check:
the other defenses add *more* judgments, while this one changes *who makes* an existing one.
The cost is a second subagent call per `/qa-warden:gen` at authoring time only. Nightly replay is
still agent-free, so the "~$0 nightly" claim is untouched.

---

## How we differ from — and complement — official Playwright Test Agents

Microsoft shipped official **Playwright Test Agents** (Planner, Generator, Healer) in
Playwright **1.56** (Oct 2025), and 1.59/1.60 doubled down: agentic video receipts, a CLI
trace-analysis path, ARIA snapshots with geometry, and deeper Playwright MCP
integration (bundled with the framework itself since 1.62, via `npx playwright mcp`). That trio — explore → plan → generate → heal, with `.webm` receipts and
`npx playwright trace` — is *architecturally almost identical* to this toolkit's
planner/generator/healer + exploration + MCP-for-exploration. Any QA lead evaluating this
in 2026 will (correctly) ask: **"Why not just use the agents Microsoft now ships and
auto-updates with every Playwright release?"** The honest answer has two halves.

**What we do NOT claim as a differentiator.** The author/replay/heal *mechanics* are now
commodity. Microsoft maintains them, ships them with the framework, and improves them on
Playwright's cadence — which is faster than any third-party plugin can match. Re-implementing
that trio is a standing maintenance liability, and we should treat it as one. Where the
official agents are ahead (trace tooling, MCP surface, video receipts), prefer their
substrate over re-inventing it.

**What IS the moat — the oracle-defense + governance layer.** Microsoft's agents write a
plan, write tests, and heal them. What they deliberately do **not** provide is any defense
against a test that is *green but wrong*. This toolkit's real value is the layer the
official agents don't have:

- a **closed 16-key oracle vocabulary** — assertions can't be free-form "looks right"; every
  spec is mechanically checkable and every mirror is byte-verified in lockstep;
- a **load-bearing reviewer** that FAILs green-but-empty / green-but-wrong / launder-the-bug
  tests (Checks 1–2e, 14; run locally before the PR, so mandatory only if branch protection requires
  a human approval) — the official generator has no equivalent check;
- the **intake → ideate → approve rigor lane** — human-grounded oracles with provenance
  stamps and an explicit human approval gate, not just an auto-generated plan;
- **metamorphic twins + step-8b fault injection** (both owned by the `verifier`) — evidence that the test goes RED on each
  declared defect (undeclared ones are not tested this way, see "Honest limits");
- **a caught product bug stays red** until a human says to park it, and then only on the observed
  value (**conditional park, P-14**), never `test.fail(true)`.

**Positioning, therefore:** treat the official Planner/Generator/Healer as a *substrate we
can rebase onto* (inherit their upgrades for free) and keep our differentiation as the
oracle-defense + governance layer on top. Even before any such rebase, this is the framing
to lead with: *we are not a competitor to Playwright Agents — we are the correctness-and-governance
layer that a QA org needs on top of them.* The deeper the official agents get at authoring
and healing, the MORE valuable a rigorous oracle layer becomes — it is the one thing that
does not get cheaper as the mechanics commoditize.

---

## Why context is tiered and dated

Selectors drift faster than any document can be regenerated. A long-lived
selector/vocabulary catalog becomes a "God Object" that is confidently wrong past ~100
routes — the dominant page-object-scaling failure mode. Commercial tools (Stagehand,
Octomind, ZeroStep) all abandoned the static-catalog pattern for the same reason.

So context is split by **volatility**, not stuffed into one file:

- a small, always-loaded **hot tier** (durable facts: sites, auth, env, naming),
- **lazily-written specialist** files per (site, area), each **dated** and carrying a
  volatility tier, and
- **cold** selectors pulled live from the accessibility tree at generate time, never
  cached in a doc.

The line budgets (~80 / ~150) are tunable defaults; the validated principle is
"small always-loaded core + lazy specialists," which is what keeps the context window from
rotting as the app grows.

Two decisions here are worth recording because the obvious alternative is wrong:

- **Staleness is volatility-tiered, not a flat interval.** A single uniform threshold
  over-warns on stable surfaces and under-warns on volatile ones — a flat 30 days would let
  an auth or payments area drift three weeks past when it should have re-warned.
- **It stays time-based (with tiers), not event-driven.** The claim that event-driven
  refresh (on deploy, on auth change) categorically beats scheduled refresh **did not
  survive verification.** Event triggers remain a *future additive* layer, not a
  replacement for dated tiers.

---

## CLI vs MCP: why the split

The toolkit uses `@playwright/cli` (+ skill) as the default transport for the healer,
generator, and nightly runs, and reaches for Playwright MCP (bundled with Playwright
1.62+ via `npx playwright mcp`; the standalone `@playwright/mcp` package is legacy)
only for first-contact exploration. The reasoning is narrower than "CLI is cheaper," which is **not** true:

- **CLI wins on predictability and hygiene.** Its tool-schema overhead is tiny (~68 tokens
  vs MCP's ~3,600–4,200 always-loaded), context stays near-flat across many steps, and it
  does not exhibit MCP's documented idle memory growth / orphaned-process leaks. Across 100+
  nightly tests that context-window hygiene compounds.
- **MCP wins on wall-clock and, with caching on, on billed $/test.** The "MCP ~28% cheaper
  per test with prompt caching / ~2–3× faster per 10-step flow" figures are **illustrative /
  unverified internal estimates, not a sourced benchmark** (F-21) — and they cut *against* the
  published finding that the CLI is ~4–10× cheaper in *tokens* (Microsoft's own guidance now
  recommends the CLI over MCP for coding agents), so if anything they understate the CLI's
  advantage. Treat them as directional. **"CLI always wins" is still wrong on wall-clock** —
  MCP's live AX tree is faster for first contact — but do not cite these percentages as fact.
- **MCP's live AX tree is genuinely better for first contact**, when the agent knows
  nothing about the app.

So the split is about *predictability, memory-leak avoidance, and pairing cleanly with a
filesystem-native coding agent* — not raw $/test. That is why the healer reads `trace.zip`
from disk (the cheapest, CI-safe repeat loop) and why MCP stays out of the default project
config until you are actually authoring or healing.

---

## Honest limits & decisions that didn't pan out

These concessions are the most valuable part of this doc. Do not let a future pass quietly
delete them to make the toolkit sound more complete than it is.

- **A green a11y gate ≠ accessible.** Automated scanners (`@axe-core/playwright`) catch
  only ~20–30% of WCAG issues by success-criterion count (16 of ~50 SC, per Deque) — though ~57% by issue *volume* (F-20: the SC figure was overstated as 30–40%; the volume figure is Deque-sourced and accurate — high-frequency issues like alt-text/contrast dominate counts and are exactly what scanners catch). Worse, **AI-generated a11y fixes
  routinely satisfy the scanner while making the screen-reader experience worse** — adding
  `aria-label="button"` to a button that already had visible text, `alt="image"` to a
  decorative image. A human with a screen reader must review a11y fixes; never auto-merge a
  scanner-pass diff.
- **There is no automated mutation gate for `.spec.ts`.** Mutation testing (Stryker)
  covers **pure-TS units only** — helpers, reducers, factories that run in Node — because
  its instrumentation assumes Node execution and it ships no browser runner. For browser
  tests, `must_fail_when:` is optional to *declare* — but once declared it IS enforced:
  reviewer Check 2b FAILs a spec whose invariant isn't reified as an oracle, and the
  verifier's step-8b negative control fault-injects it to prove the oracle goes red
  (see below); the agent-driven mutation skill was removed to keep the toolkit lean.
  Automated mutation coverage for browser tests is an open gap, not a shipped feature.
- **Visual regression needs a specialist past the obvious.** Self-hosted Playwright
  screenshot diffs catch gross layout breakage; the long tail (perceptual, cross-viewport,
  cross-browser) needs visual-AI. Applitools' 1B+ training-image model is a genuine moat you
  cannot self-host — pair with it (or Chromatic/Percy/Argos) for visually-critical UI.
- **MCP can be cheaper and faster per test than CLI** — see the section above. The CLI
  default is a hygiene decision, and honesty requires saying so.
- **Most of the reviewer cannot be a hook.** Two `PreToolUse` gates ship (see the `hooks/`
  section above), but a hook sees one tool call's input — no paired spec, no `bugs/` tree,
  no diff, no test run — so only checks decidable from the proposed text alone are enforced
  at write time, and three more were examined and deliberately left with the reviewer. The
  reviewer remains the backstop for everything needing repository state or judgment, which
  is most of it.
- **Non-vacuity of ordinary oracles is LLM-judgment, not mechanical.** The verifier's
  step-8b negative-control injection proves an assertion *actually fails on the defect* —
  but it runs **only** for declared `must_fail_when:`/`fail_if:` invariants. A plain
  happy-path oracle is *counted* (present, in-vocab, non-orphan) but never falsification-
  tested, so a **mis-chosen-but-valid** key ships green: e.g. a "filter to exactly one
  result" scenario asserted with `text_visible` (true on the unfiltered page too) instead
  of `count_equals`. Reviewer **Check 2c** (oracle discriminating-power) WARNs on this by
  *reasoning about intent vs. oracle* — it is a judgment call the closed vocab cannot prove
  mechanically. Keep the reviewer on a capable model; **do not** port it to a deterministic
  CI check and expect the same protection. This used to be operator discipline — no agent pinned
  a `model:`, so the reviewer could silently run its judgment checks (2b/2c/2d/2e/14) on a cost
  tier, and A-04's advisory made that degradation visible rather than silent (a guard, not a pin).
  **That is now a pin:** every agent declares an explicit `model:` — `reviewer`, `ideation` and
  `planner` and the new `verifier` on **opus**, the other three on **sonnet**. A pin RAISES the floor; it does not close
  the hole — and note it also LOWERS the ceiling: an operator running `claude --model opus` who
  invokes a sonnet-pinned agent gets sonnet, because the pin (priority 3) beats the session model
  (priority 4). The pin is a fixed tier, not a minimum. Claude
  Code resolves a subagent's model in this order: (1) the `CLAUDE_CODE_SUBAGENT_MODEL` env var,
  (2) a per-invocation `model` parameter, (3) this frontmatter pin, (4) the session model — so the
  pin sits at priority 3 and an env var or a caller-supplied override silently beats it. **Verified**
  (code.claude.com/docs/en/model-config.md, "Subagent Model Fallback", requires
  `"availableModels": [...]` + `"enforceAvailableModels": true` in settings): an org `availableModels`
  allowlist that excludes the pinned model does not fail the request — Claude Code falls back to the
  subagent's inherited model (the parent session's), warning in interactive sessions which model was
  substituted; a family-alias match (an older permitted version of the same tier) is tried before
  falling back to the inherited model. **This is exactly why A-04's advisory is kept rather than retired:** the pin covers
  the common case, and the advisory is the only thing that surfaces the uncommon one. The rule the split follows: an agent whose weak output
  surfaces as a *red test* (exploration, generator, healer — all grounded by a live AX
  snapshot or an actual run) can inherit a cheaper tier safely; an agent whose weak output is a
  *silently missing* finding — an unenforced assertion contract, an unenumerated case — cannot.
  **The `verifier` is on the silent side and is pinned to opus for the same reason the planner
  is.** Its output is a CATCHES/BLIND verdict, and a wrong CATCHES produces no red test: it
  produces a `// verified:` comment that reviewer Check 2b trusts and that `/qa-warden:doctor` Check 15b
  only re-checks against the *spec*, never against any record that a probe ran. Nothing
  downstream can detect a fabricated stamp — which is also why the verifier must be a different
  agent from the one that wrote the assertion (see §"The generator does not grade itself").
  **The `planner` was moved to opus because this rule had it on the wrong side.** Its output is the
  *oracle*, and nothing downstream compares an oracle to reality — F-38 below says so outright, and
  the two backstops it names are both scoped by the planner's own text: step-8b injects only against
  invariants the planner chose to *declare*, and Check 2c's blocking FAIL is *title-anchored* (F-39),
  so a vaguer planner title silently downgrades the reviewer's FAIL to a WARN. A planner omission
  therefore produces no red test and no finding — it shrinks the net. It is also the cheapest agent
  to raise (16 turns, 3 reads, 1 write, no browser loop) and runs only at authoring time, so the
  "~$0 nightly" claim — which rests on agent-free replay — is untouched.
  A-04's advisory survives in reduced form: it now names the five checks as LLM-reasoned and WARNs
  only if the pin appears to have been overridden. The durable fix is to lift the prose "broken
  if…" statement into `must_fail_when:` (planner) so step-8b covers it.
- **The prod-guard rails are prose, so they are guarded by coverage, not by wording.** Eight skills
  carry the rail in two deliberately different lead forms with materially different bodies (each
  names the specific hole it plugs). Prose mirrors cannot `source` a file, so the copies can only
  be compared — but comparing the TEXT would fire on every edit and get the check disabled. What
  is invariant is that the guard is invoked and that a non-zero exit stops the skill, which is what
  **`bin/qa-selfcheck` Check 9bd** compares against `manifests/prod-guard-rails.txt`. The clause that actually
  needs guarding is the STOP: `flake-check` shipped once running the guard and ignoring its exit
  code, which on a repeat-each run multiplies the blast radius rather than reducing it. Building
  this check reproduced that same class of bug — a file-wide grep for the STOP clause passed a
  mutation test because an unrelated "STOP and ask" sat one line below the rail, so the comparison
  is scoped to the invocation line.
- **Turn budgets are a fail-safe; `maxTurns` is only a runaway ceiling.** Every agent states a
  turn budget in prose, and each one ends in a *behavior*: the healer files a bug and reverts the
  patch, the reviewer leaves its `PARTIAL REVIEW` lead and `FAIL (inconclusive-partial)` verdict standing (§"Fail-closed on inconclusive",
  `agents/reviewer.md`; `/qa-warden:review` records that FAIL),
  exploration and ideation write what they have under an incompleteness banner. The harness
  `maxTurns` field runs **none** of that — it hard-stops and returns output marked PARTIAL. So the
  two are not interchangeable and `maxTurns` must never be set *at* the prose number: pinned at
  the budget it would replace "file a bug and revert" with a half-applied patch and no bug, which
  is the exact silent-failure class this toolkit exists to prevent. Each agent therefore pins a
  ceiling strictly ABOVE its prose budget — an ordering **`bin/qa-selfcheck` Check 9bc now enforces**
  (nothing else compared the two: they live in different halves of different files, so a bump to
  either silently inverted the invariant with every check green) (planner 10→16, generator 16→22, verifier 18→24, ideation 20→28, exploration 30→40; reviewer 15→45, the widest gap, because its
  whole-tree fallback is not a wrap-up but a full alternate execution mode DESIGNED to exceed
  the budget — and because a cut-off there is uniquely dangerous: a hard-stop
  before the verdict is written leaves no FAIL, which a reader can take for a pass. The durable guard is the
  verdict-first rule (`agents/reviewer.md` §Inputs: write `PARTIAL REVIEW` + `FAIL
  (inconclusive-partial)` BEFORE the judgment pass, then revise N upward), which degrades to a
  truthful under-count instead of a false green; the ceiling only bounds a runaway;
  healer 14→24 because `HEALER_TURN_BUDGET` can raise the prose budget at runtime and the env var
  cannot raise the ceiling with it; verifier 18→24 because its budget-exhaustion fallback WRITES
  — it withholds the route manifest and files a durable `…-unverified.md` — so a hard-stop before
  the fallback would leave a green, twin-less, unverified spec looking finished). The agent's own fail-safe fires first; the harness only
  catches a genuine runaway. Same shape as the model pins: a rule that lived only in prose now
  also has the harness mechanism behind it, without the mechanism displacing the rule.
  **Caveat: the harness mechanism's reliability is unconfirmed.** `bin/qa-selfcheck` Check 9bc verifies the
  *ordering* of the two numbers, not that `maxTurns` itself fires — anthropics/claude-code#41143
  reports an agent pinned at `maxTurns: 10` running 70+ turns unimpeded, filed and closed
  not-planned. If that holds on the CLI version this toolkit's users run, `maxTurns` is
  best-effort, not a guaranteed backstop, and the agent's own prose-budget self-policing — not
  the harness ceiling — is the fail-safe actually doing the work. Re-verify empirically (drive an
  agent past its stated budget and confirm it is actually cut off) rather than trusting a green
  9bc as proof the runaway case is caught.
- **Parked defects are parked CONDITIONALLY, not `test.fail(true)` (P-14).** An unconditional
  `test.fail(true)` marks a test expected-to-fail for *any* reason — Playwright cannot scope
  which step must fail (playwright#27902) — so a later unrelated regression or a partial fix
  stays folded into the green roll-up: a laundered-green nightly blind spot. Once a
  human has said to park it (`reference/parking.md`; no agent decides that, and the healer's hook
  denies the marker), a known defect is parked **conditioned on the observed defective value** (`test.fail(<observed>
  ===<buggy>, 'bugs/…')`, the Playwright analogue of pytest's `xfail(raises=…)`) with the
  correct-value oracle asserted below it, so a *different* failure surfaces as unexpected.
  Reviewer Check 3 + `/qa-warden:doctor` Check 11c cross-check that a parked marker's bug stays
  `Status: open`, recovering the cleanup signal the conditional form gives up (it
  self-neutralizes silently on fix).
- **No relational / exact-equality oracle key.** The closed 16-key vocab cannot directly
  express "A is byte-identical to B" or "this value *equals* a computed total exactly" —
  `value_between` only bounds one number against constants. This is deliberate (a relational
  key the reviewer couldn't structurally validate would weaken the closed-vocab guarantee).
  Sanctioned workarounds and the recipe for adding a new key beyond the current 16 if a project needs it are in
  `skills/test-case-contract/SKILL.md` §"Honest limit — the relational / exact-equality gap".
- **No request-side oracle, and HAR replay is refused outright.** The `fault:` / `clock:`
  situation steps (`skills/test-case-contract/SKILL.md` §"Situation steps") made the SFDIPOT
  Interfaces/Operations and Time lenses generatable, and they did it **without a 17th oracle
  key**: a stub sets up the situation, the existing 16 assert the app's degradation, and the
  mandatory fired-proof for a response-fabricating stub is a paired `network_response_status`
  — an existing key, discriminating by construction (a stub whose glob misses yields the *real*
  status, so the test goes red rather than silently green). What is still out of reach is the
  **request** side: no key expresses "the POST carried `coupon=QA20`" or "the request set an
  `Idempotency-Key`". Deliberate, same reasoning as the relational gap above.
  `routeFromHAR` replay is not a gap but a **refusal**: a suite served from a recorded HAR
  asserts the frontend against a frozen backend and stays green through every server-side
  regression, inverting the economic thesis at the top of this file. Nothing here records a HAR
  either — a recorded one carries `Authorization` / `Cookie` request headers.
- **Single-vendor multi-agent review shares blind spots.** All-Claude agents converge on
  the same failure modes under adversarial pressure (Nature 2026: a single compromised
  planner drops group accuracy 10–40%). For compliance-relevant specs a human *may*
  optionally re-run the reviewer checks through a non-Claude model — this is **pilot-only**,
  human-invoked, not a default. See `agents/reviewer.md` §"Cross-vendor reviewer note".
- **Plugin fixes do not auto-propagate to already-stamped substrate (F-015/F-016).** A
  Claude Code plugin ships the *brain* (agents + skills, which auto-update on upgrade)
  but the runtime *body* (`package.json`, `playwright.config.ts`, `prod-guard.*`, pinned
  deps) is **stamped once** by the skip-if-exists scaffold. So fixing a bug in a template
  file corrects every *new* project but leaves every *existing* one on the old copy — and the
  project deny-list (correctly) forbids agents from patching those files in place, so there
  is no silent auto-repair. The remedy is deliberately **human-invoked, not automatic**:
  `/qa-warden:doctor` *detects* substrate drift (compares each stamped file against the shipped
  template) and `/qa-warden:init --resync` *repairs* it (force-refresh toolkit-owned files, backing
  each up to `.qa-bak`, preserving `.env`/`CLAUDE.md`/user files and the user's own entries in
  `package.json` and the lockfile). Automatic propagation is
  intentionally not offered — force-rewriting a project's build config on every plugin
  upgrade is more dangerous than a flagged, backed-up, opt-in resync.
- **The `.claude/settings.json` deny-list is defense-in-depth, NOT a hard boundary (S-2).** Claude Code
  matches permission rules on the *command string* (evaluated deny → ask → allow, first match), so it
  cannot inspect an interpreter's program text: with `Bash(awk *)` allowed, `awk 'BEGIN{system("rm -rf …")}'`
  matches the *allow* and the inner `rm` is never independently checked against `deny: Bash(rm *)`. We now
  deny the known escape idioms (`find … -delete`/`-exec`, `awk … system`, GNU `sed …e`), but these are
  substring denies defeatable by whitespace/quoting, and macOS `sed` lacks the `e` command entirely — so
  the sed patterns are Linux-CI-only and leaky. The same limitation means the deny-list cannot stop an
  *allowed* utility from writing a protected file through a side channel: `sort -o <file>`, `cat >`/`tee`
  redirection, `sed`'s `w` command, and `awk '… > "file"'` all write via primitives (`sort`/`cat`/`sed`/`awk`)
  that must stay allowed for the toolkit's own read/parse paths — enumerating every such vector is a losing
  game (which is itself the argument that the deny-list is not, and cannot be, the boundary). By the same
  token the **reviewer** subagent is `Read, Bash` and its read-only contract is prose, not an enforced
  per-agent allowlist (Claude Code scopes `Bash` per *project*, not per *agent*), so it too rests on the
  cooperative-agent assumption below, not on a hard guard. The **real** containment is not the deny-list: it is the
  QA-scoped `Edit(...)` allowlist (it governs the Write tool too) (agents can only write `tests/`,`specs/`,`bugs/`,… ), per-prompt
  approval on anything unmatched, and the macOS OS-level Bash sandbox. Treat the deny-list as raising the
  bar on the *cooperative-agent / accidental-footgun* case, and do NOT rely on it as a prompt-injection
  boundary — a robust guard would need a `PreToolUse` hook over the Bash tool. The `hooks/` layer this
  toolkit does ship is **not** that: it matches `Edit|Write` only, and scopes itself to `tests/**` and
  `page-objects/**` inside a scaffolded QA project. It hardens the assertion contract, not the shell.
- **Green-but-incomplete: an approved case that never became a test.** Distinct from the wrong-spec
  gap below — here the human approved the *right* case, but it was silently dropped between the
  `.cases.md` checklist and the spec's `scenarios:` (the reviewer's Check 1/2 catch green-but-empty
  and 2b/2c/2d catch green-but-wrong, but neither proves an approved case was *built*). This made the
  human approval gate advisory: a lead reading a green suite believed the approved scope was tested.
  **reviewer Check 14** (approved-case traceability, WARN) closes the *silence* — it reads the
  `.cases.md` `> HUMAN APPROVAL` banner and WARNs on any approved case with no scenario and no waiver
  (a "Deferred"/"pruned" banner note or a `# waived:` spec note). It is a WARN, not a FAIL, because
  approval is free-text prose today; the deterministic-FAIL upgrade path is per-row case ids + a
  scenario `covers:` field (see §"Traceability" in `test-case-ideation.md`). A waiver that *fans* a
  case to a sibling spec (`# waived: … → specs/x.md`) only counts as descoping if that spec **exists** —
  otherwise the case is unbuilt AND its stated home is a phantom, so Check 14 keeps the WARN and
  `/qa-warden:coverage` dim-5b lists the dead destination (the case reads as "handled" in both tools while
  nothing tests it). This does NOT close the wrong-spec gap below — it makes the approval gate
  load-bearing, not the completeness of the plan.
- **The un-closeable gap: a wrong spec is un-automatable.** Every defense above guards
  against *drift inside a correct spec*. If the human writes a YAML that does not reflect the
  real business rule, no oracle defense fixes it — metamorphic relations *narrow* the gap but
  do not close it. Completeness of *what* to test is undecidable, which is why the human
  approval gate on the ideation checklist is mandatory and non-negotiable.
- **The reviewer's two residual blind spots inside that gap (F-38/F-39).** Two specific, known ways a
  *wrong-but-agreed* spec slips even the oracle-fidelity checks — both facets of the un-closeable gap above,
  named here so they are a known ceiling, not a surprise:
  - **oracle↔test agreement is not oracle↔reality (F-38).** Check 2d compares the compiled `expect` against
    the oracle *literal* — if the oracle AND the test both assert the same *wrong* value (a "successful login"
    scenario whose oracle and test both key on `url_matches:"/login"` pre-submit), 2d passes because they
    agree; nothing compares either against a real observation. The backstops are the judgment checks (2c,
    title-vs-oracle) and the verifier's step-8b (which injects against the *declared* invariant, not against
    reality). Cheap future assist: capture one real observation at gen time and have the reviewer flag an
    oracle value that matches *no* observed value.
  - **Check 2c's mechanical FAIL is title-anchored, gameable from prose (F-39).** 2c FAILs a
    non-discriminating oracle only when an "exactly one/N" intent appears verbatim in the
    title/`must_fail_when`; the identical under-asserted oracle with that intent in *prose/comments only*
    downgrades to a non-blocking WARN — so softening the title wording ships the same dishonesty green.
    Broadening 2c to parse prose is deferred deliberately: it trades a concrete title-gaming path for added
    false-positive risk on a load-bearing gate.
- **`/qa-warden:init` silently RE-ADDS a permission rule you deliberately deleted.** The
  `.claude/settings.json` merge in `bin/qa-scaffold` is an additive union — the project's
  `permissions.allow`/`deny` arrays are unioned with the shipped template's on every stamp and every
  `--resync`. It cannot distinguish "the user removed this rule on purpose" from "this project predates
  the rule", because a deliberately-deleted rule is *still shipped*, so the deletion comes back. Doctor
  does not warn about it either: Check 9f is deliberately scoped to `mcp__` entries so it does not nag
  the user who removed a rule on purpose. The two decisions were made separately and their combination
  is the real limit — **the user is neither warned nor obeyed.** Deleting a rule permanently requires a
  settings file the toolkit does not write.
  **If this is ever fixed it belongs in the MERGE, not in a check** — a detector cannot read intent.
  (A second argument used to stand here: doctor was itself a resynced file, so a new check reached a
  project one repair behind. Doctor now runs from the plugin, as `skills/doctor/scripts/doctor.sh`, so
  a new check arrives with the plugin update; only the stamped launcher `scripts/doctor.sh` is resynced.)
  The mechanism that does work is a **delivery receipt**: record the
  rule set each stamp actually delivered, and on the next merge treat `(delivered − present)` as a
  tombstone the union must subtract. That discriminates exactly where a template gate cannot — a rule
  absent-and-previously-delivered is a deletion, a rule absent-and-never-delivered is a gap — and it
  ships with the **plugin** (`bin/qa-scaffold` is not in `resync-set.txt`), so it is present on the
  first `/qa-warden:init` after an upgrade.
  Two properties any implementation has to accept, both established before writing one:
  **(a) it is blind for exactly one upgrade** — every project today has no receipt, so the first run can
  only record what it delivers and start honouring deletions from the run after; and **(b) `allow` and
  `deny` are not symmetric.** Honouring an `allow` deletion costs a permission prompt. Honouring a `deny`
  deletion permanently removes one of the deny rails that make writable-path separation real (the
  `Edit(scripts/prod-guard.sh)` / `Edit(playwright.config.ts)` class) — silently, for a decision made
  once, and a `deny` cannot be restored by any other settings file because deny always wins. The
  defensible split is to honour `allow` deletions and, for `deny`, keep re-adding but **say so** — a
  receipt makes the report possible even where the obedience is not granted, which is the half of
  "neither warned nor obeyed" that costs nothing to fix.
- **Plugin scripts call the project's STAMPED helpers, so a helper change must stay compatible with
  older stamps.** The plugin doctor calls the project's `check-last-run.sh`, `spec-links.sh`,
  `post-run-checks.sh`, `bug-status.sh` and `prod-guard.sh`, as `coverage.sh` and `impact.sh` do
  with `spec-links.sh` and `run.sh` with four others; those copies change only on `/qa-warden:init --resync`, so a new plugin
  can meet an old helper until the user resyncs. For the five READ-ONLY helpers (`spec-links.sh`,
  `resolve-spec-path.sh`, `post-run-checks.sh`, `check-last-run.sh`, `bug-status.sh`) the plugin
  scripts ask `lib/stamped-helper.sh` which copy to run: the project's when it is byte-identical to
  the plugin's template, else the plugin's own, with one `WARN` naming the resync. Byte equality,
  not "the call failed": every other helper's exit code is an answer, so an old copy cannot be told
  from a correct "no" by running it. The fallback is safe only because those helpers write nothing;
  `prod-guard*` and anything that writes always run the project's copy. Compatibility still matters where a stamped
  helper calls another (`post-run-checks.sh` → `bug-status.sh`, so `post-run-checks.sh` falls back
  only while the project's `bug-status.sh` is current) and where a skill calls one directly
  (`/qa-warden:report`). `prod-guard-core.mjs` is the case where a stamp can
  be old, current or MIXED: doctor Check 8 warns on guards that predate the core (they still work)
  and fails only on a guard that needs a core the project lacks, which refuses every run itself.
- **Mobile is deliberately out of scope, and the successor is a sibling plugin, not a mode here.**
  Playwright does mobile-**web** emulation only (viewport/touch) — no native iOS/Android — so the entire
  template layer (`playwright.config.ts`, fixtures, `prod-guard.ts`) and the doctor are Playwright-shaped
  and does not transfer. The 2026 substrate pick is **Maestro** (YAML flows, an official MCP server that
  plugs into Claude Code the same way the exploration lane does); **Appium** stays the standard for
  deep/hybrid/system-level coverage but is much heavier to author and heal — an escape hatch, not a
  default. Note that Maestro's "self-healing" is marketing framing, not a documented API; `assertWithAI` /
  `assertNoDefectsWithAI` are the documented features. What would transfer is the **brain**, not the body:
  the closed oracle vocabulary, the intake→ideate→approve lane, the green-but-wrong reviewer checks,
  fail-closed discipline, the prod-guard concept and writable-path separation.

---

## Site routing is tag-based, not path-based

A multi-site suite has to send `admin` specs at the admin baseURL. The obvious mechanism is a
Playwright project with a `testMatch` on `tests/admin/**` — routing by directory. This toolkit
routes by the **`@site:<id>` tag** the generator always emits instead, so `site=admin` alone sends
a spec to the admin baseURL wherever its area folder lives. Area directories stay a pure
organization choice, and `/qa-warden:new-spec refund-partial site=admin` routes correctly without an
`admin/` folder.

**The trap in re-introducing a path-routed project:** Playwright **ANDs** a project's `testMatch`
with its `grep`. So once a project filters on both, a correctly-tagged spec whose area directory
does not match the project path satisfies neither project's full predicate — it matches nothing and
**runs nowhere**, silently. That is not a red — it is an absence: no result is reported for the
spec at all, so nothing in the roll-up distinguishes "never ran" from "was never written."
If a path-routed project is ever added, it must be tag-routed too.

**Site projects are derived, not hand-written.** `playwright.config.ts` is toolkit-owned: it is in
`manifests/resync-set.txt`, so doctor Check 9 flags any local edit and `/qa-warden:init --resync`
overwrites it. Doctor Check 10 used to tell a user with a third site to add its project by hand;
the next resync deleted that project and the site's specs ran in no project. So `app` is the one
literal site project, and every other site gets its project from the environment: a set, non-empty
`BASE_URL_<SITE>` registers project `<site>` (lowercased, `_` → `-`) with grep
`/@site:<site>(?:\s|$)/`. Check 10 holds each `sites[]` entry to the same rule (id lowercase
`[a-z0-9-]`, `base_url_env` exactly `BASE_URL_<ID>`) instead of grepping the config for a
`name:`. Env vars rather than parsing `app.context.md`: that file does not exist until
`/qa-warden:explore` runs, `BASE_URL_*` is already the set both prod-guards screen, and an unset var
(the single-site default) registers nothing — the gating `admin` already had.

## Where the operational facts live

Every fact below has exactly one authoritative home. Do not copy them here — point to them.

| Fact | Authoritative home |
|---|---|
| Oracle vocabulary (the 16 keys) + per-key argument shapes | `skills/test-case-contract/SKILL.md` (the SoT; the whole spec format lives there). It was the §"Test case format contract" section of `templates/CLAUDE.md` until it moved into a skill: CLAUDE.md is loaded into every session and every agent on every turn, and this ~19 KB (~4.8k tokens, about 30% of the file) is needed only by the agents that read or write specs. Those agents preload it through their frontmatter `skills:` (planner, generator, verifier, reviewer, ideation; a preload needs no `Skill` tool, so the reviewer's `Read, Bash` grant is enough), and `/qa-warden:import-cases`, the one main-session skill that maps cases to keys itself, invokes it explicitly. It is `user-invocable: false` rather than `disable-model-invocation: true`, because a skill with the latter cannot be preloaded; `bin/qa-selfcheck` Check 9b arm 2 fails on that flag or on a dropped preload. The file is ~20 KB, past the ~5,000 tokens of a skill that Claude Code re-attaches after a compaction (code.claude.com/docs/en/skills.md; the docs do not say whether that cap also applies to a preload, so it is assumed to). So the rules come first (schema, keys, argument shapes, the duplicate-key rule, the situation-step rules) and the explanatory part (`## Authoring notes and honest limits`) comes last. Check 9b arm 3 fails if any normative anchor starts past byte 17,500 (5,000 tokens at 3.5 chars/token). That is an ordering guard rather than a size cap, because the tail past the limit is explanation and a cap would mean cutting it. Keys are ENUMERATED (an actual editable list) in `agents/planner.md`, `agents/generator.md`, reviewer Check 4, and `scripts/oracle-keys.txt` — **those** are the sites to change in the same commit when adding/removing a key. `/qa-warden:new-spec` and `/qa-warden:review url=<url>` **defer** to the skill and hold **no key list** (defer-only — nothing to edit there; F-03). The arg-shape table lives in the skill + `planner.md`/`generator.md` (reviewer defers to the skill for the arg-shape *contract*, though Check 4 does state shapes inline as counter-examples — so treat reviewer as a fifth, unguarded mirror). **The skill <-> planner.md pair is guarded by `bin/qa-selfcheck` Check 9bb** (it ran in doctor until it was recognised as plugin-source-only), which compares shape EXPRESSIONS only (trailing prose deliberately differs and is not compared). generator.md's Oracle->expect mapping and DOCUMENTATION.md's numbered table are NOT comparable with that extractor — generator states shapes as INSTANTIATED examples (`{ locator: ..., n: 3 }`), DOCUMENTATION.md as a numbered table with shortened notes — so **`bin/qa-selfcheck` Check 9be** guards those two on the one thing that survives every format: the set of ARGUMENT NAMES, which is precisely what a mis-compile gets wrong (`{ count }` for `{ locator, n }` → the generator reads `.n` and drops the assertion). Normalising to arg names is also what keeps it quiet: `{ cookies?, localStorage? }` and `{ cookies?: [...], localStorage?: { key: value } }` compare equal. generator legitimately pins only 13 of 16 (attribute_equals / element_state / network_response_status are grouped as "straightforward one-line expect mappings"), so absence there is silent and only a pinned shape is compared. **reviewer Check 4 remains hand-kept** — it states shapes inline as prose counter-examples, deliberately quoting WRONG shapes (`count_equals: { count: 1 }`) beside right ones, so an arg-name extractor cannot tell a counter-example from a claim without reading the sentence. Change all ENUMERATING copies in one commit. |
| Reviewer checks (the full check suite) | `agents/reviewer.md` |
| Command catalog + workflow order | skill frontmatter under `skills/**`; `skills/help/SKILL.md` (or run `/qa-warden:help`) |
| Skill invocation policy (who may invoke each `/qa-warden:*`) | The `disable-model-invocation:` / `context:` frontmatter of each `skills/*/SKILL.md`, plus §"Why the invocation policy is what it is" below for the reasoning. Every skill is one of three shapes — see that section before adding a new one. |
| Page-object reuse rules | `templates/CLAUDE.md` §"Page-object reuse layer" |
| Subagent roster (models, tools, who-writes-what) | `templates/CLAUDE.md` §"Subagent roster" + `agents/**` |
| Prod-guard, env-loading, writable-path policy | `templates/CLAUDE.md` (policy). The shell guard implementation is `templates/scripts/prod-guard.sh`; the enforced `globalSetup` layer is `templates/scripts/prod-guard.ts`, and `templates/scripts/prod-guard-fixture.ts` carries it into every spec that imports the `fixtures/test.ts` barrel, whatever the config. All take their verdict from `templates/scripts/prod-guard-core.mjs` (dependency-free ESM: the .ts imports it, the .sh runs it with node), so there is no hand-mirrored logic to keep in lockstep; `bin/qa-scaffoldtest` section 9 runs one URL table through both. |
| Test-case ideation — operational mechanics (lens definitions, per-kind processes, artifact shapes) | `skills/intake/SKILL.md` + `agents/ideation.md` + the templates under `templates/specs/_context/_templates/`. The rationale + research grounding live in `reference/test-case-ideation.md` (which, per the maintenance rule below, must not restate the mechanics). |
| PR/Slack summary shape (totals, failures table, signature grouping, value ledger) | `skills/report/reference/report-template.md` — sole owner (moved out of `skills/report/SKILL.md` §"Template", which now points at it, to keep the skill under the ~5k-token ceiling), alongside the SCOPE line it derives from `--grep` in `.config.argv`. The shape used to live in a separate `report-summarizer` skill that `/qa-warden:report` pointed at; the two carried divergent copies (report said "top 5 failing tests" vs. the summarizer's top-3-by-signature) and needed doctor Check 22 to police the split. Both that second file and that check are now retired — one file owns the shape, so there is no pointer to dangle. |

### Why the invocation policy is what it is

Custom commands were merged into skills upstream, so `commands/x.md` and `skills/x/SKILL.md`
both produce `/qa-warden:x`. This plugin uses `skills/` exclusively (`bin/qa-selfcheck` Check 9d fails if a
`commands/` directory reappears) — the command side supports neither `context: fork` nor
`allowed-tools` nor bundled files. Three shapes, and a new `/qa-warden:*` must pick one deliberately:

- **`disable-model-invocation: true`** — a user types it, Claude never reaches for it. Every
  skill with side effects: writes source or specs, deletes, drives a browser, or records a
  human decision. `/qa-warden:approve` is the load-bearing case — it stamps the HUMAN APPROVAL banner
  that reviewer Check 14 reads, so a model able to invoke it could rubber-stamp its own test
  plan and the gate becomes fiction. `/qa-warden:retire` and `/qa-warden:init` are the destructive cases.
  The flag blocks only the skill, not the agent the skill wraps, so the planner, generator and
  healer descriptions name their command and say not to delegate to them directly. A "use
  proactively" there would send Claude around `gen`'s verifier and `heal`'s sentinel loop.
  `/qa-warden:run` is the exception the other way: Claude may already run `npx playwright test`
  unprompted, so the flag there would block only the guarded wrapper, and `run` stays model-invocable.
- **`context: fork` + `background: false`** — read-only analysis whose working output is bulky
  and whose *conclusion* is small. The fork keeps the walk out of the caller's context.
  **Constraint: the caller sees ONLY what a forked skill returns**, so every forked skill must
  say so in its body and return its full result, never a summary. A skill that interviews the
  user, or that already delegates to a subagent, must NOT be forked — a fork cannot pause for
  an answer, and forking a delegator just double-nests. **A fork also cannot write a file whose
  basename matches `report*.md` / `summary*.md` / `findings*.md` / `analysis*.md` (any case)** — Claude Code refuses those `Write`s
  from any subagent (anthropics/claude-code#44657, no opt-out), which is why `/qa-warden:report`
  runs inline while `coverage`, `impact` and `doctor` stay forked.
- **default (neither)** — read-only, cheap, and safe for Claude to reach for on its own.
  `/qa-warden:explore` MUST stay here: `agents/planner.md` and `agents/healer.md` both STOP on stale
  context and rely on the orchestrator re-running `/qa-warden:explore` and re-invoking them.
  `disable-model-invocation` there silently converts a documented-automatic handoff into a
  manual step. This was found and reverted during the migration; do not re-add it.

The general test: **can some agent or documented workflow reach this skill without a human
typing it?** If yes, it cannot be `disable-model-invocation: true`, however side-effecting it
looks.

**Maintenance rule:** if you find yourself about to document a mechanic here (a key, a
check, a command), stop — it belongs in one of the homes above. This file only holds the
reasoning that would still be true if that mechanic changed.

**F-ids:** comments across the plugin cite finding ids (`F04`, `F15`, `F-017`, `F51`, …).
These are historical review-pass anchors, not references — they resolve to no file in this
repo; the surrounding comment carries the actual failure mode. Treat them as changelog
breadcrumbs and do not add new ones without the failure description alongside.
