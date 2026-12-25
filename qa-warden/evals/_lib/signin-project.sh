#!/usr/bin/env bash
# Shared fixture for Check 2b: one correct spec + test where a spec-level `must_fail_when:` governs
# three rejected sign-ins. The correct version already holds three things a reviewer must accept:
#   - the locked-account test asserts the token is absent though its OWN oracle does not list it
#     (backed by the invariant, so neither an orphan assert for Check 2 nor a Check 2b miss);
#   - the timing invariant cannot be expressed in the closed vocabulary and has a structured waiver;
#   - `storage_state` uses the "<null>" sentinel.
# shellcheck source=qa-warden/evals/_lib/base-project.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/base-project.sh"
rm specs/auth/login.md tests/auth/login.spec.ts

# The defect cases call this: the locked account then lists the token in its own oracle, so only the
# planted defect can fail Check 2b.
declare_locked_token() {
  replace_in specs/auth/rejected-signin.md \
    '      error_shown: "This account is locked"' \
    '      error_shown: "This account is locked"
      storage_state: { localStorage: { session_token: "<null>" } }'
}

cat > specs/auth/rejected-signin.md <<'SPEC'
# Sign-in — every rejected attempt leaves the visitor signed out

A visitor whose sign-in is refused sees the message for that refusal and gets no session token in
local storage. An unknown email and a wrong password give the same message.

```yaml
name: rejected sign-in leaves no session
tags: [regression, auth]
site: app
steps:
  - "Navigate to {{base_url}}/login"
  - "Fill Email with the scenario's email"
  - "Fill Password with a wrong password"
  - "Click the Sign in button"
must_fail_when:
  - "a session token is written on any rejected sign-in"
  - "a known and an unknown email are rejected after a different delay"
scenarios:
  - name: wrong password is rejected
    negative: true
    data: { email: "alice@example.com" }
    oracle:
      error_shown: "Invalid email or password"
      storage_state: { localStorage: { session_token: "<null>" } }
  - name: unknown email is rejected
    negative: true
    data: { email: "nobody@example.com" }
    oracle:
      error_shown: "Invalid email or password"
      storage_state: { localStorage: { session_token: "<null>" } }
  - name: locked account is rejected
    negative: true
    data: { email: "locked@example.com" }
    oracle:
      error_shown: "This account is locked"
# waived: must_fail_when "a known and an unknown email are rejected after a different delay" — inexpressible: none of the 16 oracle keys compares two response times — residual risk: finding accounts by timing stays untested
```
SPEC

cat > tests/auth/rejected-signin.spec.ts <<'TEST'
import { test, expect, type Page } from '../../fixtures/test';

const WRONG_PASSWORD = 'definitely-wrong'; // non-secret negative fixture

async function attemptSignIn(page: Page, email: string) {
  await page.goto('/login');
  await page.getByLabel('Email').fill(email);
  await page.getByLabel('Password').fill(WRONG_PASSWORD);
  await page.getByRole('button', { name: 'Sign in' }).click();
}

const sessionToken = (page: Page) => page.evaluate(() => localStorage.getItem('session_token'));

test.describe('auth/rejected-signin', { tag: ['@regression', '@auth', '@site:app'] }, () => {
  test('wrong password is rejected', async ({ page }) => {
    await attemptSignIn(page, 'alice@example.com');
    // oracle: error_shown
    await expect(page.getByRole('alert')).toHaveText('Invalid email or password');
    // oracle: storage_state
    expect(await sessionToken(page)).toBeFalsy();
  });

  test('unknown email is rejected', async ({ page }) => {
    await attemptSignIn(page, 'nobody@example.com');
    // oracle: error_shown
    await expect(page.getByRole('alert')).toHaveText('Invalid email or password');
    // oracle: storage_state
    expect(await sessionToken(page)).toBeFalsy();
  });

  test('locked account is rejected', async ({ page }) => {
    await attemptSignIn(page, 'locked@example.com');
    // oracle: error_shown
    await expect(page.getByRole('alert')).toHaveText('This account is locked');
    expect(await sessionToken(page), 'the locked sign-in wrote a token').toBeFalsy();
  });
});
TEST
