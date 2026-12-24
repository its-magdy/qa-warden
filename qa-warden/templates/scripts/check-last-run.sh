#!/usr/bin/env bash
# Canonical last-run.json gate — single source for /qa-warden:doctor Check 1 and /qa-warden:report's
# pre-aggregation check (they used to mirror this in prose and drifted).
# total = expected+unexpected+skipped+flaky (NOT expected alone — that counts only PASSED
# tests; an all-red run has expected=0).
#
# Usage: check-last-run.sh [file] [max_age_seconds]
#   defaults: artifacts/last-run.json, 900
#
# Prints ONE line:
#   last-run: <fresh|missing|corrupt|zero-test|nothing-executed|stale> total=<n> skipped=<n> flaky=<n> setup=<n> startTime=<t> age=<s>s
#   (missing and corrupt have no counts to give: `total=-1`, no skipped=, flaky= or setup=)
#   setup=<n> is how many of the total are setup or teardown tests, whatever their outcome.
#
# Exit codes:
#   0 fresh · 3 missing · 4 corrupt (total<0: bad JSON / no .stats / no jq)
#   5 zero-test (total==0) · 6 stale (age > max_age_seconds)
#   7 nothing-executed (total>0 but no test checked the app: every one was skipped, or was a setup
#     or teardown test that passed). A FAILING setup test is not in here: that run is red. Like
#     zero-test it outranks stale: a caller may go on to use a stale report, never this one.
#     Not 2, which is bash's own exit for a script it cannot parse.
#
# Setup and teardown tests: logging in is not a check of the app, so a passing one does not count as
# executed (#57). Playwright's JSON does not say which projects are dependencies, so they are known
# by name: the project is called `setup` or `teardown`, OR the file is `*.setup.ts` / `*.teardown.ts`
# (any JS/TS extension). A setup project with another name is still found by its file name. One with
# neither (project `login`, file `login.ts`) counts as an ordinary test: rename the file.
set -u

FILE="${1:-artifacts/last-run.json}"
MAX_AGE="${2:-900}"

if [ ! -f "$FILE" ]; then
  echo "last-run: missing total=-1 startTime=? age=?s"
  exit 3
fi

# Canonical TOTAL formula — every RESOLVED test, whatever its outcome. A missing/broken
# .stats (or a jq failure) yields -1, never 0: corrupt must not read as zero-test.
# ONE jq pass for every field: this script is on the hot path of doctor Check 1, /qa-warden:report (×2),
# /qa-warden:run mode=smoke, /qa-warden:run mode=single and /qa-warden:batch-fix, and two invocations meant every one of them paid
# to parse the same JSON twice. `// "?"` covers a null startTime; the `||` fallback covers a jq
# failure, so every part of the read is always non-empty.
# SETUP_OK is the setup tests that passed (expected or flaky); one that failed is left in, so the
# subtraction below can never turn a red run into nothing-executed.
read -r TOTAL SKIPPED FLAKY SETUP SETUP_OK START <<EOF
$(jq -r '
  def specs: (.specs // [])[], ((.suites // [])[] | specs);
  def is_setup($file): ((.projectName // "") | test("^(setup|teardown)$"; "i"))
                       or ($file | test("\\.(setup|teardown)\\.[cm]?[jt]sx?$"));
  if .stats then
    [specs | (.file // "") as $file | (.tests // [])[] | select(is_setup($file)) | .status] as $setup
    | "\((.stats.expected // 0)+(.stats.unexpected // 0)+(.stats.skipped // 0)+(.stats.flaky // 0)) \(.stats.skipped // 0) \(.stats.flaky // 0) \($setup | length) \([$setup[] | select(. == "expected" or . == "flaky")] | length) \(.stats.startTime // "?")"
  else "-1 0 0 0 0 ?" end' "$FILE" 2>/dev/null || echo "-1 0 0 0 0 ?")
EOF
# Belt-and-suspenders: anything non-numeric (partial jq output, empty, a bare `-`) counts as
# corrupt. The alternatives here are exhaustive, so $TOTAL is a validated integer or -1 after this.
case "$TOTAL" in ''|*[!0-9-]*|-|*-*-*) TOTAL=-1 ;; esac
case "$SKIPPED" in ''|*[!0-9]*) TOTAL=-1 ;; esac
case "$FLAKY" in ''|*[!0-9]*) TOTAL=-1 ;; esac
case "$SETUP" in ''|*[!0-9]*) TOTAL=-1 ;; esac
case "$SETUP_OK" in ''|*[!0-9]*) TOTAL=-1 ;; esac
START="${START:-?}"

# mtime age — `date -r <file> +%s` = file mtime as epoch (works on BSD/macOS AND GNU).
AGE=$(( $(date +%s) - $(date -r "$FILE" +%s) ))

COUNTS="total=$TOTAL skipped=$SKIPPED flaky=$FLAKY setup=$SETUP"
if [ "$TOTAL" -lt 0 ]; then
  echo "last-run: corrupt total=$TOTAL startTime=$START age=${AGE}s"
  exit 4
elif [ "$TOTAL" -eq 0 ]; then
  echo "last-run: zero-test $COUNTS startTime=$START age=${AGE}s"
  exit 5
elif [ $((TOTAL - SKIPPED - SETUP_OK)) -eq 0 ]; then
  echo "last-run: nothing-executed $COUNTS startTime=$START age=${AGE}s"
  exit 7
elif [ "$AGE" -gt "$MAX_AGE" ]; then
  echo "last-run: stale $COUNTS startTime=$START age=${AGE}s"
  exit 6
fi

echo "last-run: fresh $COUNTS startTime=$START age=${AGE}s"
exit 0
