# Tutorial: author your first test

**You will learn to:**
- turn a plain-language feature into an AI-written [Playwright](glossary.md) test,
- watch that test pass,
- **prove it would catch a bug** — so you know what "green" is worth.

This is a guided walkthrough. Follow it top to bottom, in order. Every step shows what you'll
see back, so you always know you're on track. When you're done you'll have one real, passing,
human-readable test — and you'll have seen the plugin do the thing that makes it different:
**refuse to pass when the check is a lie.**

**Time and cost:** allow about 40 minutes and $6 of model calls for one small test (one measured
run; yours will differ), plus the install. Expect many permission prompts along the way.

> **What this runs against.** You run this against **your own app** on a non-production URL
> (localhost or staging). It uses a sign-in flow as the example — substitute your own
> feature names; the shape is identical. *(A zero-setup bundled demo app is on the
> roadmap — until then you supply the app.)*
>
> **You don't write or read test code.** The AI writes the [test](glossary.md) (the
> TypeScript). You read the human-readable [spec](glossary.md) and watch a video — that's
> the whole review surface. New words link to the **[glossary](glossary.md)**; you don't
> need to learn them first.

---

**Contents**

- [Before you start](#before-you-start)
- [Step 1 — stamp the project](#step-1--stamp-the-project)
- [Step 2 — let the AI look at your app](#step-2--let-the-ai-look-at-your-app)
- [Step 3 — draft the spec](#step-3--draft-the-spec)
- [Step 4 — compile it and run it green](#step-4--compile-it-and-run-it-green)
- [Step 5 — let the gatekeeper check it](#step-5--let-the-gatekeeper-check-it)
- [Step 6 — run the smoke gate](#step-6--run-the-smoke-gate)
- [Step 7 — prove the test doesn't lie (no code needed)](#step-7--prove-the-test-doesnt-lie-no-code-needed)
- [What just happened](#what-just-happened)
- [Where to go next](#where-to-go-next)

## Before you start

You need, once:
- the plugin installed — run these two commands in Claude Code:
  `/plugin marketplace add its-magdy/qa-warden`, then
  `/plugin install qa-warden@qa-warden --scope project`,
- **your app running and reachable** on a **non-production** URL (localhost or staging),
- a **test account** that already exists in that app (an email + password you can use) — unless
  your app has no login.

No Playwright knowledge required.

---

## Step 1 — stamp the project

```
/qa-warden:init
```
Run this **once** per project. It drops the runtime files in (config, scripts, a policy file,
a `.env.example`, and a `.env` made from it) and installs dependencies. You'll see one
`[qa-scaffold] created <file>` line per file, then `[qa-scaffold] done.` and a short **`Next:`**
list of the commands to run — the same path this tutorial walks you through.

Now **open the `.env` that init created** and set the URL and the test account — **never point at
production:**
```
BASE_URL_APP=http://localhost:3000        # your localhost or staging (a URL, not a real site)
QA_USER_EMAIL=member@example.test          # your existing test account
QA_USER_PASSWORD=your-test-password
```
No login in your app? Leave `QA_USER_*` blank: explore then drafts the site as `auth_mode: none`
(tests run signed-out) with a `# REVIEW:` line for you to confirm.

Check it worked: run `/qa-warden:doctor` — a healthy setup prints a short summary with **no ❌ blockers**. If it warns that `BASE_URL_APP` is empty or a placeholder and says "Setup is NOT ready yet — fill in .env", fix `.env` first. Doctor is read-only and **offline**: it confirms your config files, scripts, and the stock `.env` variables (including `BASE_URL_APP`) are in place — it does **not** reach `BASE_URL_APP` over the network. The next step (`/qa-warden:explore`) is what actually opens your app in a browser and confirms the URL really works.

## Step 2 — let the AI look at your app

```
/qa-warden:explore
```
The exploration agent opens your app in a real browser and writes a short **[context](glossary.md)**
file (`specs/_context/app.context.md`) describing what it found — the sites, how login works,
the naming. The **first** run writes it as a `draft:` — open that file, fix anything wrong, and
confirm it: delete the `draft:` line and the `> REVIEW:` banner, resolve any `# REVIEW:` notes,
and set `last_verified:` to today's date.

> You're teaching the AI the lay of the land once. **Heads-up:** the first time you run
> `/qa-warden:new-spec` for a new area (next step), it will *also* do a one-time deeper exploration of
> just that area — so Step 3 may open the browser again for a moment. That's expected.

## Step 3 — draft the spec

```
/qa-warden:new-spec auth/login "a member signs in and lands on their task list"
```
`auth/login` is the **[area](glossary.md)/feature** you're testing — a real value you type, not a
placeholder. The text says what is correct; leave it out and you are asked. The planner opens the sign-in screen and
writes a **[spec](glossary.md)** at `specs/auth/login.md`. It starts with the part that is yours to approve:

```markdown
## This test fails if…

1. [human] the tasks page does not appear after sign-in
2. [observed] the page heading is not "My tasks"
```

**This is your one job:** read the list and ask *"would this catch the bug I care about?"* `[human]` lines came
from you. `[observed]` lines only say what the app does today, and the app may be wrong, so the next step stops until
you confirm them. Right? Reply `confirm all`, or `confirm 2`. Wrong or missing? Say what should happen.
For example, this list notices when the tasks page does not appear. It would *not* notice an empty list under a
"My tasks" heading; for that, ask for a line about a task you know is there.

Below the list, under "Machine detail", is the same thing for the agents: the fenced **[oracle](glossary.md)**. You do
not have to read it. If it differs from the list, the list wins.

```yaml
name: successful login
tags: [smoke, auth]                 # @smoke = the fast gate Step 6 runs
site: app                           # which app (matches app.context.md)
data:
  user:
    email: "member@example.test"    # inlined into the step below
    password_env: "QA_USER_PASSWORD" # the password comes from your .env, never written here
steps:
  - "Go to the login page"
  - "Fill Email with {{data.user.email}}"
  - "Fill Password with the test account's password"
  - "Click Sign in"
oracle:                             # closed vocabulary — 16 allowed keys
  url_matches: "/tasks"             # we land on the task list
  text_visible: "My tasks"          # the page actually rendered
must_fail_when:                     # defects this test has to catch
  - "the tasks page does not appear after sign-in"
```

The **[must_fail_when](glossary.md)** entries are the defects Step 4 simulates to prove the test can fail. (The password
is never written in the spec — it comes from `QA_USER_PASSWORD` in your `.env`.)

## Step 4 — compile it and run it green

```
/qa-warden:gen specs/auth/login.md
```
`/qa-warden:gen` runs **two** AIs in a row. First the *generator* turns the spec into a real
[test](glossary.md) at `tests/auth/login.spec.ts`, runs it once, and leaves it **green**. Then a
second AI — the *verifier*, which did not write the test — checks that the green means something.
For every `must_fail_when` (or `fail_if`) rule in the spec, it simulates the defect and confirms
your test actually turns **red**. It does this inside the test browser, by faking a server response
or changing the page, and then removes the fake. Your app's code is not changed. Here it makes the
tasks page fail to appear after sign-in, and a check from your oracle (the `/tasks` address or
"My tasks") has to fail.

An assertion that stays green even when the thing it checks is broken is the one failure this whole
toolkit exists to catch, and the AI that wrote the assertion is the last one you'd ask to grade it.

The report says **CATCHES** for each defect the test caught. If
it says **BLIND**, the test missed the defect: the verifier files it in `bugs/`, sets the test aside, and
the spec needs a stronger check.

The verifier also saves a short **`.webm` video** of the run — open it and watch the AI drive your
real sign-in flow. *That video is your proof it tested the real thing* — you never read the
`.spec.ts`.

## Step 5 — let the gatekeeper check it

```
/qa-warden:review
```
The **[reviewer](glossary.md)** checks that every step is actually asserted, every assertion is in the
closed vocabulary, and nothing is green-but-empty. You'll get a short report ending in **PASS** or
**FAIL**. It is a report, not a lock: it runs here, not in CI, and nothing stops a merge by itself. Fix a
FAIL before you merge, or have your team require a person's approval on each pull request.

## Step 6 — run the smoke gate

```
/qa-warden:run mode=smoke
```
Runs the `@smoke`-tagged tests with **no AI in the loop** — exactly what your nightly does, at
~$0. The summary leads with a one-line roll-up like `SMOKE: PASS (1/1)`. The test passes — **but passing isn't the point yet.** A green test
only matters if it would go *red* on a real problem. Let's prove it does.

---

## Step 7 — prove the test doesn't lie (no code needed)

In Step 4 the verifier faked a broken page and kept the check. Now try the reverse yourself. A
passing test is worthless if it passes no matter what, so here's how to prove yours is real — by
making the check *false* and watching it refuse to stay green:

1. Open `specs/auth/login.md`.
2. Change "My tasks" to something the app never shows, e.g. "Totally wrong text", in both places: line 2 of the
   list and `text_visible:` in the `oracle:`. (Change only one and `/qa-warden:gen` stops on the mismatch.)
3. Recompile: `/qa-warden:gen specs/auth/login.md`. Because the oracle is now deliberately false, the test
   **can't pass** — `/qa-warden:gen` runs it once and reports it **red ❌ right there**. The generator
   is not allowed to loosen an assertion to go green, and a wrong expectation isn't a product bug, so it stops
   and reports red. `/qa-warden:run mode=smoke` then shows it red too.

It goes **red ❌**, with the failing step and a link to a **[trace](glossary.md)** — open it at
[trace.playwright.dev](https://trace.playwright.dev) (no install) and *see* every step and where
it stopped. **This is the whole point:** the oracle said "Totally wrong text" must be visible, the
app didn't show it, so the test refused to pass. Now change both back to `"My tasks"`,
re-run step 3 (`/qa-warden:gen` again), and it's green again.

> **What happens in real life when a test goes red.** You won't hand-break tests — the nightly
> does it for you. When a run fails, you run `/qa-warden:heal <test-id>` (the `<test-id>` is printed in
> the red output). The **[healer](glossary.md)** reads the trace and:
> - if a button just moved or was renamed (**locator drift**), it patches the [locator](glossary.md)
>   and the test goes green — *it is not allowed to change what you asserted* (a hook
>   catches many such edits, not all);
> - if the app itself is genuinely broken, it never "fixes" the test to hide the bug: the bug is
>   **filed in `bugs/`** and the test stays **red on purpose** until the app is fixed, or until *you*
>   decide to park it as a known failure (reply `park bugs/<slug>.md`);
> - if your app's wording changed on purpose, it hands the spec back to the planner to update the
>   oracle — it is told **not** to silently rewrite your check.
>
> That boundary — fix the plumbing, never quietly weaken the contract — is why a green suite here
> means something.

---

## What just happened

You went from a plain-language feature to a test that **passes when the app is right and fails
when the page is broken or the check is wrong** — and you never wrote or read test code. The AI drafted; you read the
spec and watched the video; the verifier and the reviewer checked it; and you saw the test refuse to lie.

**Honest limit (so green stays meaningful):** a test is only as good as its oracle. The plugin
fights weak oracles hard (the reviewer, `must_fail_when`, metamorphic twins), but **no tool can
prove an oracle is *complete*.** That's why your one standing job is the habit from Step 3: for
each spec, read the list and ask *"would this catch the bug I actually care about?"* If you're
unsure, that's the signal to ask a developer. The guards have limits as well: see
[what they do not cover](reviewing-without-code.md#the-honest-limits--when-to-bring-in-a-developer).

## Where to go next

- **Test your own feature:** `/qa-warden:new-spec <your-area>/<your-feature> "<what should happen>"`, then repeat steps 3–6.
- **Not a coder, but you're the one signing off?** Read **[reviewing-without-code.md](reviewing-without-code.md)** — how to judge a test by its list + video (never the code), and the moments the plugin stops for your decision.
- **You already have manual test cases?** Run `/qa-warden:import-cases <area/feature>` with your export — see **[how-to-import-manual-cases.md](how-to-import-manual-cases.md)** for the full walkthrough.
- **A P1 / money / compliance flow?** Use the **[rigor lane](glossary.md)**:
  `/qa-warden:explore mode=area site=<id> area=<area>` → `/qa-warden:intake` → `/qa-warden:ideate` → `/qa-warden:approve` before `/qa-warden:new-spec` — it pins *what correct means* first.
- **Stuck / what's next?** Ask `/qa-warden:help` from inside your project.
- **Every command, in full:** the repo's `DOCUMENTATION.md` — or, from inside a project, ask `/qa-warden:help <command>` (every command self-documents; use this if you only have the installed plugin and not the repo checkout). **Why it works this way:** `DESIGN.md` (beside this file).
