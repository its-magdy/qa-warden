#!/usr/bin/env bash
# Planted defect: a // verified: comment quotes an invariant the spec no longer declares.
# shellcheck source=qa-warden/evals/_lib/signin-project.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../_lib" && pwd)/signin-project.sh"
declare_locked_token
replace_in tests/auth/rejected-signin.spec.ts \
  '    await expect(page.getByRole('\''alert'\'')).toHaveText('\''This account is locked'\'');
' \
  '    await expect(page.getByRole('\''alert'\'')).toHaveText('\''This account is locked'\'');
    // verified: must_fail_when "the locked message reveals the unlock time" → CATCHES (injection: DOM text)
'
