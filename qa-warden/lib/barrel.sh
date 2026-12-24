#!/usr/bin/env bash
# barrel.sh — does the project's fixtures/test.ts build on scripts/prod-guard-fixture.ts, and which
# specs go around it? Sourced, never run; writes nothing. bin/qa-scaffold (init, --resync) and doctor
# Check 8c ask the same question here. A heuristic over import lines, not a module resolver: it can say
# the guard is imported, not that a hand-written barrel exports the guarded `test`.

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

# imports_playwright_test <file> — succeeds when <file> can get Playwright's own `test`: by name, as
# the default import, or through `import * as pw`.
imports_playwright_test() {
  imports_test_from "$1" '@playwright/test' && return 0
  ts_flat "$1" | grep -qE "import[[:space:]]+(\*[[:space:]]*as[[:space:]]+)?[A-Za-z_\$][A-Za-z0-9_\$]*[[:space:]]*(,[^;'\"]*)?[[:space:]]from[[:space:]]*['\"]@playwright/test['\"]"
}

GUARD_FIXTURE_RE='[^'"'"'"]*/scripts/prod-guard-fixture(\.ts)?'

# barrel_has_guard <project-dir> — fixtures/test.ts imports the guarded `test`, itself or through a
# sibling it imports (the `mergeTests(pomTest, seedTest)` layout moves the extend() into one).
barrel_has_guard() {
  local barrel="$1/fixtures/test.ts" rel rel_re
  imports_test_from "$barrel" "$GUARD_FIXTURE_RE" && return 0
  while IFS= read -r rel; do
    [ -n "$rel" ] || continue
    # Only a sibling the barrel takes `test` from, not one it takes a type or a page object from.
    rel_re="\\./$(printf '%s' "$rel" | sed 's/[][\\.*^$+?(){}|]/\\&/g')"
    imports_test_from "$barrel" "$rel_re" \
      || ts_flat "$barrel" | grep -qE "export[[:space:]]*\\*[[:space:]]*from[[:space:]]*['\"]${rel_re}['\"]" || continue
    imports_test_from "$1/fixtures/${rel%.ts}.ts" "$GUARD_FIXTURE_RE" && return 0
  done < <(ts_flat "$barrel" | grep -oE "from[[:space:]]*['\"]\./[^'\"]+['\"]" | sed -E "s/^from[[:space:]]*['\"]\.\/([^'\"]+)['\"]\$/\1/")
  return 1
}

# specs_around_barrel <project-dir> — the spec and setup files under tests/, and the fixture files
# under fixtures/ other than the barrel, that take `test` from @playwright/test, one per line. A fixture
# file counts because mergeTests() sets its automatic fixtures up beside the guard, in list order.
# `_`-prefixed scratch files are never collected, so not listed.
specs_around_barrel() {
  local f
  (cd "$1" && { find tests -type f \( -name '*.spec.ts' -o -name '*.setup.ts' \); find fixtures -type f -name '*.ts' ! -path fixtures/test.ts; } 2>/dev/null) | grep -v '/_' | sort | while IFS= read -r f; do
    if imports_playwright_test "$1/$f"; then printf '%s\n' "$f"; fi
  done
}
