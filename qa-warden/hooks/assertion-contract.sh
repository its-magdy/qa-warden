#!/usr/bin/env bash
# assertion-contract.sh — PreToolUse gate on the two agents that are forbidden to touch
# an assertion: the HEALER and the VERIFIER.
#
# This is the one hook that guards the moat rather than a lint rule.
#
#   healer.md  ("Assertion contract is sacred", and §"Never change the assertion contract"):
#     the healer patches selectors and waits. It may NOT change which matcher is called
#     (toHaveText -> toContainText, anything -> toBeVisible), may not flip a .not, may not
#     retype an expected string, number or regex, and may not drop an assertion. Both
#     directions are silent-false-pass: a matcher swap guts what the test proves while
#     leaving every string and locator intact, and retyping the expected string to whatever
#     the app now says is the changed-text bucket — escalate, never patch.
#
#   verifier.md Hard rule 1: the verifier may NOT edit any expect(...), locator, matcher or
#     asserted value in the parent spec — "not to fix a mis-wire, not to make the probe land,
#     not to strengthen a weak oracle". Author-independence is the entire reason the agent
#     exists; an edit here silently re-merges the two halves the generator split created.
#
# Both rules were prose-only until this hook. Both are decidable from the edit alone.
#
# A THIRD prohibition rides here because it has the same shape and the same scope: the healer
# may not INTRODUCE a network stub or a fake-clock call (healer.md §"Anti-drift rule"). Both are
# ways to make a red test green without touching a single assertion, so the subset test below
# cannot see either of them:
#   *.route(...)     - also routeFromHAR / routeWebSocket, on a page or a context. A genuinely
#                      broken backend is the most valuable signal the nightly produces;
#                      stubbing it green converts a real outage into a test that passes forever.
#   *.clock.*        - runFor(2000) is a sleep that the waitForTimeout ban does not lexically
#                      catch, i.e. the cheapest green on a timing flake.
# Scoped to the HEALER ALONE, deliberately: the verifier's step-8b fault injection IS a
# page.route, so extending this arm to the verifier would deny the negative control that the
# whole oracle-defense layer rests on. Only an edit that ADDS one where the before-text had
# none is denied - healing a locator inside a scenario that legitimately declares a `fault:`
# step stays allowed.
#
# The test in both cases is SUBSET, not equality: every assertion present BEFORE the edit
# must still be present after it, and still in force - not wrapped in a try/catch or an if, not
# behind a new early return, not commented out, not in a test the edit skips. Additions pass (the reviewer's orphan-assert arm of
# Check 2 handles those, and denying an addition would block the healer's sanctioned
# barrier asserts). Removals and rewrites are the weakening direction, and that is what
# gets denied. What "the same assertion" means differs per agent — see "what is compared" below.

set -uo pipefail
. "$(dirname "$0")/hook-lib.sh" || exit 0

hook_escape_hatch
input=$(cat) || exit 0
[ -n "$input" ] || exit 0
hook_require_jq "$input" assertion-contract 'healer|verifier'

tool=$(printf '%s' "$input" | jq -r '.tool_name // empty' 2>/dev/null) || exit 0
case "$tool" in Edit|Write) : ;; *) exit 0 ;; esac

# Who is writing. `agent_type` is optional in the payload — when it is absent (the main
# thread, or a harness that stopped sending it) this hook does NOT fire. That is a real
# limitation, stated in hooks/README.md: this layer is defence in depth for two known
# agents, never the backstop. Strip any plugin namespace so `qa-warden:healer` and `healer` both
# match, and lowercase so a display-name variant does not slip past.
agent=$(printf '%s' "$input" | jq -r '.agent_type // empty' 2>/dev/null | tr '[:upper:]' '[:lower:]')
agent=${agent##*:}; agent=${agent##*/}
case "$agent" in healer|verifier) : ;; *) exit 0 ;; esac

fp=$(printf '%s' "$input"  | jq -r '.tool_input.file_path // empty' 2>/dev/null)
cwd=$(printf '%s' "$input" | jq -r '.cwd // empty' 2>/dev/null)
abs=$(hook_abs_path "$fp" "$cwd") || exit 0

# Two file kinds carry the contract. The spec holds the expect(...) calls; the generator's
# `tests/<area>/<feature>.oracle.ts` (generator.md F-33) holds the expected VALUES those calls
# import: an expected total, an exact error string. Guarding only the spec left the cheapest
# weakening open: retype `EXPECTED_TOTAL` in the oracle module and every expect that imports it
# goes green with no assertion line touched.
case "$abs" in *.spec.ts|*.oracle.ts) : ;; *) exit 0 ;; esac
case "$abs" in */tests/*) : ;; *) exit 0 ;; esac
hook_qa_root "$abs" >/dev/null || exit 0

# The verifier AUTHORS the metamorphic twins (its step 8a), so its own twin files are its
# to write freely. The healer still heals locators inside them, and the subset rule below
# is correct for that, so only the verifier is exempted here.
case "$abs" in
  *.metamorphic.spec.ts) [ "$agent" = "verifier" ] && exit 0 ;;
esac

# BEFORE and AFTER text of the WHOLE FILE. An Edit carries only old_string and new_string, and
# those can be a fragment with no `expect(` in it: `Invalid credentials` -> `Something else`
# rewrites an assertion that neither string shows. So the replacement is applied here the way the
# Edit tool applies it (first match, or every match with replace_all; the tool itself refuses an
# ambiguous old_string) and the two versions of the file are compared, as for a Write.
#
# The two strings are compared with each other, as this hook used to do for every Edit, in two
# cases only: when the file does not contain old_string (the tool will refuse such an edit, but if
# a harness ever matched it more loosely than this does, the old check still stands), and for the
# verifier, whose whole-file reading leaves nested blocks out (see `elide` below). Not for the
# healer otherwise: old_string may stop mid-statement, and a timeout added there read as a rewrite.
#
# On a Write the "before" is the file already on disk — a full-file overwrite of an existing spec
# is exactly how an assertion disappears without an Edit ever being issued.
#
# whole_text <before|after> — prints that version of the file, or fails when old_string is absent.
# The tool reads CRLF as LF and matches a straight quote against a curly one, so this does too.
# One call per version: splitting both out of one string with ${x%%...} takes bash 3.2 seconds on
# a 100 KB file, and a hook that hits its timeout lets the edit through.
whole_text() {
  { printf '%s\n' "$input"; jq -Rs . < "$abs"; } | jq -ers --arg want "$1" '
    def lf: split("\r\n") | join("\n");
    def straight: gsub("[\u2018\u2019]"; "\u0027") | gsub("[\u201c\u201d]"; "\"");
    .[0].tool_input as $t | (.[1] | lf) as $f
    | (($t.old_string // "") | lf) as $o | (($t.new_string // "") | lf) as $n
    | ( if ($f | split($o) | length) > 1 then [$f, $o, $n]
        elif ($f | straight | split($o | straight) | length) > 1
          then [($f | straight), ($o | straight), ($n | straight)]
        else empty end )
    | . as [$f, $o, $n] | ($f | split($o)) as $p
    | if $want == "before" then $f
      elif $t.replace_all == true then ($p | join($n))
      else $p[0] + $n + ($p[1:] | join($o)) end' 2>/dev/null
}
frag_before=''; frag_after=''; before=''; after=''
if [ "$tool" = "Write" ]; then
  [ -f "$abs" ] || exit 0
  before=$(cat "$abs" 2>/dev/null) || exit 0
  after=$(printf '%s' "$input" | jq -r '.tool_input.content // empty' 2>/dev/null)
  [ -n "$before" ] || exit 0
else
  frag_before=$(printf '%s' "$input" | jq -r '.tool_input.old_string // empty' 2>/dev/null)
  frag_after=$(printf '%s' "$input"  | jq -r '.tool_input.new_string // empty' 2>/dev/null)
  [ -n "$frag_before" ] || exit 0
  if [ -f "$abs" ]; then
    { before=$(whole_text before) && after=$(whole_text after); } || { before=''; after=''; }
  fi
fi

# --- what is compared ----------------------------------------------------------------
#
# assertion-scan.awk tokenises the source and prints one record per assertion; its header explains
# the format. Both agents are judged on the same question — "is every assertion that existed
# before this edit still there, and still in force, after it?" — and differ only in what counts as
# "the same assertion":
#
#   healer    the argument of expect(...) is masked, so the LOCATOR is not part of the identity.
#             Re-pointing a locator is the healer's job.
#   verifier  nothing is masked. The verifier may not touch any part of an expect.
#
# In both readings a matcher's `timeout` option is dropped before comparing, and nothing else is.
# What survives is: which matcher is called, with what asserted literal and options — the surface
# healer.md §"Never change the assertion contract" forbids.
#
# The unit compared is a STATEMENT, not a line, so a Prettier-wrapped value is still seen.
#
# scan <mask> <elide> <ctx> [cap] — fail-open: an awk that errors makes the caller exit 0.
SCAN="$(dirname "$0")/assertion-scan.awk"
scan() { LC_ALL=C awk -v mode=assert -v mask="$1" -v elide="$2" -v ctx="$3" -v cap="${4:-0}" -v agent="$agent" -f "$SCAN" | LC_ALL=C sort; }
clean() { LC_ALL=C awk -v mode=clean -f "$SCAN"; }

# lost_records <before> <after> <mask> <elide> <ctx>
lost_records() {
  local b a cap
  b=$(printf '%s\n' "$1" | scan "$3" "$4" "$5") || return 1
  cap=$(printf '%s\n' "$b" | awk -F '\t' '$1 == "" && $2 == "cap" { print $3 }')
  a=$(printf '%s\n' "$2" | scan "$3" "$4" "$5" "$cap") || return 1
  LC_ALL=C comm -23 <(printf '%s\n' "$b") <(printf '%s\n' "$a")
}

# The oracle module has no expect(...) to normalise: every line of it IS contract. So the reading
# is every code line, comments dropped and whitespace squeezed, and the same SUBSET test applies:
# a line may be added (the verifier exporting a constant a twin needs) but never removed or
# rewritten. Neither agent's job ever changes one - the healer re-points locators, which live in
# the spec and the page objects, and the verifier imports these constants, never retypes them.
oracle_lines() {
  clean | awk '{ gsub(/[ \t]+/, " "); sub(/^ /, ""); sub(/ $/, ""); if ($0 != "") print }' | LC_ALL=C sort
}

lost=''; neutral=''
if [ "${abs%.oracle.ts}" != "$abs" ]; then
  if [ -n "$before" ]; then b=$before; a=$after; else b=$frag_before; a=$frag_after; fi
  b=$(printf '%s\n' "$b" | oracle_lines) || exit 0
  a=$(printf '%s\n' "$a" | oracle_lines) || exit 0
  lost=$(LC_ALL=C comm -23 <(printf '%s\n' "$b") <(printf '%s\n' "$a"))
  rule="${abs##*/} is the spec's oracle module (agents/generator.md F-33): it pins the expected
values the spec's assertions import. Changing or removing one changes what every test that
imports it proves, without touching a single expect(...) line. That is the canonical
silent-false-pass, and neither the healer nor the verifier may do it.

If the expected value is now wrong, this is a contract-change or a product bug, never a heal:
classify it, file bugs/<slug>.md, leave the test red, and kick the oracle back to the planner.
Adding a new export (a constant a twin needs) stays allowed."
elif [ "$agent" = "verifier" ]; then
  rule="Hard rule 1 in agents/verifier.md — you may NOT edit any expect(...), locator, matcher or
asserted value in the parent spec. You did not choose them, and the whole reason you exist as an
agent separate from the generator is that you have no authorship to defend.

Hand it back instead:
  - a mis-compiled oracle (right intent, wrong expect)  -> the GENERATOR, with <file>:<line>
  - a decorative or under-specified oracle              -> the PLANNER
Record the invariant as BLIND and withhold the route manifest. Do not make the probe land."
else
  rule="agents/healer.md §\"Never change the assertion contract\" — you patch selectors and waits.
Changing WHICH matcher is called (toHaveText -> toContainText, anything -> toBeVisible), flipping a
.not, retyping an expected string, number or regex, or dropping an assertion weakens what the
test proves. That is the canonical silent-false-pass.

Re-point the locator instead, or widen the matcher's own timeout — both keep the contract. If the
assertion itself is now wrong, this is a contract-change or a product bug: classify it, file
bugs/<slug>.md, revert, and kick the oracle back to the planner."
fi

if [ "${abs%.oracle.ts}" = "$abs" ]; then
  mask=0; [ "$agent" = "healer" ] && mask=1
  TAB=$(printf '\t')
  if [ -n "$frag_before" ] && { [ -z "$before" ] || [ "$agent" = "verifier" ]; }; then
    lost=$(lost_records "$frag_before" "$frag_after" "$mask" "$mask" 0) || exit 0
    lost=$(printf '%s\n' "$lost" | cut -f1)
  fi
  if [ -n "$before" ]; then
    # A `{ block }` inside an assertion statement is left out of its text for the healer, and for
    # the verifier's Edits, so a probe line may go into (and come out of) an expect(...).toPass body.
    elide=$mask; [ "$tool" = "Edit" ] && elide=1
    rec=$(lost_records "$before" "$after" "$mask" "$elide" 1) || exit 0
    # A test the edit renamed or removed has no per-title counterpart to compare with; its
    # assertions are still covered by the file-wide records.
    rec=$(printf '%s\n' "$rec" | awk -F "$TAB" '
      NF < 3 { next }
      $1 == "" { if ($2 == "title") gone[$3] = 1; next }
      { r[++n] = $0; t[n] = $3 }
      END { for (i = 1; i <= n; i++) if (t[i] == "" || !(t[i] in gone)) print r[i] }')
    more=$(printf '%s\n' "$rec" | awk -F "$TAB" '$1 != "" && $2 == "" && !seen[$1]++ { print $1 }')
    lost=$(printf '%s\n%s\n' "$lost" "$more" | awk 'NF && !seen[$0]++')
    neutral=$(printf '%s\n' "$rec" | awk -F "$TAB" '
      BEGIN {
        why["cond"]     = "now runs only on a condition (if / else / loop / switch / catch)"
        why["swallow"]  = "its failure is now swallowed (a try with a catch, or allSettled / race / any)"
        why["uncalled"] = "now sits in a function that no test, hook or test.step runs"
        why["exit"]     = "a new return / break / continue can now leave before it"
        why["skip"]     = "its test is now skipped or parked in a form your rules do not sanction"
        why["always"]   = "its test is now skipped or parked unconditionally"
      }
      $2 != "" { k = $2; sub(/[0-9]+$/, "", k); if (!seen[$1, k]++) print $1 "\n    -> " why[k] }')
  fi
fi

# --- healer-only: no NEWLY INTRODUCED network stub or fake clock ----------------------
# Counted, not merely grepped: the comparison is "more occurrences after than before", so an
# edit inside a scenario that already carries a declared `fault:` step is untouched, and only
# a net addition is denied. Comments are removed first: a spec may legitimately NAME the
# construct in a `// covers oracle:` narration.
if [ "$agent" = "healer" ]; then
  # The cleaned text is read as one line, and page['route'] as page.route, so neither a line break
  # nor a computed name hides a call.
  n_occurrences() {
    printf '%s\n' "$1" | clean | tr '\n' ' ' \
      | sed -E "s/\[[[:space:]]*['\"\`]([A-Za-z]+)['\"\`][[:space:]]*\]/.\\1/g; s/\?\.[[:space:]]*\(/(/g" \
      | grep -oE "$2" | grep -c . || true
  }
  if [ -n "$before" ]; then b_text=$before; a_text=$after; else b_text=$frag_before; a_text=$frag_after; fi

  # Keyed on the METHOD, not the receiver: page.route, context.route, page.context().route and
  # browserContext.route are one stub, and routeFromHAR / routeWebSocket are the same move by
  # another name (Playwright exposes all three on Page and BrowserContext, and clock on both).
  #
  # Two probes, spelled out rather than looped over packed "regex:label" strings: every
  # obvious delimiter is already a regex metacharacter here, and `[[:space:]]` contains a
  # colon, so a ${probe%%:*} split would silently truncate the pattern to `page\.route[[`
  # and match nothing. A gate that quietly stops matching is worse than no gate.
  probe_re=''; probe_what=''
  for n in 1 2; do
    if [ "$n" = 1 ]; then
      probe_re='\.(route|routeFromHAR|routeWebSocket)[[:space:]]*\('
      probe_what='a network stub (route / routeFromHAR / routeWebSocket)'
    else
      probe_re='\.clock[[:space:]]*\.'
      probe_what='a fake-clock call (clock.*)'
    fi
    re=$probe_re; what=$probe_what
    b=$(n_occurrences "$b_text" "$re"); a=$(n_occurrences "$a_text" "$re")
    [ "${a:-0}" -gt "${b:-0}" ] || continue
    hook_deny "QA Warden - the healer tried to INTRODUCE $what (PreToolUse hook).

This edit to ${abs##*/} adds an occurrence that was not there before ($b -> $a).

agents/healer.md §\"Anti-drift rule\": you patch selectors and waits. Neither of these is a patch.
  - page.route  - a red test whose backend is genuinely broken is the most valuable signal the
                  nightly produces. Stubbing that backend green converts a real outage into a
                  test that passes forever. A dependency that is down or flaky is a PRODUCT BUG
                  (file bugs/<slug>.md) or an ENVIRONMENT problem (escalate) - classify and stop.
  - page.clock  - runFor(...)/fastForward(...) is a sleep the waitForTimeout ban does not
                  lexically catch. It is legitimate only when a clock: step in the paired spec
                  declared it; reviewer Check 5 FAILs an undeclared one. For a timing flake,
                  re-point the locator or widen that matcher's own timeout: - both keep the
                  contract.

If you believe this is a false positive, say so in your handoff rather than working around it;
the operator can disable the layer for a session (hooks/README.md)."
  done
fi

[ -n "$lost" ] && hook_deny "QA Warden — the $agent tried to change an assertion (PreToolUse hook).

Removed or rewritten by this edit to ${abs##*/}:
$(printf '%s' "$lost" | sed 's/^/    /' | head -5)

$rule

If you believe this is a false positive, say so in your handoff rather than working around it;
the operator can disable the layer for a session (hooks/README.md)."

if [ -n "$neutral" ]; then
  if [ "$agent" = "verifier" ]; then
    park="A BLIND scenario is parked with test.fixme(true, 'bugs/<slug>.md') inside the body of that one
test (step 8b). Any other skip, and any marker at describe or file level, is not yours to add."
  else
    park="A product bug is parked with test.fail(<observed> === <buggyValue>, 'bugs/<slug>.md: <why>')
inside the body of that one test, with the assertion left intact below it; a scenario that cannot
run at all, with test.fixme(true, 'bugs/<slug>.md') in the same place. test.skip, a marker with no
bugs/ link, an unconditional test.fail and a marker at describe or file level are not heals."
  fi
  hook_deny "QA Warden — the $agent tried to neutralise an assertion (PreToolUse hook).

The assertion text is unchanged, but after this edit to ${abs##*/} it can no longer fail the test
the way it could before:
$(printf '%s' "$neutral" | sed 's/^/    /' | head -8)

A test that stays green because its assertion no longer runs is the canonical silent-false-pass.
Keep every existing assertion unconditional. An optional step (a banner to dismiss) may be wrapped,
as long as no assertion is inside the wrapper.
$park

If you believe this is a false positive, say so in your handoff rather than working around it;
the operator can disable the layer for a session (hooks/README.md)."
fi

exit 0
