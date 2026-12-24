#!/usr/bin/env bash
# spec-lint.sh — PreToolUse gate on writes into tests/** and page-objects/**.
#
# Denies the reviewer FAILs that are decidable from the proposed text ALONE, with no
# repository context, no paired spec, and no judgment — five patterns across four checks:
#
#   reviewer Check 1   assertion on a literal        (expect(true).toBe(true) — cannot fail)
#   reviewer Check 5   page.waitForTimeout / networkidle
#   reviewer Check 9   raw CSS/XPath locators
#   reviewer Check 11  .only() markers, and routeFromHAR (HAR replay)
#
# It denies only what the write ADDS: the constructs in the file after it, less those already there
# before. An old one the edit merely passes over, re-indents or moves stays the reviewer's business.
# A `reviewer-skip-check-<N>: bugs/<file>.md` comment lets one through, as it does with the reviewer.
#
# Everything else in the reviewer stays with the reviewer. See hooks/README.md §"What is
# NOT hooked" for the per-check reasoning — in particular Check 11's credential regex,
# which reviewer.md itself documents as false-FAILing valid specs when run deterministically.
#
# This is a SUBSET gate, not a replacement gate. It moves the catch from PR time to write
# time for the cases where being early is free. The reviewer is still the backstop.

set -uo pipefail
. "$(dirname "$0")/hook-lib.sh" || exit 0

hook_escape_hatch
input=$(cat) || exit 0
[ -n "$input" ] || exit 0

# covers <abs path> — TypeScript sources only. `.d.ts` is a declaration file: no test code, no
# locators. hook_require_jq asks it too, so a missing jq warns only about edits left unchecked.
covers() {
  case "$1" in *.d.ts) return 1 ;; *.ts) : ;; *) return 1 ;; esac
  hook_qa_root "$1" >/dev/null
}
hook_require_jq "$input" spec-lint covers

tool=$(printf '%s' "$input" | jq -r '.tool_name // empty' 2>/dev/null) || exit 0
case "$tool" in Edit|Write) : ;; *) exit 0 ;; esac

fp=$(printf '%s' "$input"  | jq -r '.tool_input.file_path // empty' 2>/dev/null)
cwd=$(printf '%s' "$input" | jq -r '.cwd // empty' 2>/dev/null)
abs=$(hook_abs_path "$fp" "$cwd") || exit 0

root=$(hook_qa_root "$abs") || exit 0
covers "$abs" || exit 0

# The whole file before and after. For an Edit whose old_string is not in the file (the tool will
# refuse it) the two strings stand in for them.
if [ "$tool" = "Write" ]; then
  before=''
  [ -f "$abs" ] && before=$(cat "$abs" 2>/dev/null)
  after=$(printf '%s' "$input" | jq -r '.tool_input.content // empty' 2>/dev/null)
else
  before=$(printf '%s' "$input" | jq -r '.tool_input.old_string // empty' 2>/dev/null)
  after=$(printf '%s' "$input" | jq -r '.tool_input.new_string // empty' 2>/dev/null)
  if [ -n "$before" ] && [ -f "$abs" ] && whole=$(hook_whole_text "$input" "$abs" before); then
    before=$whole
    after=$(hook_whole_text "$input" "$abs" after) || exit 0
  fi
fi
[ -n "$after" ] || exit 0
# BSD awk needs time quadratic in the length of a line, and a hook that times out checks nothing
# anyway. One line of 20,000 characters is the limit; test code never gets near it.
printf '%s\n' "$after" | LC_ALL=C awk '{ s += length($0) ^ 2 } s > 400000000 { exit 1 }' || exit 0

# violations <text> — `<check> TAB <construct> TAB <missing bugs/ file|-> TAB <line>` for each banned
# construct the reviewer would not skip. assertion-scan.awk reads the code, so a comment or a test
# title that only names one does not count. A waiver whose bugs/ file does not exist is no waiver
# (agents/reviewer.md, "Escape hatch").
TAB=$(printf '\t')
violations() {
  local out check what bug line
  out=$(printf '%s\n' "$1" | LC_ALL=C awk -v mode=lint -f "$(dirname "$0")/assertion-scan.awk") || return 1
  [ -n "$out" ] || return 0
  while IFS=$TAB read -r check what bug line; do
    [ "$bug" != "-" ] && [ -f "$root/$bug" ] && continue
    printf '%s\t%s\t%s\t%s\n' "$check" "$what" "$bug" "$line"
  done <<< "$out"
}
new=$(violations "$after") || exit 0
[ -n "$new" ] || exit 0
old=$(violations "$before") || exit 0

# The first construct that occurs more often after the write than before it.
hit=$(LC_ALL=C awk -F "$TAB" '
  FNR == 1 { side++ }
  NF < 4 { next }
  side == 1 { had[$1 FS $2]++; next }
  had[$1 FS $2]-- <= 0 { print; exit }' <(printf '%s\n' "$old") <(printf '%s\n' "$new") | hook_readable)
[ -n "$hit" ] || exit 0
what=$(printf '%s' "$hit" | cut -f 2); bug=$(printf '%s' "$hit" | cut -f 3)
line=$(printf '%s' "$hit" | cut -f 4- | cut -c1-200)

# report <check> <fix> — denies.
report() {
  local waiver=''
  [ "$bug" != "-" ] && waiver="
The reviewer-skip comment on it names $bug, which does not exist. File that bug first, then
write this line again.
"
  hook_deny "QA Warden — blocked by reviewer $1 (PreToolUse hook).

Offending line in the proposed write to ${abs##*/}:
    $line

$2
$waiver
This is a reviewer FAIL, so the write would be blocked at PR review anyway; the hook only
moves the catch earlier. If you believe this is a false positive, say so in your handoff rather
than working around it; the operator can disable the layer for a session (hooks/README.md)."
}

case "${hit%%"$TAB"*}:$what" in
5:waitForTimeout*)
  report "Check 5 (no raw sleeps)" \
    "Replace the sleep with a web-first assertion that resolves on the actual post-condition,
e.g. await expect(page).toHaveURL(/…/) or await expect(page.getByRole('alert')).toBeVisible().
A timeout OPTION is fine: expect(...).toBeVisible({ timeout: 10_000 })." ;;
5:*)
  report "Check 5 (networkidle is banned)" \
    "networkidle is a top flake source and is banned toolkit-wide (healer, visual-regression,
eslint-plugin-playwright/no-networkidle, Biome noPlaywrightNetworkidle). Settle on the real
post-condition instead. Bare await page.waitForLoadState() — no argument — is allowed." ;;
9:*)
  report "Check 9 (locator policy)" \
    "Raw CSS/XPath is not an allowed locator anywhere under tests/ or page-objects/. The allowed
factories are getByRole, getByText, getByLabel, getByPlaceholder, getByAltText, getByTitle and
getByTestId — prefer getByRole, then getByLabel/getByPlaceholder, then getByText, with getByTestId as the escape hatch. Page objects holding
raw CSS is the exact anti-pattern that makes a POM layer rot. If none of them can reach the element,
file bugs/<slug>.md and put // reviewer-skip-check-9: bugs/<slug>.md on the line above." ;;
# A .only() marker silently narrows the whole suite to one test.
11:*only)
  report "Check 11 (no .only markers)" \
    "A .only() marker silently narrows the whole suite to one test — the #1 way a green CI run
means nothing. Remove it; select with --grep or a project filter instead." ;;
# A suite served from a recorded HAR asserts the frontend against a FROZEN backend. page.route() is
# NOT banned: a declared `fault:` step compiles to one, and the verifier's step-8b probe uses one.
11:*)
  report "Check 11 (no HAR replay)" \
    "Replaying from a recorded HAR tests the frontend against a frozen backend — the suite stays
green through every server-side regression, which is the opposite of what the nightly replay is
for. To stub ONE dependency, have the planner declare a fault: step in the spec (the
test-case-contract skill, 'Situation steps'); it compiles to a narrow page.route with a mandatory fired-proof." ;;
1:*)
  report "Check 1 (at least one expect that can fail)" \
    "This asserts a constant against a constant — nothing the application does can make it fail,
so it is a green-but-empty test. Assert on a locator or a value read from the app." ;;
esac

exit 0
