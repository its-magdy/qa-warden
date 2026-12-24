#!/usr/bin/env bash
# route-manifests.sh — which files under artifacts/route-manifests/ can be read? Sourced, never run;
# writes nothing. /qa-warden:coverage and /qa-warden:impact answer from the same manifests, so they
# ask here which ones count. Each file is judged alone: with all of them handed to one jq, a single
# malformed file hid every manifest after it, and its tests' routes read as untested.

# jq_runs — succeeds when a jq is on PATH and runs. `command -v` is not enough: a jq of the wrong CPU
# architecture is found and then fails on every file, which looks like every file being malformed.
jq_runs() {
  jq -n 1 >/dev/null 2>&1
}

# jq_problem — the reason jq_runs failed, as half a sentence.
jq_problem() {
  if command -v jq >/dev/null 2>&1; then
    echo "jq at $(command -v jq) does not run (wrong CPU architecture?)"
  else
    echo "jq is not installed"
  fi
}

# split_route_manifests — sets $MANIFESTS_OK and $MANIFESTS_BAD, one path per line. A file counts as
# readable when it holds exactly one JSON object whose routes, if any, are a list of strings; an empty
# file is not (jq reads it without complaint and prints nothing). Call it only when jq_runs.
split_route_manifests() {
  local f
  MANIFESTS_OK=""; MANIFESTS_BAD=""
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    if jq -en '[inputs] | length == 1 and (.[0] | type == "object" and
        (.routes == null or (.routes | type == "array" and all(type == "string"))))' \
        "$f" >/dev/null 2>&1; then
      MANIFESTS_OK="$MANIFESTS_OK$f
"
    else
      MANIFESTS_BAD="$MANIFESTS_BAD$f
"
    fi
  done < <(find artifacts/route-manifests -name '*.json' 2>/dev/null | sort)
  MANIFESTS_OK=${MANIFESTS_OK%$'\n'}; MANIFESTS_BAD=${MANIFESTS_BAD%$'\n'}
}
