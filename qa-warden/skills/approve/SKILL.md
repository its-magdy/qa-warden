---
description: Record human approval of an ideated case checklist — mints stable row ids and writes the > HUMAN APPROVAL banner reviewer Check 14 (and the planner) read. PRECONDITION — a `.cases.md` must exist (run /qa-warden:ideate first).
argument-hint: "<area/feature> [site=<id>]"
disable-model-invocation: true
---

Record the human approve/prune round for the candidate-case checklist `/qa-warden:ideate`
produced — the structured form of the gate its closing line points at. This runs
**in the main session** (it is interactive); it does NOT delegate to a subagent.

**Interactivity contract (mirrors intake's F-16).** The round uses `AskUserQuestion`,
which exists **only in the main-session toolset — it is NOT available to subagents.**
This includes **forks** (`context: fork`): a forked skill runs as a fresh subagent (default
`general-purpose`) that does not see the conversation history, and `AskUserQuestion` is
filtered out of it like the other main-session-only tools —
so `context: fork` is NOT an escape hatch for an interactive skill, and a forked skill that
prompts dead-calls it.
If `AskUserQuestion` is unavailable in your context, do NOT dead-call it or silently
skip the round: fall back to the same batched questions as plain in-chat prose and
read the human's typed reply. **NEVER infer approval from silence** — no answer means
nothing is recorded.

## What to do

1. **Resolve the checklist.** Parse `<area/feature>` and optional `site=` from
   `$ARGUMENTS` (site from the area's `app.context.md` when not passed). Target:
   `specs/_context/<site>/<area>/<feature>.cases.md`. Missing file → "run
   `/qa-warden:ideate <area/feature>` first" and stop.
   **Already approved** (a dated banner is there): keep the recorded verdicts. Present only the rows
   with no verdict yet, meaning everything under "Not approved yet" plus any `☐` row the banner does not cover,
   and ask whether the user also wants to change an earlier verdict. Show a row ending in `(replaces <id>)` together with
   the row it names, and ask about both: approving the new one while the old one stays approved
   puts two contradicting oracles in the spec, so the usual answer is to prune the old one.
2. **Present each rule-group + its rows** in batches (≤4 questions per round):
   approve the group / prune named rows / defer named rows / **waive** named rows (out-of-vocab —
   a real case the closed 16-key oracle vocabulary cannot express, e.g. a cross-actor race).
3. **Write back:**
   - a stable id on every row lacking one — `R<rule#>.<letter>` for rule rows,
     `NF.<slug>` for non-functional rows, `C.<slug>` for coupling rows. Ids are
     APPEND-ONLY — never renumbered on later edits.
   - the banner immediately after the `# cases:` H1:
     ```
     > HUMAN APPROVAL — recorded by /qa-warden:approve <YYYY-MM-DD>
     > Scope: R1, R2, R3.a-c, NF.a11y
     > Deferred (not pruned): R4.b — rate-limit
     > Waived (out-of-vocab): NF.race — cross-actor timing (no closed-vocab oracle key expresses it)
     > Pruned: R5 — out of scope
     ```
     One banner per file. If there is one already, update it: today's date, and the new verdicts
     added to the lines they belong to. Every id already listed stays, unless the user changed that
     verdict. A line that still holds `<YYYY-MM-DD>` or `<approved ids>` was copied from an older template and
     is not an approval: replace it.
   - a row under "Not approved yet" moves into its rule group once it has a verdict. Name such rows
     by row id in the banner (`R1.d`, not `R1`), and remove the heading when nothing is left under it.
   - set the row marker to record the verdict — these are FIRST-CLASS states, not just banner
     lines, so a deferred or waived row never looks identical to a not-yet-reviewed `☐`:
     `☑` approved · `⏸` deferred (backlog, revisit later) · `⊘` waived (out-of-vocab, see banner) ·
     `~~strike~~` pruned (out of scope). A bare `☐` still means "not yet reviewed". Deferred, waived,
     and pruned rows all satisfy reviewer Check 14 (they need no scenario); only `☑` approved rows do.
     **Write the banner line AND the row marker** — Check 14 accepts either as the human verdict, but
     the banner is what a human reads and the marker is what survives a row being moved or re-sorted.
4. **Close by printing the literal next commands — one per approved GROUP, not per row.**
   Do not restate the naming *rule* and leave the user to apply it: derive the slug yourself and
   emit the exact command line they can run, because this is the seam where the chain actually
   trips people (approve speaks in row ids — `R2`, `NF.a11y` — while `/qa-warden:new-spec` wants a
   kebab-case subject slug, and nothing but this step knows both).

   Derive each slug from the group's SUBJECT, not its row id: whole-feature approval → no suffix;
   a scoped group → the subject in kebab-case; a non-functional group → the feature plus the
   quality name. Then print them as a block, e.g.:

   ```
   Next — one spec per approved group:
     /qa-warden:new-spec checkout/coupon-stacking basis=checkout/coupon   # R2 — coupon stacking (rows R2.a-c)
     /qa-warden:new-spec checkout/coupon-a11y     basis=checkout/coupon   # NF.a11y — keyboard + SR labelling
   ```

   **On a checklist that was approved before**, some groups already have a spec. List them with
   `bash scripts/spec-links.sh index | bash scripts/spec-links.sh match <area>/<feature>` (plus
   `specs/<area>/<feature>.md` if it exists), leaving out specs of another `site:`. Print lines only for groups whose approved rows changed, and use the existing
   spec's name when the group has one: a new slug would create a second spec beside it.

   Every fanned line carries `basis=<area>/<feature>`, the checklist's own name. The slug names the
   group's subject, so nothing downstream can recover the parent from it: without the flag the
   planner looks up `<slug>.cases.md`, finds nothing, and takes the fast lane past the approval gate
   you just stamped (run-01, O-24). The whole-feature line needs no flag — its slug IS the feature.

   A single whole-feature approval collapses to one line (`/qa-warden:new-spec auth/login`). The rule
   behind the derivation lives in `skills/new-spec/SKILL.md` §"Naming a fanned spec" — cite it
   only if the user asks *why* a slug looks the way it does; the command block is the deliverable.
   Deferred/waived rows get NO spec now — revisit deferred later; waived rows stand as logged risk.


## Hard rules
- Writes ONLY this one `.cases.md` — never `specs/<area>/*.md` or `tests/**`.
- Records ONLY what the answers say — no inferred approvals, no scope expansion.

## Honesty
This is process-level provenance, not tamper-evidence — any later session can edit the
banner; git blame is the audit trail. That is why Check 14 stays WARN: a forged banner
can suppress WARNs but cannot unlock a gate.
