# Sentinel → action

The `healer` subagent returns a **sentinel** — a marker file under `artifacts/.healer-needs-*` —
when a failure cannot be fixed by patching the test, because something upstream of the test is
wrong (stale context, expired auth, missing data, a renamed field, changed product copy). The
sentinel is a handoff, not a diagnosis to file away: the healer has no way to perform these
actions itself, so the **caller** performs the action and re-invokes the healer. Two actions are
user-only commands (`/qa-warden:gen`, `/qa-warden:new-spec`), which Claude cannot run: for those, stop
and give the user the exact command, and leave the sentinel in place until it has run.

Once the action has worked, the caller also **closes** the sentinel (see "Closing a sentinel" below).
The healer never deletes one.

**Never delete a sentinel without acting on it** — `/qa-warden:doctor` Check 4 flags orphans, and an
orphaned sentinel means a failure everyone believes was triaged is still live.

| sentinel | action before re-invoking |
|---|---|
| `.healer-needs-exploration` | `/qa-warden:explore mode=area site=<id> area=<name>` (site+area are in the sentinel) |
| `.healer-needs-seed` | re-run the auth setup project: `npx playwright test --project=setup --retries=0 --reporter=line --output=artifacts/setup-run` (rewrites `fixtures/auth.<site>.json`; `--reporter=line` so this setup-only side run can never pose as the run-of-record) |
| `.healer-needs-data` | re-run the data-seeding path (`test-data-seed` skill) or restore/re-create the entity named in the sentinel — auth setup will NOT fix this |
| `.healer-needs-migrate` | `/qa-warden:impact field=<old-field>`, then hand-edit `fixtures/schemas/<entity>.ts` (the factory→fixture cascade propagates), then ask the user to run `/qa-warden:gen` on each affected spec (user-only) |
| `.healer-needs-spec-update` | route the recorded old→new copy to the planner: ask the user to run `/qa-warden:new-spec <area/feature>` (user-only) on the NAMED EXISTING spec — the planner's Process 4c detects the file exists and takes its `Read` + `Edit` revise path, amending only the changed copy and leaving the rest of the oracle byte-identical (it will NOT one-pass rewrite the file). Then the user runs `/qa-warden:gen` on that spec, so the test asserts the new copy too. The oracle belongs to the spec; do NOT edit the test's assertion yourself |

## Closing a sentinel

A sentinel stays on disk until someone deletes it, and every smoke run, report and doctor run warns
about it until then. Whoever performed the action closes it, in this order:

1. **Read the sentinel.** It can hold more than one entry, one per line. Act on each.
2. **Check that the action worked**, using this table. If it failed or was only partly done, keep the file.

   | sentinel | it is handled when |
   |---|---|
   | `.healer-needs-exploration` | the area file it names has a `last_verified:` on or after the day the sentinel was written, the file changed after the sentinel did, and no unresolved `REVIEW:` drift |
   | `.healer-needs-seed` | the setup project passed and `fixtures/auth.<site>.json` is newer than the sentinel |
   | `.healer-needs-data` | the entity it names exists again in the expected state |
   | `.healer-needs-migrate` | the schema has the new field, `npx tsc --noEmit` passes, and the user has run `/qa-warden:gen` on each affected spec |
   | `.healer-needs-spec-update` | neither the spec nor its test contains the old copy (the user ran `/qa-warden:new-spec`, then `/qa-warden:gen`), or the user decided that the copy change is a bug and it is filed |

3. **Delete that one file**, before you re-invoke the healer. The healer may write the same name again,
   and deleting afterwards would remove the new handoff:
   ```bash
   bash scripts/retire-delete.sh artifacts/.healer-needs-<kind>
   ```
   `rm` is denied in a scaffolded project. `/qa-warden:heal` and `/qa-warden:batch-fix` pre-approve this
   form for the turn that started them; anywhere else it asks for permission, which is expected.
   If only some entries are handled, remove those lines with `Edit` and keep the file.
4. **Say so**: name the closed sentinel and what you checked.

For a user-only action, tell the user that the sentinel stays until they come back: "when it has run, tell me and I
will check it and close the sentinel". The same steps apply when a warning names a sentinel whose
action someone already ran: check it with step 2, then close it.

This file is the single source for the sentinel contract. Its consumers are `/qa-warden:heal` (the
primary loop), `/qa-warden:batch-fix` (same loop around its representative-failure triage), and
`/qa-warden:doctor` Check 4 (which reports orphans and points here for the remedy). It lives in
`reference/` rather than inside `/qa-warden:heal` because those three read it and a table owned by one
command that two others reach into is a drift shape with no check policing it.
