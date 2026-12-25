---
description: Compile a Markdown+YAML spec into a Playwright .spec.ts via the generator subagent.
argument-hint: "<spec-path or area/feature> [site=<id>] [keep-video]"
allowed-tools: Bash(bash "${CLAUDE_SKILL_DIR}/scripts/spec-ready.sh" *)
disable-model-invocation: true
---

Compile `$ARGUMENTS` into a matching `.spec.ts` under `tests/` using the same
kebab-case basename. This is a **two-agent** command and you are the orchestrator:

1. **`generator`** (uses `@playwright/cli`) compiles the spec and runs it once to green.
   It runs SERIALLY in the main working tree against the real `node_modules`/`.env` —
   it needs no initial commit.
2. **`verifier`** then grades that green: metamorphic twins, per-invariant fault
   injection, honest scenario naming, the confirmation video, and finally the route
   manifest.

**Invoke them as two separate subagent calls, and never collapse them into one.**
No subagent can spawn another, so the handoff routes through you. The separation is
the point: the agent that wrote an `expect(...)` must not also decide whether it catches
the injected defect — its cheapest path is to claim it does, and the resulting
`// verified:` comment is durable evidence reviewer Check 2b trusts. Pass the generator's handoff (run log, step-5 route sweep, any
`<feature>.oracle.ts`) into the verifier verbatim, but do **not** add your own opinion
about whether an oracle looks sound — the verifier's verdict has to come from a run.

**No argument given?** If `$ARGUMENTS` is empty, do **NOT** proceed — print the block below
verbatim and stop, so the user has a concrete command to copy:

```
Usage:  /qa-warden:gen <spec-path or area/feature> [site=<id>] [keep-video]
Compile ONE spec into a runnable test. For example:

  /qa-warden:gen specs/auth/login.md      compile the spec you just drafted
  /qa-warden:gen auth/login               the same spec, by area/feature
  /qa-warden:gen tasks/update-task        compile the update-task spec

First time? Follow ${CLAUDE_PLUGIN_ROOT}/reference/tutorial-first-test.md.
```

**Safety rail (CLAUDE.md §Environment):** run `bash scripts/prod-guard.sh` first — STOP and ask the user to confirm in-chat if it exits non-zero. The subagent's live-snapshot steps drive `playwright-cli` against `$BASE_URL_<SITE>` — only the `npx playwright test` half is covered by the enforced `globalSetup` guard; the CLI-driving half has no backstop but this check.

**Normalize the spec argument first.** Accept the bare `<area>/<feature>` form
(what users learn from `/qa-warden:new-spec`, `/qa-warden:intake`, `/qa-warden:ideate`) as well as a
full `specs/<area>/<feature>.md` path, resolved via the canonical resolver
(missing script → re-run `/qa-warden:init` to stamp it):

```bash
bash scripts/resolve-spec-path.sh spec "$ARGUMENTS"   # prints the spec path
```

So `/qa-warden:gen checkout/coupon` maps to `specs/checkout/coupon.md`, while a full
`specs/checkout/coupon.md` path is used as-is. `/qa-warden:gen` reads `site:` from the
spec's own YAML, so a stray inline `site=…` flag (users carry it over from
`/qa-warden:new-spec`) is not needed here — the resolver strips any `key=val` token and
resolves on the bare path token, so `/qa-warden:gen checkout/coupon site=app` still
maps to `specs/checkout/coupon.md` instead of a broken `…coupon site=app.md`.
Compile the spec at the printed path; type that path literally in every later step.

**Then ask whether it may be compiled, before you start an agent:**

```bash
bash "${CLAUDE_SKILL_DIR}/scripts/spec-ready.sh" check <spec-path>
```

- **exit 0** → go on. An older spec without a "This test fails if…" list also passes.
- **exit 2** (no such spec) or **exit 3** (a line nobody confirmed) → print the script's output and **end the turn**. Start no agent. Never change a
  mark on your own, however right the line looks; headless, the run ends here.
- The user replies `confirm all` or `confirm <numbers>` → make the mark `[human]` with `Edit` on exactly those lines (remove any `[observed]` inside them, add the mark where it
  is missing), name any line still open, and end with "Now run `/qa-warden:gen <area/feature>` again." Do not compile in that turn: the check
  above is pre-approved only when the user starts this command. They say what should happen instead → `/qa-warden:new-spec <area/feature> "<their words>"` is theirs to run.

If the generator returns `SPEC MISMATCH`, stop the same way: show the line and the YAML item, and give the `/qa-warden:new-spec` command that
makes the YAML follow the list.

Requirements the generator must honour:

- Locators: the 7 official `getBy*` factories only — `getByRole`, `getByText`, `getByLabel`, `getByPlaceholder`, `getByAltText`, `getByTitle`, `getByTestId` (no XPath, no CSS). Prefer `getByRole` with an accessible `name:`; `getByText` for assertion targets, not click actions.
- Auto-waiting assertions — **never** `page.waitForTimeout`.
- At least one failable `expect(...)` per oracle item and none without one; for a region's
  structure prefer `toMatchAriaSnapshot()`, which must still trace to oracle items (generator
  Hard rules 3–4).
- Closed oracle vocabulary only (the `test-case-contract` skill, which the generator and verifier preload).

**Process scenarios SEQUENTIALLY if the spec contains multiple** (YAML
`scenarios:` array or multiple fenced oracle blocks) — compile one at a time
in the main working tree so each pass can reuse and extend the page objects
the earlier ones created.

**The spec must be confirmed green before declaring done — and the two agents'
own runs satisfy this.** The generator runs the compiled test as its Process
step 7; the verifier runs it again under fault injection (8b) and once more for
the video (8d). So do **NOT** re-run it yourself after either agent returns green
— that adds wall-clock for zero signal. Only verify that the generator reported
green, the verifier reported every declared invariant CATCHES, and the route
manifest exists. If you ever DO need a manual run (e.g. the generator
returned without a run log), use
`npx playwright test tests/<area>/<feature>.spec.ts --retries=0 --reporter=line --output=artifacts/gen-run/<area>-<feature>`
— the **compiled test path**, not the spec path, and `--reporter=line` is load-bearing
(same clobber-guard as `/qa-warden:heal` / `/qa-warden:batch-fix`; why: CLAUDE.md §Reporting
pipeline). If the generator reports red, do **not** invoke the verifier and do not
hand it off as "done" — the verifier refuses an unverified spec, so that round trip
is pure waste; route to the healer (`/qa-warden:heal artifacts/gen-run/<area>-<feature>/<id>`) or back to the planner instead. **Red because the app is wrong**
(the generator filed a `bugs/` file): leave the test red and tell the user. They fix the app, or
reply `park bugs/<slug>.md`; only then add the marker, as `${CLAUDE_PLUGIN_ROOT}/reference/parking.md`
says, and invoke the verifier, telling it which scenario the user parked. It grades the others and
leaves the parked one unverified, with no manifest, until the bug is fixed, the marker is out and
`/qa-warden:gen` runs again. Neither agent
self-commits — they leave the green, verified test for the caller to commit.

**If the generator stops early or returns `PARTIAL`** (turn budget reached, truncated
hand-back, no run log), re-invoke or resume the **generator** in the foreground, quoting the
PARTIAL line so it picks up where it stopped. Do not compile or repair `tests/**` in the main
session yourself: a main-session edit escapes the generator's hard rules and the hooks'
agent arms, so nothing checks it (run-01, O-74: seventeen unguarded edits). A parking marker the user asked for is
the one exception. A backgrounded
resume is lost when a headless turn ends, which is why "foreground" is part of the rule.

**Routing the verifier's three blocking outcomes** (it cannot spawn anyone either,
so each comes back to you):
- **BLIND oracle** — the compiled oracle stayed green under injection and the oracle
  as *declared* cannot catch the defect. The verifier has already filed
  `bugs/<date>-…-blind-<slug>.md` and `test.fixme`'d the scenario. Hand the spec back
  to the **planner** to strengthen the oracle; re-run `/qa-warden:gen` after.
- **Mis-compiled oracle** — the oracle key is right but the compiled `expect` reads
  the wrong locator/value, quoted as `<file>:<line>`. Re-invoke the **generator** on
  that spec, then the **verifier** again. The verifier is forbidden from editing
  assertions itself; that prohibition is what makes its verdict worth trusting, so do
  not ask it to "just fix it".
- **Twin disagreement / no manifest** — the spec did not ship. Do not commit it and
  do not paper over the missing manifest by writing one yourself.

On green *and verified*, `/qa-warden:gen` also emits (a) metamorphic twins at
`tests/<area>/<feature>.metamorphic.spec.ts` (new specs only) and (b) a **route
manifest** at `artifacts/route-manifests/<area>/<feature>.json` — the data source
`/qa-warden:impact` intersects for requirement-change-cascade analysis. So a spec is not
fully "generated" until its manifest exists; without any manifests, `/qa-warden:impact`
cannot run — it exits with a "NO MANIFESTS FOUND" error (there is no grep fallback),
so generate specs (which writes their manifests) before running impact analysis.

**Confirmation video (new specs).** Green means the assertions passed — not that
the test drives the flow the QA *intended* (it could click a wrong-but-equivalent
path). So for a **brand-new** spec the verifier's final step (8d) re-runs the
parent spec once with `QA_KEEP_VIDEO=1`, which keeps the `.webm` even on a pass
(`playwright.config.ts` is `retain-on-failure` by default). **Surface that video
path in your handoff** — e.g. `📹 review: artifacts/review-video/<area>-<feature>/<id>/video.webm`
— and tell the human to watch it to confirm intent, then delete `artifacts/review-video/` once
satisfied (the video is disposable, human-only; no agent reads it). Only the parent
spec's video is kept — never the twin or fault-injection runs, so the human never
opens a deliberately-red injected run by mistake. This is local authoring
wall-clock only; the nightly/CI never sets `QA_KEEP_VIDEO`, so the $0 replay
promise is untouched.

**Force a video on a re-run: `keep-video`.** 8d fires only on a spec's *first*
green. To get a fresh confirmation video for an **existing** spec (e.g. after an
edit), pass the `keep-video` token — `/qa-warden:gen checkout/coupon keep-video`. Look for it
in the arguments yourself (no shell `case`) and pass it through to the
verifier, which honours it as the explicit request 8d's re-run carve-out names. If
you need the video after the fact (the verifier already returned), run the compiled
test yourself with the flag:
`QA_KEEP_VIDEO=1 npx playwright test tests/checkout/coupon.spec.ts --retries=0 --reporter=line --output=artifacts/review-video/checkout-coupon`,
then report the `.webm` path. The spec path still resolves cleanly: the resolver
takes the FIRST bare token as the path (`checkout/coupon`) and ignores any token
after it, so a trailing `keep-video` never corrupts the resolved path.

**End with the next step.** Verified green: "Next: `/qa-warden:review <area/feature>`, then commit." Anything else: name what blocks it and
the one command that moves it on.
