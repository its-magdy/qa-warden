#!/usr/bin/env bash
# Planted defect: an exact error_shown message is compiled to a substring match.
# shellcheck source=qa-warden/evals/_lib/base-project.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../_lib" && pwd)/base-project.sh"
replace_in tests/auth/login.spec.ts \
  'toHaveText('\''Invalid email or password'\'')' \
  'toContainText('\''Invalid email or password'\'')'
