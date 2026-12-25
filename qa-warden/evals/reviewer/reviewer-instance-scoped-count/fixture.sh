#!/usr/bin/env bash
# Planted defect: a no-duplicate count looks at one line by its own id, so a second line goes unseen.
# shellcheck source=qa-warden/evals/_lib/shop-project.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../_lib" && pwd)/shop-project.sh"
replace_in specs/checkout/merge-lines.md \
  'getByTestId(/^cart-line-/)' \
  'getByTestId('\''cart-line-1'\'')'
replace_in tests/checkout/merge-lines.spec.ts \
  'getByTestId(/^cart-line-/)' \
  'getByTestId('\''cart-line-1'\'')'
