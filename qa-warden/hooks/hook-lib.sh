#!/usr/bin/env bash
# hook-lib.sh — shared guards for the hooks in this directory.
#
# Sourced by assertion-contract.sh, spec-lint.sh and session-check.sh. Not a hook itself.
#
# Everything here exists to answer one question safely: "is this tool call one the QA
# toolkit is allowed to have an opinion about?" The default answer is NO. A plugin hook
# fires in EVERY session in EVERY repository the plugin is enabled in — including repos
# that have nothing to do with this toolkit — so every guard below is written to exit 0
# (stay out of the way) on the slightest doubt. A hook that blocks wrongly breaks every
# session; that is the whole reason this layer was withheld for so long.
#
# FAIL-OPEN is a rule, not a preference: a bug in a hook must degrade to "the reviewer
# catches it at PR time", never to "the agent cannot write a file".

# --- escape hatch -------------------------------------------------------------------
# QA_HOOKS_OFF=1 disables the whole layer for a session. Mirrors the QA_ALLOW_PROD
# precedent: one documented, greppable env var rather than N per-check toggles.
# Deliberately NOT fail-closed on a placeholder value the way prod-guard is — this layer
# protects a review contract, not a production database, and an operator who cannot turn
# a linter off will route around it instead.
hook_escape_hatch() { [ "${QA_HOOKS_OFF:-}" = "1" ] && exit 0; return 0; }

# --- deny ---------------------------------------------------------------------------
# Emit the PreToolUse deny envelope and exit 0. Exit 0 + JSON is the documented decision
# path; exit 2 also blocks but routes the reason through stderr, which renders worse.
# Built with `jq -n` so the reason (which quotes the offending source line) can never
# break the JSON the harness parses — a malformed envelope is a non-blocking error, i.e.
# a silently-skipped gate.
hook_deny() {
  jq -nc --arg r "$1" '{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision:"deny",permissionDecisionReason:$r}}'
  exit 0
}

# --- preconditions ------------------------------------------------------------------
# jq is load-bearing for parsing the hook payload. It is an UNDECLARED dependency in a
# consumer project (doctor Check 0 FAILs on it for the same reason) — but a missing jq
# must not block writes, so this is the fail-open arm, not a refusal.
#
# hook_find_jq — prints the first jq that RUNS: every jq on PATH in order, then the system one.
# `command -v` is not enough: an x86-only jq on an arm64 Mac is on PATH, dies with "Bad CPU
# type", and every read below then came back empty, so both hooks allowed everything and said
# nothing. doctor.sh uses this too, so it reports on the jq the hooks really get.
hook_find_jq() {
  local j
  while IFS= read -r j; do
    [ "$("$j" -n 1 2>/dev/null)" = 1 ] && { printf '%s\n' "$j"; return 0; }
  done < <(type -aP jq 2>/dev/null; echo /usr/bin/jq)
  return 1
}

# hook_require_jq <payload> <hook name> <covers function> — routes every later `jq` call to a working
# one. With none, the write still proceeds and a `systemMessage` says it was not checked; printing it
# without a permissionDecision leaves the normal permission flow alone. The user sees it only for an
# edit in the main session: a subagent's goes to its own transcript, so session-check.sh gives the
# same warning when the session starts. Only for an edit the hook would have looked at, which it asks
# the hook itself (`covers <abs path> <agent_type>`), because this runs on every Edit and Write in
# every repository.
hook_require_jq() {
  local fp cwd abs
  if HOOK_JQ=$(hook_find_jq); then return 0; fi
  fp=$(hook_raw_field "$1" file_path); cwd=$(hook_raw_field "$1" cwd)
  abs=$(hook_abs_path "$fp" "$cwd") || exit 0
  "$3" "$abs" "$(hook_raw_field "$1" agent_type)" || exit 0
  # A fixed string: with no jq there is nothing here that could escape a path safely.
  printf '{"systemMessage":"QA Warden: the %s hook is OFF. It needs jq, and no jq on PATH (or /usr/bin/jq) runs on this machine, so this edit was NOT checked. Install a jq built for this CPU (macOS: brew install jq), then run /qa-warden:doctor."}\n' "$2"
  exit 0
}
jq() { command "${HOOK_JQ:-jq}" "$@"; }

# hook_raw_field <json> <key> — a string field of the payload without jq, for the warning above
# and nothing else. Inside another string value the key's quotes are escaped, so they cannot match.
hook_raw_field() {
  printf '%s' "$1" | tr '\n' ' ' | grep -oE "\"$2\"[[:space:]]*:[[:space:]]*\"([^\"\\\\]|\\\\.)*\"" | head -n 1 \
    | sed -e 's/^"[^"]*"[[:space:]]*:[[:space:]]*"//' -e 's/"$//' -e 's/\\\(.\)/\1/g'
}

# --- project marker -----------------------------------------------------------------
# hook_qa_root <abs-path> — prints the QA project root that owns <abs-path>, and returns
# non-zero when there isn't one. Callers MUST write `root=$(hook_qa_root "$abs") || exit 0`:
# these helpers run inside a command substitution, so an `exit` in here would kill only the
# subshell and let the hook sail on — the fail-open path would silently become fail-closed.
#
# Two conditions must BOTH hold, and neither is about the file being edited:
#   1. the path sits under a `tests/` or `page-objects/` directory, and
#   2. the nearest scaffolded QA project above the file is the one that directory belongs to.
#
# The marker pair is `playwright.config.ts` + `scripts/prod-guard.ts`. Both are stamped by
# bin/qa-scaffold on every /qa-warden:init and both are in manifests/resync-set.txt, so they exist
# from the first minute of a project's life and are force-restored by --resync. Plain
# `playwright.config.ts` alone is NOT enough: it is present in thousands of unrelated
# repositories, and matching on it would make this plugin lint every Playwright project
# its owner happens to open. `prod-guard.ts` is this toolkit's own filename.
#
# Deliberately NOT keyed on specs/_context/app.context.md: that file is written by
# /qa-warden:explore, not by the scaffold, so a freshly-initialised project would be unguarded.
#
# The root is found by walking UP from the file to the nearest directory holding the marker
# pair, not by cutting the path at its first `/tests/`: that cut made a project that itself
# lives under a directory named `tests` (`/repo/tests/qa/`, a common monorepo layout) resolve
# to `/repo`, and both hooks silently stopped firing there.
hook_qa_root() {
  local abs="$1" dir next
  case "$abs" in */tests/*|*/page-objects/*) : ;; *) return 1 ;; esac
  dir="${abs%/*}"
  while [ -n "$dir" ]; do
    if hook_is_qa_dir "$dir"; then
      case "${abs#"$dir"/}" in
        tests/*|page-objects/*) printf '%s\n' "$dir"; return 0 ;;
        *) return 1 ;;
      esac
    fi
    next="${dir%/*}"
    [ "$next" = "$dir" ] && break   # a relative path with no slash left — stop, never spin
    dir="$next"
  done
  return 1
}

# hook_is_qa_dir <dir> — the marker pair described above.
hook_is_qa_dir() { [ -f "$1/playwright.config.ts" ] && [ -f "$1/scripts/prod-guard.ts" ]; }

# --- the file before and after an Edit ----------------------------------------------
# hook_whole_text <payload> <abs path> <before|after> — prints that version of the whole file, or
# fails when old_string is not in it. The tool reads CRLF as LF and matches a straight quote against
# a curly one, so this does too. One call per version: splitting both out of one string with
# ${x%%...} takes bash 3.2 seconds on a 100 KB file, and a hook that hits its timeout lets the edit
# through.
hook_whole_text() {
  { printf '%s\n' "$1"; jq -Rs . < "$2"; } | jq -ers --arg want "$3" '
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
# assertion-scan.awk prints stand-ins for the blanks and commas inside string literals.
hook_readable() { tr '\004\005\006\007' ' \t, '; }

# --- path resolution ----------------------------------------------------------------
# The harness may hand us a relative file_path; resolve it against the session cwd from
# the payload (NOT $PWD — the hook process inherits a cwd we do not control).
# Same subshell caveat as hook_qa_root: returns non-zero instead of exiting.
hook_abs_path() {
  local fp="$1" cwd="$2"
  case "$fp" in
    "") return 1 ;;
    /*) printf '%s\n' "$fp" ;;
    *)  printf '%s\n' "${cwd:-.}/$fp" ;;
  esac
}
