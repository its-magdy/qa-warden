#!/usr/bin/env bash
# session-check.sh — SessionStart hook. Denies nothing. It tells the user, once, when the two
# PreToolUse hooks cannot check anything because no jq on this machine runs.
#
# Those hooks print the same warning per edit, but Claude Code shows it only for an edit in the main
# session. The healer and the verifier, the two agents assertion-contract.sh guards, are subagents:
# their warning ends up in a transcript nobody opens. SessionStart runs in the main session.

set -uo pipefail
. "$(dirname "$0")/hook-lib.sh" || exit 0

hook_escape_hatch
input=$(cat) || exit 0
hook_find_jq >/dev/null && exit 0

# Only in a QA project: this runs at the start of every session in every repository. No jq here, so
# the payload is read the way the other hooks read it for their own warning.
cwd=$(hook_raw_field "$input" cwd)
[ -n "$cwd" ] || cwd=${CLAUDE_PROJECT_DIR:-}
dir=$cwd
while [ -n "$dir" ] && ! hook_is_qa_dir "$dir"; do
  case "$dir" in */*) dir=${dir%/*} ;; *) dir='' ;; esac
done
# Or up to two levels below: a monorepo opened at its root. The other hooks find the project from the
# edited file, so they work there too.
if [ -z "$dir" ] && [ -n "$cwd" ]; then
  for f in "$cwd"/*/playwright.config.ts "$cwd"/*/*/playwright.config.ts; do
    hook_is_qa_dir "${f%/*}" && { dir=${f%/*}; break; }
  done
fi
[ -n "$dir" ] || exit 0

printf '%s\n' '{"systemMessage":"QA Warden: the write-time hooks are OFF. They need jq, and no jq on PATH (or /usr/bin/jq) runs on this machine, so nothing stops the healer or the verifier from weakening an assertion. Install a jq built for this CPU (macOS: brew install jq), then run /qa-warden:doctor."}'
exit 0
