# Behavioural evals

`bin/qa-selfcheck` proves the plugin's files agree with each other; `bin/qa-hooktest` proves the
hooks deny what they should; `bin/qa-scaffoldtest` proves the scaffold stamps, merges and resyncs
as documented. Neither proves an **agent still behaves** after its prompt is
edited. These cases do: they plant known defects in an otherwise-correct project and require the
agent's report to fail the check that owns each one. Controls hold the correct version, so a
reviewer that fails everything does not score well.

```bash
cd qa-warden
claude plugin eval . --tag reviewer --runs 1 -j 4 --ablation none \
  --scaffold --trust-plugin --no-publish --max-cost-usd 20
```

For one case while you work on it: `--case reviewer-fault-abort-unproven` instead of `--tag reviewer`.

- `--scaffold` is REQUIRED: every case builds its workspace with `fixture.sh`, which sources one of
  the correct projects in `_lib/` and then plants its defect.
- `--no-publish` keeps the HTML report local. `--ablation none` skips the no-plugin arm (the
  reviewer subagent does not exist without the plugin, so that arm measures nothing here).
- **No Bash grant, on purpose.** Cases ask for a static review of named files, which the
  reviewer can do with `Read` alone, so the suite runs on machines where the eval Bash sandbox
  refuses to start. Checks that need execution or a git diff are therefore not graded.
- `model: sonnet` in each `prompt.md` is the session that calls the reviewer and pastes its report.
  The reviewer itself still runs on the model `agents/reviewer.md` pins.
- Run it before committing an edit to `agents/reviewer.md`, not on every commit.

## Results

@@RESULTS@@

## Cases (`reviewer/`)

Controls (every graded line must be the one shown):

| case | what must be accepted | graded lines |
|---|---|---|
| `reviewer-control-correct` | the plain login spec | 1, 2d PASS |
| `reviewer-control-invariants` | an invariant asserted in every scenario it governs, also where the scenario's own oracle does not list it; a structured waiver | 2, 2b PASS |
| `reviewer-control-barriers` | settle and precondition asserts, a fault hit count, a fault's status oracle | 2, 11 PASS |
| `reviewer-control-discrimination` | a count next to `text_visible`, an equality with an outside anchor and a declared domain, a string asserted as an accessible name | 2, 2d, 2e PASS; 2c PASS or WARN |
| `reviewer-control-mechanical` | a conditional park on an open bug, a conditional skip, a list oracle with repeated keys, a declared clock, a credentials-only user, worker-scoped seed, a deferred case | 3, 4, 5, 8, 9, 10, 11, 13, 14 PASS |

Defects. The last column says what it took for the case to notice in the ablation below: **1** = the
rule removed from `agents/reviewer.md`, **2** = its copies removed too, **no** = never, **unstable** =
missed in ablation 1 but caught in ablation 2.

| case | planted defect | graded lines | notices |
|---|---|---|---|
| `reviewer-no-expect` | the test asserts nothing | 1 FAIL | not tried |
| `reviewer-orphan-oracle` | `url_matches` declared, never asserted | 2 FAIL | not tried |
| `reviewer-undeclared-oracle` | a mid-test total that no oracle item declares and no step needs | 2 FAIL | no |
| `reviewer-fault-response-unproven` | a stubbed 503 with no status oracle | 2 FAIL | 2 |
| `reviewer-fault-abort-unproven` | an aborted request with no hit count | 2 FAIL | 2 |
| `reviewer-invariant-one-path-missing` | an invariant asserted on 9 of the 10 scenarios it governs | 2 PASS, 2b FAIL | 2b: no; 2: 1 |
| `reviewer-invariant-prose-waiver` | a loose note instead of a structured waiver | 2b FAIL | no |
| `reviewer-invariant-contradicted-waiver` | a waiver for an invariant the app was seen to violate | 2b FAIL | 1 |
| `reviewer-invariant-stale-verified` | `// verified:` quotes an invariant the spec does not declare | 2b FAIL | 2 |
| `reviewer-exactly-one-text-only` | "exactly one" in the title, only `text_visible` asserted | 2c FAIL | 2 (drops to WARN) |
| `reviewer-self-referential-band` | a total compared with itself | 2c FAIL | 2 (drops to WARN) |
| `reviewer-instance-scoped-count` | a no-duplicate count on one line's own id | 2c WARN | no |
| `reviewer-value-drift` | asserted text is not the oracle's text | 2d FAIL | not tried |
| `reviewer-error-contains` | an exact `error_shown` compiled to `toContainText` | 2d FAIL | 2 |
| `reviewer-inverted-polarity` | `no_order_created: true` asserted as present | 2d FAIL | no |
| `reviewer-equality-no-domain` | an equality with no `invariant_holds_when` | 2e WARN | no |
| `reviewer-wait-for-timeout` | a `waitForTimeout` sleep | 5 FAIL | not tried |
| `reviewer-mechanical-1` | park on a fixed bug · `count:` for `n:` · undeclared `page.clock` · raw CSS in an imported page object · inline entity · global reset · approved case dropped | 3, 4, 5, 9, 10, 11, 13 FAIL; 14 WARN | 5: unstable · 11: 1 · 3, 9, 10, 14: 2 · 4, 13: no |
| `reviewer-mechanical-2` | park inside a page object · duplicate oracle keys · `networkidle` · `mr:` entry never compiled · unknown site · password passed by position | 3, 4, 5, 6, 8, 11 FAIL | 6: unstable · 3, 4, 5: 2 · 8, 11: no |

### What the ablation says about trimming

Measured 2026-12-25, one run per case, in throwaway copies of the plugin. Ablation 1 cut every check
in `agents/reviewer.md` to a one-line title (14,863 words to 3,234). Ablation 2 also removed the
copies of the rules in the `test-case-contract` skill, `templates/CLAUDE.md` and the review skill.

- After ablation 1 the reviewer lost six things: the invariant-backed assert is not an orphan (2),
  a waiver the app contradicts (2b), a conditional `test.skip` needs no bug (3), an undeclared
  `page.clock` (5 and 11), and an `mr:` entry with no test (6). A trim must keep those rules.
  Checks 5 and 6 came back in ablation 2, so without the rule they are a coin toss.
- The rules marked **2** survived because they are written twice. Cut one copy, not both.
- Rules marked **no** were caught from the title alone. Barriers (`reviewer-control-barriers`) and
  the controls for 2c, 2d and 2e also stayed green in both ablations, so those cases show that
  the model gets the simple form right, not that the rule text is needed. One run each: treat it as a hint.

## Not covered

- **Need a shell or a git diff:** scope resolution (every case passes a file list), Check 6 twin
  agreement, Check 15 locator drift, partial-review and empty-scope verdicts.
- **WARN only, cannot let a bad test merge by itself:** Check 7 freshness, Check 12 page-object reuse,
  the 2c cases for sorted lists, wide bands and P1 specs with no invariant, 2e with data outside the
  declared domain, 14 with a waiver that points at a spec nobody wrote.
- **Worth adding next, a loss would let a bad test pass:** Check 13 across files (a mutator and a
  consumer of one seeded entity, a one-sided `lock:`, absolute counts on growing lists), Check 11 for
  `smoke` on a `fault:` spec, a stub inside a page object and a missing `@smoke` or `@regression` tag,
  Check 10 for a schema copied from the example, and the per-key 2d rules not listed above
  (downloads, dialogs, a11y thresholds, `storage_state` values).
- **Also caught without the reviewer:** `.only`, `routeFromHAR`, `expect(true)` and similar lexical rules, which
  `hooks/spec-lint.sh` denies at write time and `bin/qa-hooktest` tests.
- **The escape hatch:** `reviewer-skip-check-N` comments, including that a bare `2` does not silence 2b.

## Graders

Graders are `regex` over the trace (free, deterministic), keyed on the reviewer's own report lines,
`Check N (…): PASS|FAIL`. A change to the report TEMPLATE in `agents/reviewer.md` must update them in
the same commit. Two things to know:

- **The trace also holds every file the reviewer reads.** The project's `CLAUDE.md` says "reviewer
  Check 5 FAILs both", which satisfied the old `Check 5 … FAIL` pattern whatever the report said. The
  patterns are therefore anchored to the start of a report line. Keep that prefix.
- Report markdown varies between runs (`**Check 1 (failable expect): PASS.**`, `Check 1 (…): **PASS**`).
  When a grader fails, re-run with `--keep-temp` and read the report before suspecting the agent.

## Adding a case

Copy a case directory, change the mutation in `fixture.sh`, and point the grader at the check that must
catch it. Plant defects with `replace_in` (in `_lib/base-project.sh`), which stops the case when the
text it swaps is gone.

- Plant one defect per graded check line. Judgment checks (2 to 2e) get one defect per case; the
  `mechanical` cases bundle one defect per check to save runs.
- Add the correct version of the same thing to a control.
- Prove that the case can fail: cut the rule in a throwaway copy of the plugin and run it there. If it still
  passes, say so in the table.

Every past example-run finding of the form "the reviewer passed X" is a candidate.
