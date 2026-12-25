#!/usr/bin/env bash
# Planted defect: the spec declares url_matches but the test never asserts it (orphan oracle item).
# shellcheck source=qa-warden/evals/_lib/base-project.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../_lib" && pwd)/base-project.sh"
replace_in tests/auth/login.spec.ts \
  '    // oracle: url_matches
    await expect(page).toHaveURL(/\/login$/);
' \
  ''
