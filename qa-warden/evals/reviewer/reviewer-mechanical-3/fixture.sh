#!/usr/bin/env bash
# Planted defects, one per check line: 3 test.fixme with no bug link, 4 a key outside the vocabulary, 11 an undeclared network stub.
# shellcheck source=qa-warden/evals/_lib/orders-project.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../_lib" && pwd)/orders-project.sh"
# Check 3: a parked test that links no bug.
replace_in tests/auth/idle-timeout.spec.ts \
  "test('an expired session stays expired after a reload'" \
  "test.fixme('an expired session stays expired after a reload'"
# Check 4: a key that is not one of the 16.
replace_in specs/auth/idle-timeout.md \
  '  storage_state: { localStorage: { session_token: "<null>" } }' \
  '  session_cleared: true'
# Check 11: a stub no `fault:` step declares. It makes the sign-in pass without the server.
replace_in tests/auth/idle-timeout.spec.ts \
  "async function signIn(page: Page) {
" \
  "async function signIn(page: Page) {
  await page.route('**/api/session', (route) => route.fulfill({ status: 200, json: { token: 'stub' } }));
"
