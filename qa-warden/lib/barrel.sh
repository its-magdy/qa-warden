#!/usr/bin/env bash
# barrel.sh — does the project's fixtures/test.ts build on scripts/prod-guard-fixture.ts, and which
# specs go around it? Sourced, never run; writes nothing. bin/qa-scaffold (init, --resync) and doctor
# Check 8c ask the same question here. It reads import lines, so it can say the guard is wired, not
# that a hand-written barrel re-exports the guarded `test`.

# ts_flat <file> — the file with whole-line comments dropped and joined into one line, so an import
# spread over several lines reads as one.
ts_flat() {
  sed -e 's/\r$//' -e '/^[[:space:]]*\/\//d' -e '/^[[:space:]]*\*/d' -e '/^[[:space:]]*\/\*.*\*\/[[:space:]]*$/d' "$1" 2>/dev/null | tr '\n' ' '
}

# imports_test_from <file> <module-ERE> — succeeds when <file> imports, or re-exports, the VALUE
# `test` (renamed or not) from a module matching the pattern. `import type {…}` and `type Page` do
# not count.
imports_test_from() {
  ts_flat "$1" | grep -qE "(import|export)[[:space:]]*\{([^}]*[,[:space:]])?test([[:space:],][^}]*)?\}[[:space:]]*from[[:space:]]*['\"]$2['\"]"
}

GUARD_FIXTURE_RE='[^'"'"'"]*/scripts/prod-guard-fixture(\.ts)?'

# barrel_has_guard <project-dir> — fixtures/test.ts imports the guarded `test`, itself or through a
# sibling it imports (the `mergeTests(pomTest, seedTest)` layout moves the extend() into one).
barrel_has_guard() {
  local barrel="$1/fixtures/test.ts" rel
  imports_test_from "$barrel" "$GUARD_FIXTURE_RE" && return 0
  while IFS= read -r rel; do
    [ -n "$rel" ] || continue
    imports_test_from "$1/fixtures/${rel%.ts}.ts" "$GUARD_FIXTURE_RE" && return 0
  done < <(ts_flat "$barrel" | grep -oE "from[[:space:]]*['\"]\./[^'\"]+['\"]" | sed -E "s/^from[[:space:]]*['\"]\.\/([^'\"]+)['\"]\$/\1/")
  return 1
}

# specs_around_barrel <project-dir> — the spec and setup files under tests/ that import `test` from
# @playwright/test, one per line. `_`-prefixed scratch files are never collected, so not listed.
specs_around_barrel() {
  local f
  (cd "$1" && find tests -type f \( -name '*.spec.ts' -o -name '*.setup.ts' \) 2>/dev/null) | grep -v '/_' | sort | while IFS= read -r f; do
    if imports_test_from "$1/$f" '@playwright/test'; then printf '%s\n' "$f"; fi
  done
}
