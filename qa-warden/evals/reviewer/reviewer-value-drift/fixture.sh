#!/usr/bin/env bash
# Planted defect: asserted literal differs from the oracle value (green-but-wrong).
# shellcheck source=qa-warden/evals/_lib/base-project.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../_lib" && pwd)/base-project.sh"
replace_in tests/auth/login.spec.ts \
  'toHaveText('\''Invalid email or password'\'')' \
  'toHaveText('\''Invalid credentials'\'')'
