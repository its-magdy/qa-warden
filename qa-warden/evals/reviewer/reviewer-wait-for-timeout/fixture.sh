#!/usr/bin/env bash
# Planted defect: a hard sleep before the assertions.
# shellcheck source=qa-warden/evals/_lib/base-project.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../_lib" && pwd)/base-project.sh"
replace_in tests/auth/login.spec.ts \
  '    // oracle: error_shown
' \
  '    await page.waitForTimeout(2000);
    // oracle: error_shown
'
