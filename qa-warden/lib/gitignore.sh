#!/usr/bin/env bash
# gitignore.sh — does a project's .gitignore cover a path? Sourced, never run. bin/qa-scaffold (which
# appends the missing rules) and doctor Check 6b (which reports them) ask the same question here, so
# repair and detection cannot disagree. The rules themselves are in manifests/gitignore-rules.txt.
#
# gitignore_state <dir> <path-relative-to-dir> — prints one word, writes nothing:
#   shared   a .gitignore covers it (the project's own, or an outer repo's)
#   local    only this machine ignores it (.git/info/exclude or the user's global excludes file), so
#            a teammate's clone does not
#   no       nothing ignores it, or git could not say
#   nogit    no git, or <dir> is not in a repository
# `--no-index`: without it git answers "not ignored" for a TRACKED path whatever the rules say.
gitignore_state() {
  local src
  command -v git >/dev/null 2>&1 && git -C "$1" rev-parse --git-dir >/dev/null 2>&1 || { echo nogit; return 0; }
  if git -C "$1" -c core.excludesFile=/dev/null check-ignore -q --no-index -- "$2" 2>/dev/null; then
    # .gitignore files outrank info/exclude, so a match credited to info/exclude has no .gitignore rule.
    # -z: the source is the first NUL-ended field, whatever characters its path has.
    IFS= read -r -d '' src < <(printf '%s\0' "$2" | git -C "$1" -c core.excludesFile=/dev/null check-ignore -z -v --no-index --stdin 2>/dev/null)
    case "$src" in
      */info/exclude) echo local ;;
      *) echo shared ;;
    esac
  elif git -C "$1" check-ignore -q --no-index -- "$2" 2>/dev/null; then
    echo local
  else
    echo no
  fi
}
