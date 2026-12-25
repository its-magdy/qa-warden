---
description: Coherently retire a feature — dry-run inventory of all linked artifacts, consumer-checked deletion, tsc + list verification
argument-hint: "<area/feature>"
disable-model-invocation: true
allowed-tools: Bash(bash scripts/retire-delete.sh *)
---

Retire `$ARGUMENTS` coherently — every linked artifact accounted for, nothing shared
deleted, harness verified green afterwards. Git history is the archive: there is no
`--keep-plan` flag; recover anything via `git log`/`git checkout`.

## What to do

1. **Build the plan (dry run — no writes yet).**

   **First find every spec built from this feature's checklist.** `/qa-warden:approve` can split
   one feature into several specs. Each split spec carries `basis: <area>/<feature>`, and the feature
   may have no spec under its own name, so "no `specs/<area>/<feature>.md`" does not mean "never
   built". Always run these, each as its own call:
   ```bash
   bash scripts/spec-links.sh index                        # the specs' `basis:` lines
   bash scripts/spec-links.sh index | bash scripts/spec-links.sh match <area>/<feature>
   grep -rnF "<area>/<feature>" specs tests page-objects   # any other reference to it
   find specs/_context -path '*/<area>/<feature>.*'        # its basis and cases files, per site
   ```
   An error from `spec-links.sh` (missing file, usage line) is not "no split specs": STOP and say to
   run `/qa-warden:init --resync`. A spec whose `basis:` line names the feature is a split spec even
   when `match` leaves it out and only the `grep` finds it (a quoted value or an indented block, for example); the feature's own spec is not one.

   **Then settle the site.** Read `site:` (or `sites:`) in every spec found, the feature's own
   `specs/<area>/<feature>.md` included: neither the path nor `basis:` names the site. If the checklists or
   the specs cover more than one site, ask which ONE site to retire, and sort the specs:
   - only the chosen site → part of this retire;
   - only another site → KEEP with all its files. It is the other site's live spec;
   - several sites, or a site you cannot read → KEEP, unless the user agrees to delete it in step 2,
     where the question names it and its sites. If they agree, it is part of this retire.

   From here on, "own spec" and "split specs" mean only the ones that are part of this retire. A
   spec you keep because of its site is listed under KEEP and does not count when you pick the case below.

   **The rule everything below follows: a `.basis.md` or `.cases.md` is KEEP while a spec that stays
   uses it.** A spec uses the files its `basis:` names (or, without a `basis:`, the files under its own
   name) under each site it lists. If you cannot read its site, it uses them under every site. The
   reviewer, `/qa-warden:coverage` and doctor read those files through that link.

   Then pick the case, and with it the **retire set**: the specs whose files go.
   - **Split specs exist** (with or without an own spec). List each one in the plan with its own files and
     verdicts, under the heading "Split from this feature". The user picks one of these in step 2, so
     show the verdicts for both:
     - *the whole feature*: the own spec if there is one, every split spec, and the basis and cases files;
     - *only the own spec* (offer it only when there is one): the split specs stay, so the basis and
       cases files are KEEP.

     To retire some of the split specs and not others, the user runs this command on each one's own name.
     If a split spec has split specs of its own (run `match` on its name too), list those as well.
   - **Own spec, no split specs.** The set is that spec.
   - **Neither, but there is a checklist** (doctor Check 18's "abandoned authoring chain", or every spec
     found was kept for its site). The set is empty and the plan is only
     `specs/_context/<site>/<area>/<feature>.cases.md` and its `.basis.md`, with `<site>` taken from that
     path. Report every spec-derived row below as "absent — nothing to do".

   In any case, when the own spec's YAML has `basis: <area>/<parent>`, the feature is itself a split
   spec: the parent's basis and cases files are KEEP, even if this was the last spec that used them.

   Build the plan as a table with a verdict per file. The
   DELETE and CONSUMER-CHECKED rows apply to EVERY spec in the retire set, each under its own
   `<area>/<feature>`; "the files being retired" means the files of the whole set.

   **DELETE**
   - `specs/<area>/<feature>.md`
   - `tests/<area>/<feature>.spec.ts`
   - `tests/<area>/<feature>.metamorphic.spec.ts`
   - `artifacts/route-manifests/<area>/<feature>.json` — removes the spec from the
     impact graph; CORRECT for a retired feature (a stale manifest is worse).
   - `specs/_context/<site>/<area>/<feature>.basis.md` + `.cases.md` — only when no spec outside
     the retire set uses them (the rule above).

   **CONSUMER-CHECKED** — delete only if nothing else uses it:
   - **Guard first — a MISSING search tool must never read as "no consumers ⇒ DELETE" (D-4).** The consumer-checks below use `rg`; if ripgrep is absent, `rg -l …` emits nothing and exit-non-zero, which — if trusted — false-reads as "unused ⇒ DELETE" and orphans a still-shared page-object. Run `command -v rg` ONCE (a denied call counts as absent), then type the chosen tool literally on EVERY consumer-check line below — `rg -l`, or `grep -rlE` when rg is absent (the `-E` matters: the patterns below are regex alternations; both forms are allowlisted and have the same list-files-with-matches semantics) — so no line silently uses the missing tool (m-9). Don't store the tool in a variable: each Bash call starts a fresh shell, zsh does not word-split an unquoted `$VAR`, and a `$VAR`-led command matches no allow rule. Do NOT proceed on an empty result from a tool that never ran — fail-closed, exactly as healer step 6 ("if EMPTY, STOP").
   - Each page-object/component the spec imports:
     `rg -l "<Class>|<fixtureName>" tests/ page-objects/` (or `grep -rlE`) EXCLUDING the files being
     retired — capture into a variable, inspect, then act (mirror healer step 6's
     discipline). Non-empty ⇒ KEEP (shared; list the consumers).
   - Same for schemas/factories via `jq -r '.factories[]?'` over the REMAINING
     route manifests. A live test can lack a manifest (the verifier withholds it on a blocker), so
     its factories are not in that list. Before a DELETE verdict also run
     `rg -l "(factories|schemas|\.)/<entity>" tests/ page-objects/ fixtures/` (or `grep -rlE`),
     EXCLUDING the files being retired. Any hit ⇒ KEEP.
   - **The generator's shared oracle-constants module** `tests/<area>/<feature>.oracle.ts`
     (or `.shared.ts`) — the generator emits it and imports it into the parent
     `.spec.ts` (generator §6); the verifier's twins import the same module (verifier
     §8a). Consumer-check it like a POM:
     `rg -l "<feature>\.oracle|<feature>\.shared" tests/ page-objects/` (or `grep -rlE`) EXCLUDING the
     files being retired. Non-empty ⇒ KEEP (another spec imports the constants; list
     consumers). Empty ⇒ DELETE — otherwise it orphans as a dead module `tsc` won't
     flag (nothing imports it, nothing errors) (F-34).

   **KEEP**
   - Every spec that is not in the retire set, with its test, twin and manifest. If one of them mentions a retired
     spec (the `grep -rnF` hits, e.g. `# waived: … → specs/<area>/<feature>.md`), list the line: it will
     point to nothing, and the user has to correct it.
   - `bugs/*.md` referencing the spec — historical record; append one line:
     `> Note: referencing spec retired <date> by /qa-warden:retire.`
   - `fixtures/auth.<site>.json` + `tests/<site>.setup.ts` — per-site, shared — NEVER touch.
   - The area context file — **resolve its path from the retired spec's `basis:` field /
     the (site, area) mapping, NOT a bare `specs/_context/<site>/<area>.md`
     name-equals-area assumption (F-35).** The area *dir* and its context *file* name can
     diverge (a `catalog/` area whose context actually lives in
     `specs/_context/<site>/products.md`), so `<area>.md` may point at a nonexistent file
     and silently MISS a genuinely-orphaned context. Read the spec's `basis:`/`site:` to
     find the real area-context file (the same resolution reviewer Check 7/8 uses). If
     this was the area's LAST feature, report THAT file as orphaned and offer; never
     auto-delete.

   Run `git status` and mark each file in the plan that is untracked or has uncommitted changes: git
   cannot bring those back, so the table has to say it before the user confirms.

2. **Print the table, then ask for explicit confirmation with the `AskUserQuestion` tool**
   (delete the listed files / cancel). With split specs the options are the choices from step 1 plus
   cancel, and the question itself names every split spec that would go. Never add one to the set
   without that answer. No confirmation, no deletion. Ask with the tool, not by
   ending your turn: this skill's pre-approval for the delete script lasts for this turn only,
   so after a chat reply each deletion raises its own permission prompt. That still works, it
   is only slower; if the tool is unavailable, STOP and wait for the reply as before.

3. **Execute.** Per confirmed file, delete through the **sanctioned deletion script**
   (one exact path per call — never a glob):
   ```bash
   bash scripts/retire-delete.sh <exact-path>
   ```
   `retire-delete.sh` is the ONE delete path: the shipped `.claude/settings.json`
   deny-list blocks `rm`, `find … -delete`, and `truncate` directly
   (deny beats allow and can't be interactively approved), so an inline
   `find … -delete` here is **denied** and retire's execute phase silently no-ops
   (F-031). This skill's `allowed-tools` pre-approves the wrapper, so only a person who
   typed `/qa-warden:retire` gets unprompted deletes. The project settings pre-approve it
   only with `--probe`, which deletes nothing but an untracked `tests/probe.<slug>.spec.ts`. Its internal guards refuse anything outside the retire-able dirs (specs/ tests/
   page-objects/ steps/ bugs/ fixtures/ artifacts/ reports/), any glob, `..`
   traversal, absolute path, symlink, or non-file. Pass `--dry-run` to preview.
   Then Edit `fixtures/test.ts` to remove the fixtures of any POM actually deleted —
   else tsc breaks on the dangling import.

4. **Verify:**
   ```bash
   npx tsc --noEmit
   npx playwright test --list --reporter=line >/dev/null
   ```
   If you deleted basis and cases files, run `bash scripts/spec-links.sh index | bash scripts/spec-links.sh match <area>/<feature>`
   again: it must print nothing, except specs that do not list the site you retired. Any other spec it prints now points to a deleted checklist; restore the two
   files from git and say so.

5. **Report** deleted/kept/why, the impact-graph note (manifest removed → `/qa-warden:impact`
   no longer sees this feature), and the orphaned-area note if it applies. After retiring a
   split spec, name the parent checklist: its approved rows for this spec are still marked approved, so
   the user can mark them pruned with `/qa-warden:approve <area>/<parent>`. If no spec uses the parent
   any more, say so and give `/qa-warden:retire <area>/<parent>` as the way to remove it. Remind:
   git history is the archive.
