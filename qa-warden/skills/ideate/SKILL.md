---
description: Enumerate a CHECKLIST of candidate test cases for a feature/bug/enhancement via the ideation subagent (SFDIPOT lens fan-out + de-dup + risk-rank + completeness critic). Reads the .basis.md; produces .cases.md for you to approve/prune. Does NOT write specs or tests. PRECONDITION — a `.basis.md` must exist (run /qa-warden:intake first).
argument-hint: "<area/feature> [site=<id>]"
disable-model-invocation: true
---

Delegate to the `ideation` subagent to turn the feature's **test basis** into
a reviewable **candidate-case checklist** — the "decide *what* to test" step that sits
between `/qa-warden:intake` and `/qa-warden:new-spec`.

**No argument given?** If `$ARGUMENTS` is empty, do **NOT** proceed — print the block below
verbatim and stop:

```
Usage:  /qa-warden:ideate <area/feature> [site=<id>]
List candidate test cases for ONE feature (run /qa-warden:intake first to capture its basis). For example:

  /qa-warden:ideate auth/login            brainstorm cases for sign-in
  /qa-warden:ideate account/edit-profile  brainstorm cases for editing a profile

First time? Follow ${CLAUDE_PLUGIN_ROOT}/reference/tutorial-first-test.md.
```

Design rationale (maintainers, not required to run): the plugin's
`reference/test-case-ideation.md`.

Parse `$ARGUMENTS` for `<area/feature>` and optional `site=` (default `app`; must match a
`sites[].id` in `specs/_context/app.context.md` — same rule as `/qa-warden:intake`), and pass the
RESOLVED basis path to the subagent in the delegation prompt — never leave `<site>` for it to guess.

**Does the checklist exist already? Check before you delegate.** Look for
`specs/_context/<site>/<area>/<feature>.cases.md`.

- **It does not exist** → delegate with `mode=new`.
- **It exists** → read it and ask the user, with `AskUserQuestion`, before anything is written. A new
  run can wipe the approvals, the row ids that specs refer to, imported cases and hand edits. Say in the question what
  is in the file: whether it has a dated `> HUMAN APPROVAL` banner, and how many rows are approved
  (`☑` or in the banner's scope), deferred, waived, pruned, imported and unreviewed. The choices:
  - **Add new cases only** (recommended) → `mode=add`. Every existing line stays as it is. New rows go
    under "Not approved yet", and `/qa-warden:approve` then asks about those rows only.
  - **Start over** → `mode=replace`. The question must say that this discards the recorded approval and the
    row ids, and that git can bring them back only if the file is committed.
  - **Cancel** → stop, nothing changes.

If `AskUserQuestion` is unavailable, ask the same in plain chat and wait for the reply. Running
`/qa-warden:ideate` is not a yes, and neither is silence: with no answer, stop. Pass the chosen `mode=`
in the delegation prompt.

The subagent reads
`specs/_context/<site>/<area>/<feature>.basis.md` and:

1. **Routes on `kind:`** in the basis — `feature` (broad SFDIPOT fan-out), `bug`
   (narrow: regression case + metamorphic twins + bug-class scan), `enhancement` (new
   cases + `/qa-warden:impact` regression set), `refactor` (regression + invariance twins),
   `characterization` (narrow: one golden-master pin of observed behavior per pinned
   rule — every row carries `(provisional pin)` + the `@characterization` tag, no
   `must_fail_when:`; the invariant is "unchanged", not "correct").
2. **Rotates the full SFDIPOT lenses** (Structure/Function/Data/Interfaces/Platform/Operations/Time +
   error-guessing), logging every empty lens explicitly — never a silent skip.
3. **De-dups, risk-ranks** (NIST single-factor+pairwise first; RCRCRC change-proximity).
4. **Runs the completeness critic** — WARN on thin lenses; FAIL only on a declared-but-
   absent non-functional need (deterministic contradiction).
5. **Writes** `specs/_context/<site>/<area>/<feature>.cases.md`, grouped by rule so each
   group maps to one spec (its examples → that spec's `scenarios:`). With `mode=add` it edits the
   existing file instead and leaves every line a human approved alone.

## Preconditions (the subagent enforces, but check first)
- The `.basis.md` MUST exist. If not, run `/qa-warden:intake <area/feature>` first.
- Blocking 🔴 open questions in the basis MUST be resolved first — ideation refuses
  otherwise (you cannot enumerate cases honestly against an unknown oracle).

## After it returns
- After `mode=add`: pass on the approved rows the subagent says no longer match the basis. Nobody
  changed them; the user decides at `/qa-warden:approve`.
- → Run `/qa-warden:approve <area/feature>` — the structured in-chat approve/prune round that
  mints row ids and records the `> HUMAN APPROVAL` banner reviewer Check 14 reads.
  (Fallback, offline: approve/prune by editing the file and write the banner yourself —
  same format; the command is the paved path, not the only path.) This is the human gate;
  do not rubber-stamp: completeness is undecidable and the critic's recall is unvalidated,
  so a thin lens is a prompt for *your* judgment, not a guarantee. For each approved group,
  `/qa-warden:approve` prints the exact `/qa-warden:new-spec … basis=<area>/<feature>` line; run those.
- For `bug`/`enhancement`: remember the full suite still runs as the safe-fallback
  regression (`npx playwright test`) — impact selection never replaces it.

## Hard rules
- This command NEVER writes `tests/**` or a `.spec` — checklist only.
- Do not skip the human approval step. The whole point of a separate `ideate` stage is
  to catch a missing/wrong case at the cheapest point, before it is baked into code.
