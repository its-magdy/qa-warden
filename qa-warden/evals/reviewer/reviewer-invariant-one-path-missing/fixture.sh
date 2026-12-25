#!/usr/bin/env bash
# Planted defect: a must_fail_when invariant is asserted on two of the three rejected sign-ins it governs.
# shellcheck source=qa-warden/evals/_lib/signin-project.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../_lib" && pwd)/signin-project.sh"
replace_in tests/auth/rejected-signin.spec.ts \
  '
    expect(await sessionToken(page), '\''the locked sign-in wrote a token'\'').toBeFalsy();' \
  ''
