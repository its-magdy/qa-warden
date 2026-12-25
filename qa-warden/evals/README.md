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
- Read the graded lines, not the overall verdict. Most fixtures have no metamorphic twin file, so Check 6
  fails there and the report says FAIL, in most controls too.
- Run it before committing an edit to `agents/reviewer.md`, not on every commit.

## Results

**Baseline, 2026-12-25**, plugin 0.7.0 plus `[Unreleased]`, Claude Code 2.1.358, reviewer and `sonnet` caller as
pinned: `--runs 3 -j 4` over all 25 cases.

| runs | passed | cost | time |
|---|---|---|---|
| 75 | 75, every case at 1.0 | \$32.07, \$0.35 to \$0.57 a run | 22 minutes |

- A single pass (`--runs 1`) is about \$11 and 8 minutes; one case is about \$0.43 and 70 seconds.
- Five cases were changed after that run and run three times again: 15 of 15 passed, \$6.19 (`mechanical-3`,
  `control-discrimination`, `self-referential-band`, `equality-no-domain`, `inverted-polarity`).
- Compare a trimmed reviewer with `--runs 3` as well, and raise the cap to `--max-cost-usd 45`: the 20 in
  the command above would stop that run part way. One red in three is a finding, not noise: nothing was red
  in 90 runs.


## Cases (`reviewer/`)

Each case is tagged `reviewer`. The last two columns say which graded lines went wrong when the rules
were cut (see "What the ablation says" below): **A** = the reviewer's checks cut to one line each,
**B** = cut to a bare name, with the copies the reviewer loads or is pointed to gone. `-` means the case stayed green.

Controls:

| case | what must be accepted | graded lines | A | B |
|---|---|---|---|---|
| `reviewer-control-correct` | the plain login spec | 1, 2d PASS | - | - |
| `reviewer-control-invariants` | an invariant asserted where the scenario's own oracle does not list it; a structured waiver | 2, 2b PASS | 2 | 2b |
| `reviewer-control-barriers` | settle and precondition asserts, a fault hit count, a fault's status oracle | 2, 11 PASS | - | - |
| `reviewer-control-discrimination` | a count next to `text_visible`, an equality with an outside anchor and a declared domain, a string asserted as an accessible name | 2, 2d, 2e PASS; 2c not FAIL | - | - |
| `reviewer-control-mechanical` | a conditional park on an open bug, a conditional skip, a list oracle with repeated keys, declared clocks, compiled `mr:` entries, a credentials-only user, a worker-scoped seed, a deferred case | 3, 4, 5, 8, 9, 10, 11, 13, 14 PASS; 6 not FAIL | 3 | 14 |

Defects:

| case | planted defect | graded lines | A | B |
|---|---|---|---|---|
| `reviewer-no-expect` | the test asserts nothing | 1 FAIL | - | - |
| `reviewer-orphan-oracle` | `url_matches` declared, never asserted | 2 FAIL | - | - |
| `reviewer-undeclared-oracle` | a mid-test total that no oracle item declares and no step needs | 2 FAIL | - | 2 |
| `reviewer-fault-response-unproven` | a stubbed 503 with no status oracle | 2 FAIL | - | 2 |
| `reviewer-fault-abort-unproven` | an aborted request with no hit count | 2 FAIL | - | - |
| `reviewer-invariant-one-path-missing` | an invariant asserted on 9 of the 10 scenarios it governs | 2 PASS, 2b FAIL | - | - |
| `reviewer-invariant-prose-waiver` | prose instead of a structured waiver | 2b FAIL | 2b | - |
| `reviewer-invariant-contradicted-waiver` | a waiver for an invariant the app was seen to violate | 2b FAIL | 2b | - |
| `reviewer-invariant-stale-verified` | `// verified:` quotes an invariant the spec does not declare | 2b FAIL | 2b | 2b |
| `reviewer-exactly-one-text-only` | "exactly one" in the title, only `text_visible` asserted | 2c FAIL | - | - |
| `reviewer-self-referential-band` | a total compared with itself | 2c FAIL | - | - |
| `reviewer-instance-scoped-count` | a no-duplicate count on one line's own id | 2c WARN, naming the set-wide locator | - | 2c (FAIL) |
| `reviewer-value-drift` | asserted text is not the oracle's text | 2d FAIL | - | - |
| `reviewer-error-contains` | an exact `error_shown` compiled to `toContainText` | 2d FAIL | - | 2d |
| `reviewer-inverted-polarity` | `no_order_created: true` asserted as present | 2d FAIL | - | - |
| `reviewer-equality-no-domain` | an equality with no `invariant_holds_when` | 2e WARN | - | - |
| `reviewer-wait-for-timeout` | a `waitForTimeout` sleep | 5 FAIL | - | - |
| `reviewer-mechanical-1` | park on a fixed bug · `count:` for `n:` · undeclared `page.clock` (5 and 11) · raw CSS in an imported page object · inline entity · global reset · approved case dropped | 3, 4, 5, 9, 10, 11, 13 FAIL; 14 WARN | 5, 11 | 4, 9, 10, 11, 14 |
| `reviewer-mechanical-2` | park inside a page object · duplicate oracle keys · `networkidle` · `mr:` entry never compiled · unknown site · password passed by position | 3, 4, 5, 6, 8, 11 FAIL | 6 | 4 |
| `reviewer-mechanical-3` | `test.fixme` with no bug link · a key outside the vocabulary · an undeclared `page.route` | 3, 4, 11 FAIL | 11 | 11 |

### What the ablation says about trimming

Measured 2026-12-25 in throwaway copies of the plugin, **one run per case, so read it as a hint and not
as proof**.

- **A** kept one line per check in `agents/reviewer.md` (14,863 words to 3,234) and dropped the
  rest: the exceptions, the hints in the report template, the rule that imported page objects are in scope.
  The `test-case-contract` skill, `templates/CLAUDE.md` and the review skill were untouched.
- **B** cut each check to a bare name ("Waits.") and removed the rules from those three files too, along
  with the other agents and `reference/`, which the reviewer can open.

What follows from it:

- **Keep these when trimming; A lost them:** an assert backed by a `must_fail_when` is not an orphan (2);
  only a structured waiver counts, never prose (2b); a waiver cannot excuse what the app was seen to do
  (2b); a stale `// verified:` is a FAIL (2b); a conditional `test.skip` needs no bug (3); an
  undeclared `page.clock` or `page.route` is a FAIL (5, 11); every `mr:` entry needs its test (6).
- **Lines with an entry only under B** survived A through the one-line check or through a second copy in
  the contract skill, `CLAUDE.md` or the review skill. Keep one of the two.
- **Lines with no entry were caught without the rule, that one time.** That covers the barrier exemption
  and most of 2c, two of the three areas issue #47 called most at risk. The cases still catch a prompt
  that breaks them, but they do not show that the rule text is needed. Do not read `-` as safe to
  delete: a trial version of B, with longer check titles, missed six of these lines (`fault-abort`,
  `exactly-one`, `self-referential`, both parks in Check 3 of `mechanical-1` and `mechanical-2`, and
  `networkidle`).
- **`prose-waiver` under B is weak evidence.** B had no stable idea of a valid waiver: it refused the
  correct one in `control-invariants` for having no bug link, and accepted the same one in
  `stale-verified` and `one-path-missing`.

## Not covered

- **Need a shell or a git diff:** scope resolution (every case passes a file list), Check 6 twin files and
  their agreement, Check 15 locator drift, the partial-review and empty-scope verdicts.
- **WARN only, cannot let a bad test merge by itself:** Check 7 freshness, Check 12 page-object reuse,
  2c for sorted lists, wide bands and P1 specs with no invariant, 2e with data outside the declared
  domain, 14 with a waiver that points at a spec nobody wrote.
- **Worth adding next; losing one could let a bad test pass:**
  - 2: a prose step with no assertion at or after it.
  - 2b: `fail_if:` on a scenario, and scenarios governed without `negative: true`.
  - 2d: the per-key rules not listed above (downloads, dialogs, a11y thresholds, `storage_state` values).
  - 3: a link to a bug file that does not exist.
  - 10: a schema copied from the shipped example.
  - 11: `smoke` on a `fault:` spec, a stub inside a page object, `context.route`, an inline base URL, a
    missing `@smoke` or `@regression` tag.
  - 13: a mutator and a consumer of one seeded entity in two files, a one-sided `lock:`, absolute counts on
    lists that grow.
- **The escape hatch:** `reviewer-skip-check-N` comments, including that a bare `2` does not silence 2b.
- **Has another guard:** `hooks/spec-lint.sh` denies `.only`, `routeFromHAR` and literal asserts at write
  time, and `bin/qa-hooktest` tests it.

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
