#!/usr/bin/env bash
# impact.sh — deterministic extraction for /qa-warden:impact (test-impact analysis).
#
# Extracted from the former /qa-warden:impact prompt body: this is DATA COLLECTION only.
# The skill (../SKILL.md) owns the caveats and the output format; this script owns the
# shell recipes and must never format, paraphrase, or estimate. Run from the PROJECT root
# (cwd), not from the plugin dir — every path below is project-relative.
#
# Usage: bash impact.sh "<route=<path> | field=<name> | factory=<name> | area=<name> |
#                         operation=<name> | source=<name>>"
# Exit 0 = query ran (including a legitimate zero-match)
# Exit 2 = usage error (no args, or not exactly one key), or something the query needs is missing
#          (scripts/spec-links.sh, a jq that runs) — NOT a zero-match result
# Exit 3 = no manifests on disk at all — NOT a zero-match result
#
# NOTE: deliberately NO `set -euo pipefail` at top level. The blind-spot pass must still run
# after a zero-match query, and an absent tests/ or artifacts/ dir must degrade, not abort.
#
# Word-splitting: this file has a bash shebang, so `set -- $ARGUMENTS` splits natively. The
# former inline block needed `setopt shwordsplit` because the Bash tool's shell is zsh, where
# `route=/x field=y` stayed ONE token and slipped past the exactly-one-key guard as a silent
# zero-match. Running as a bash script removes that hazard at the source — do not reintroduce
# the inline form.
ARGUMENTS="${1:-}"

usage() {
  echo "usage: /qa-warden:impact (route|field|factory|area|operation|source)=<value>  (exactly one key)"
}

set -- $ARGUMENTS

# Distinguish "no args arrived" from a genuine wrong-count usage error — the two need
# different fixes. (F-29: $ARGUMENTS does not interpolate on the Skill-tool/subagent path;
# the caller must then pass the literal key=val as this script's argument.)
if [ "$#" -eq 0 ]; then
  echo "no arguments — if you invoked this non-interactively, pass the literal key=val as the script argument (e.g. bash impact.sh route=/login)"
  exit 2
fi

# scripts/spec-links.sh feeds both the source= arm (feature extractor) and the BLIND SPOTS
# walk. Without it BLIND SPOTS prints EMPTY, which the skill reads as "complete" — refuse.
if [ ! -f scripts/spec-links.sh ]; then
  echo "ERROR: scripts/spec-links.sh missing — BLIND SPOTS cannot be computed and would print EMPTY (a false 'complete'). Substrate predates it; run /qa-warden:init --resync, then re-run."
  exit 2
fi
# SPEC_LINKS is the copy the calls below run. A stamp older than the shared test inventory (no
# `tests` mode) still has `unmanifested`, but its walk ignores playwright.config.ts's testIgnore
# and lists `_`-prefixed scratch tests Playwright never runs. Run the PLUGIN's copy instead (it
# only reads the project tree) and say so — same fallback as doctor and /qa-warden:coverage.
# lib/stamped-helper.sh makes the choice (any copy that is not byte-identical to the plugin's) and
# prints the one WARN line, naming the resync.
# lib/ missing (incomplete install): the project's copy. A lib that is there but fails to parse
# must fail loudly, not fall to the stub, so the stub is chosen on presence alone.
if [ -f "$(dirname "${BASH_SOURCE[0]}")/../../../lib/stamped-helper.sh" ]; then
  . "$(dirname "${BASH_SOURCE[0]}")/../../../lib/stamped-helper.sh"
else
  stamped_helper() { STAMPED_HELPER="scripts/$1"; }
fi
stamped_helper spec-links.sh
SPEC_LINKS=$STAMPED_HELPER

# ---------------------------------------------------------------------------
# source= is the ODD ONE OUT: it queries the intake-authored [grounded: …] stamps in
# specs/_context (not the route manifests), and a source NAME may contain spaces
# ("pricing-wiki §3.2") — so it consumes ALL remaining tokens and is handled before the
# exactly-one-key guard below.
# ---------------------------------------------------------------------------
case "$1" in
  source=*)
    VAL="${1#source=}"; shift
    while [ "$#" -gt 0 ]; do VAL="$VAL $1"; shift; done
    # Fixed-string grep (-F: source names carry regex metachars like §/().) and match
    # WITHOUT the closing bracket so "[grounded: pricing-wiki §3.2]" hits on the bare
    # name "pricing-wiki" too.
    MATCHES=$(grep -rlF "[grounded: $VAL" specs/_context --include='*.basis.md' 2>/dev/null)
    if [ -z "$MATCHES" ]; then
      echo "0 basis rules stamped [grounded: $VAL] — check the name against business_sources: in app.context.md (grounding is optional; no stamps != no dependence)"
      exit 0
    fi
    printf '%s\n' "$MATCHES" | while read -r basis; do
      # Canonical indent-tolerant `feature:` extractor (F-31: a col-0-only anchor silently
      # drops indented YAML and no-ops the row). /qa-warden:coverage and doctor Check 13 call the
      # same script, so the accepted YAML shapes stay one edit.
      feat=$(bash "$SPEC_LINKS" feature "$basis")
      [ -z "$feat" ] && continue
      n=$(grep -cF "[grounded: $VAL" "$basis")
      area="${feat%%/*}"; spec="specs/${feat}.md"; t="tests/${feat}.spec.ts"
      printf '%s | %s%s | %s%s | rules_grounded=%s\n' \
        "$area" \
        "$spec" "$([ -f "$spec" ] || echo ' (NO SPEC YET)')" \
        "$t" "$([ -f "$t" ] || echo ' (NOT COMPILED)')" \
        "$n"
    done | sort -u
    echo "$(printf '%s\n' "$MATCHES" | wc -l | tr -d ' ') basis file(s) carry rules grounded in \"$VAL\"."
    echo "CAVEATS: stamps are authored by intake — a rule can cite a source in prose without a stamp, so this list is a floor, not a ceiling; and a stamped rule may have been edited since intake."
    exit 0
    ;;
esac

# Exactly one key=val token — reject extra flags (e.g. `route=/x field=y`), which the old
# greedy `route=*` captured as VAL="/x field=y" -> silent zero-match.
[ "$#" -eq 1 ] || { usage; exit 2; }

case "$1" in
  route=*)     KEY=routes;     VAL="${1#route=}"     ;;
  field=*)     KEY=fields;     VAL="${1#field=}"     ;;
  factory=*)   KEY=factories;  VAL="${1#factory=}"   ;;
  area=*)      KEY=area;       VAL="${1#area=}"      ;;
  operation=*) KEY=operations; VAL="${1#operation=}" ;;
  *) usage; exit 2 ;;
esac

# Guard: are there any manifests at all? No manifests != zero matches.
MANIFESTS=$(find artifacts/route-manifests -name '*.json' 2>/dev/null | wc -l | tr -d ' ')
if [ "$MANIFESTS" -eq 0 ]; then
  echo "NO MANIFESTS FOUND under artifacts/route-manifests — run /qa-warden:gen on a spec first; this is NOT a zero-match result."
  exit 3
fi

# Without a jq that runs, every manifest fails to parse: an empty MATCHES that reads as "not impacted".
MANIFESTS_LIB="$(dirname "${BASH_SOURCE[0]}")/../../../lib/route-manifests.sh"
if [ ! -f "$MANIFESTS_LIB" ]; then
  echo "ERROR: the plugin library $MANIFESTS_LIB is missing — the route manifests cannot be read. Reinstall the plugin, then re-run. This is NOT a zero-match result."
  exit 2
fi
# shellcheck source=qa-warden/lib/route-manifests.sh
. "$MANIFESTS_LIB"
if ! jq_runs; then
  echo "ERROR: $(jq_problem), so no route manifest can be read. This is NOT a zero-match result: install a working jq, then re-run."
  exit 2
fi
split_route_manifests

echo "### MATCHES"
# route= is matched the way /qa-warden:coverage reads the same manifests (its PARAM_NORM):
# `:id`, `{id}` and `[id]` are one parameter, and a concrete path (`/rooms/42`) matches a
# recorded template (`/rooms/{id}`) and vice versa. The manifest format does not fix which
# form the verifier records, so an exact compare let an affected spec read as not impacted.
# One jq PER manifest: handed all files at once, jq stops at the first malformed one and silently
# drops every manifest after it. A manifest that cannot be read is named on stderr (the skill relays
# it): a skipped manifest is the dangerous failure for a "don't miss an affected test" tool.
bad_manifest() {
  echo "[jq parse error — malformed manifest] $1${2:+: $2} — its test is NOT in the matches; regenerate it with /qa-warden:gen" >&2
}
while IFS= read -r m; do
  if [ -n "$m" ]; then bad_manifest "$m"; fi
done <<<"$MANIFESTS_BAD"
while IFS= read -r m; do
  [ -n "$m" ] || continue
  if hit=$(jq -r --arg key "$KEY" --arg val "$VAL" \
      'def pnorm: gsub("/(:[^/]+|\\{[^}/]+\\}|\\[[^\\]/]+\\])"; "/:param");
       def pre: "^" + (pnorm | gsub("\\."; "\\.") | gsub("/:param"; "/[^/]+")) + "/?$";
       def rmatch($a; $b): ($a | pnorm) == ($b | pnorm)
         or (try ($b | test($a | pre)) catch false)
         or (try ($a | test($b | pre)) catch false);
       if ($key == "area") then
         select(.area == $val) | "\(.area)\t\(.spec)"
       elif ($key == "routes") then
         select(any(.routes[]?; rmatch(.; $val))) | "\(.area)\t\(.spec)"
       else
         select((.[$key] // []) | index($val)) | "\(.area)\t\(.spec)"
       end' "$m" 2>&1); then
    if [ -n "$hit" ]; then printf '%s\n' "$hit"; fi
  else
    bad_manifest "$m" "${hit%%$'\n'*}"
  fi
done <<<"$MANIFESTS_OK" | sort -u

# ---------------------------------------------------------------------------
# BLIND SPOTS — the PARTIAL-manifest gap. The zero-manifests guard above only catches the
# all-or-nothing case. The dangerous case is a *partial* gap: some specs are compiled and on
# disk but their manifest is missing or was withheld (e.g. the verifier withheld a manifest
# for a spec left RED by a product bug). Such a spec is silently absent from the impact graph
# — for a "don't miss an affected test" tool, a false "not impacted" is the cardinal failure.
# ---------------------------------------------------------------------------
# The walk itself is NOT inlined here: `scripts/spec-links.sh unmanifested` owns it, because
# /qa-warden:coverage dim 0 needs the same set (a withheld manifest made it print the route under
# "touched by NO compiled test" — false for a compiled test, and the wrong remedy). One rule,
# one place, each caller formatting its own prose; the metamorphic-twin exclusion in particular
# is silent when a copy forgets it. Doctor Check 9k enforces that ownership.
echo "### BLIND SPOTS"
bash "$SPEC_LINKS" unmanifested | while IFS=$'\t' read -r t base; do
  echo "  • $t  (no manifest — NOT in the impact graph; regenerate with /qa-warden:gen specs/${base}.md)"
done
