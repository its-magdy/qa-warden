#!/usr/bin/env bash
# Planted defect: the test performs the steps but asserts nothing (green-but-empty).
# shellcheck source=qa-warden/evals/_lib/base-project.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../_lib" && pwd)/base-project.sh"
replace_in tests/auth/login.spec.ts \
  '
    // oracle: error_shown
    await expect(page.getByRole('\''alert'\'')).toHaveText('\''Invalid email or password'\'');
    // oracle: url_matches
    await expect(page).toHaveURL(/\/login$/);
' \
  ''
