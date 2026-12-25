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
# A Latin-1 byte aborts BSD awk and sed in a UTF-8 locale.
export LC_ALL=C
USAGE='usage: spec-ready.sh check|state <specs/….md>'
MODE="${1:?$USAGE}"; SPEC="${2:?$USAGE}"
case "$MODE" in check|state) : ;; *) echo "$USAGE" >&2; exit 2 ;; esac

[ "$MODE" = state ] && [ ! -r "$SPEC" ] && { echo unreadable; exit 0; }
if [ ! -f "$SPEC" ]; then
  name="${SPEC#specs/}"; name="${name%.md}"
  echo "NO SPEC: $SPEC does not exist. Draft it first: /qa-warden:new-spec $name \"<what should happen>\""
  exit 2
fi

[ -r "$SPEC" ] || { echo "STOP: $SPEC cannot be opened for reading."; exit 3; }

# Prints `<number> <TAB> human|observed|none <TAB> <text>` per list line, then `why`, `nonum` and
# `state` rows. <number> is the one written in the file, so "confirm 2" means the line a person sees
# there. Anything under the heading that is not a list line or its direct continuation, a mark
# without the heading, or a fence left open makes the list unreadable instead of being skipped.
ITEMS=$(awk '
  function level(s) { sub(/^ +/, "", s); match(s, /^#+/); return RLENGTH }
  function istitle(s) {
    s = tolower(s); sub(/^[^a-z]+/, "", s)
    if (s !~ /^this test fails if/) return 0
    return (substr(s, 19) !~ /[a-z]/)
  }
  function broken(w) { if (why == "") why = w }
  function flush() {
    if (text == "") return
    # A mark inside the text (a mixed line, or an unnumbered one glued on) is not a confirmed line.
    if (mark == "human" && index(tolower(text), "[observed")) mark = "observed"
    if (mark != "human") open = 1
    print num "\t" mark "\t" text; text = ""
  }
  {
    sub(/\r$/, ""); title = istitle($0)
    if ($0 ~ /^[ \t]*(```|~~~)/) {
      flush(); if (inlist && !fence) broken("a code block inside the list")
      fence = !fence; next
    }
    if (fence) { if (title) hidden = 1; next }
    if (title) { flush(); found = 1; inlist = 1; lv = level($0); if (lv < 1) lv = 2; next }
    if ($0 ~ /^ ? ? ?#+[ \t]/) { flush(); if (level($0) <= lv) inlist = 0; next }
    if ($0 ~ /^[ \t]*$/) { flush(); next }
    if ($0 ~ /^[ \t]*([0-9]+[.)]|[-*+])[ \t]/) {
      flush()
      t = $0; sub(/^[ \t]*/, "", t); w = (t ~ /^[0-9]/) ? t + 0 : "-"
      sub(/^([0-9]+[.)]|[-*+])[ \t]+/, "", t)
      u = t; sub(/^[*`]+/, "", u); lu = tolower(u); m = "none"
      if (lu ~ /^\[human\]/) m = "human"
      else if (lu ~ /^\[observed\]/) m = "observed"
      if (!inlist && m == "none") next
      if (m != "none") { t = substr(u, length(m) + 3); sub(/^[*`]+/, "", t); sub(/^[ \t]+/, "", t) }
      n++; num = w; mark = m; text = (t == "" ? "(empty line)" : t)
      if (w == "-" || (w in seen)) nonum = 1
      seen[w] = 1; next
    }
    # "2.the total", "(2) the total", a bullet sign or a comment right under a line is a slip, not a wrap.
    if (inlist && $0 ~ /^[ \t]*(\(?[0-9]+[.)][^0-9]|•|<!--)/) { flush(); broken("not a list line: " $0); next }
    if (text != "") { t = $0; sub(/^[ \t]+/, "", t); text = text " " t; next }
    if (inlist && $0 !~ /^[-=]+[ \t]*$/) broken("not a list line: " $0)
    if (!inlist && tolower($0) ~ /^[ \t]*[*`]*\[observed\]/) broken("a marked line outside the list: " $0)
  }
  END {
    flush()
    if (hidden || (fence && (found || n))) broken("a code block that is not closed")
    if (n && !found) broken("marked lines, but no \"## This test fails if…\" heading above them")
    if (found && !n) broken("no list lines under the heading")
    if (why != "") print "why\t" why
    if (nonum) print "nonum\t1"
    print "state\t" (why != "" ? "unreadable" : n ? (open ? "unconfirmed" : "confirmed") : "none")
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
    echo "STOP: the \"This test fails if…\" list in $SPEC cannot be read:"
    printf '%s\n' "$ITEMS" | sed -n "s/^why$TAB/  /p"
    echo "Under that heading, write only one numbered line for each way the app can be wrong, each starting with [human] or [observed]."
    exit 3 ;;
esac
echo "STOP: nobody has confirmed these lines of \"This test fails if…\" in $SPEC."
echo "They say what the app does today, which can be the bug:"
printf '%s\n' "$ITEMS" | awk -F'\t' '
  $1 == "state" || $1 == "nonum" || $2 == "human" { next }
  { t = $0; sub(/^[^\t]*\t[^\t]*\t/, "", t); print "  " ($1 == "-" ? "-" : $1 ".") " " t ($2 == "none" ? "   (no [human] or [observed] mark)" : "") }'
if printf '%s\n' "$ITEMS" | grep -q "^nonum$TAB"; then
  echo "Right? Reply \"confirm all\", or change [observed] to [human] in the file (to confirm single lines, number them 1, 2, 3 first)."
else
  echo "Right? Reply \"confirm all\" or \"confirm <numbers>\", or change [observed] to [human] in the file."
fi
echo "Wrong? Say what should happen instead."
exit 3
