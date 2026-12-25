#!/bin/sh
# spec-ready.sh — may this spec be compiled? The one parser of the "This test fails if…" list and
# its [human] / [observed] marks. The format: skills/test-case-contract/SKILL.md §"The spec file".
#
#   spec-ready.sh check <specs/….md>   for /qa-warden:gen, before it starts an agent. Exit codes:
#                                        0  compile it (list confirmed, or an older spec without one)
#                                        2  no such spec
#                                        3  stop: a line is not confirmed, or the list cannot be read
#   spec-ready.sh state <specs/….md>   one word for doctor: none | confirmed | unconfirmed | unreadable
#
# It fails closed on a list it half understands (a line without a mark, a list with no lines), and
# open only on a spec that has no trace of a list: those predate the format and stay valid.
USAGE='usage: spec-ready.sh check|state <specs/….md>'
MODE="${1:?$USAGE}"; SPEC="${2:?$USAGE}"
case "$MODE" in check|state) : ;; *) echo "$USAGE" >&2; exit 2 ;; esac

if [ ! -f "$SPEC" ]; then
  name="${SPEC#specs/}"; name="${name%.md}"
  echo "NO SPEC: $SPEC does not exist. Draft it first: /qa-warden:new-spec $name \"<what should happen>\""
  exit 2
fi

# One line per list item: `<n> <TAB> human|observed|none <TAB> <text>`, then `state <TAB> <word>`.
# An item counts when it is under the heading (a deeper sub-heading does not end the section) or
# when it carries a mark, wherever it is, so moving a line cannot hide it. Fenced code is skipped,
# but a heading seen only inside a fence means a fence was left open: unreadable, not "no list".
ITEMS=$(awk '
  function level(s) { match(s, /^#+/); return RLENGTH }
  function flush() {
    if (text == "") return
    # A mark inside the text (a mixed line, or an unnumbered one glued on) is not a confirmed line.
    if (mark == "human" && index(tolower(text), "[observed]")) mark = "observed"
    if (mark != "human") open = 1
    print n "\t" mark "\t" text; text = ""
  }
  {
    sub(/\r$/, ""); low = tolower($0)
    title = (low ~ /^ ? ? ?(#+[ \t]*|\*\*)this test fails if/)
    if ($0 ~ /^[ \t]*(```|~~~)/) { flush(); fence = !fence; next }
    if (fence) { if (title) hidden = 1; next }
    if (title) { flush(); found = 1; inlist = 1; s = $0; sub(/^ +/, "", s); lv = level(s); if (lv < 1) lv = 6; next }
    if ($0 ~ /^#+[ \t]/) { flush(); if (level($0) <= lv) inlist = 0; next }
    if ($0 ~ /^[ \t]*([0-9]+[.)]|[-*+])[ \t]/) {
      t = $0; sub(/^[ \t]*([0-9]+[.)]|[-*+])[ \t]+/, "", t)
      u = t; gsub(/^[*`]+/, "", u); lu = tolower(u); m = "none"
      if (lu ~ /^\[human\]/) m = "human"
      else if (lu ~ /^\[observed\]/) m = "observed"
      flush()
      if (!inlist && m == "none") next
      if (m != "none") { t = substr(u, length(m) + 3); sub(/^[*`]+/, "", t); sub(/^[ \t]+/, "", t) }
      n++; mark = m; text = (t == "" ? "(empty line)" : t)
      next
    }
    if ($0 ~ /^[ \t]*$/) { flush(); next }
    if (text != "") { t = $0; sub(/^[ \t]+/, "", t); text = text " " t }
  }
  END {
    flush()
    if (n) print "state\t" (open ? "unconfirmed" : "confirmed")
    else print "state\t" ((found || hidden) ? "unreadable" : "none")
  }' "$SPEC")
TAB=$(printf '\t')
state=$(printf '%s\n' "$ITEMS" | sed -n "s/^state$TAB//p")
[ -n "$state" ] || state=unreadable
[ "$MODE" = state ] && { echo "$state"; exit 0; }

case "$state" in
  none)
    echo "READY: $SPEC has no \"This test fails if…\" list (an older spec). Nothing to confirm."
    exit 0 ;;
  confirmed)
    echo "READY: a person confirmed every line of \"This test fails if…\" in $SPEC."
    exit 0 ;;
  unreadable)
    echo "STOP: $SPEC has a \"This test fails if…\" heading but no readable list under it (or a \`\`\` block above it is not closed)."
    echo "Write one numbered line for each way the app can be wrong, each starting with [human] or [observed]."
    exit 3 ;;
esac
echo "STOP: nobody has confirmed these lines of \"This test fails if…\" in $SPEC."
echo "They say what the app does today, which can be the bug:"
printf '%s\n' "$ITEMS" | awk -F'\t' '
  $1 == "state" || $2 == "human" { next }
  { t = $0; sub(/^[^\t]*\t[^\t]*\t/, "", t); print "  " $1 ". " t ($2 == "none" ? "   (no [human] or [observed] mark)" : "") }'
echo "Right? Reply \"confirm all\" or \"confirm <numbers>\", or change [observed] to [human] in the file."
echo "Wrong? Say what should happen instead."
exit 3
