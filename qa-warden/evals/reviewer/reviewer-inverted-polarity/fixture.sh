#!/usr/bin/env bash
# Planted defect: no_order_created is true but the test asserts that the order confirmation is shown.
# shellcheck source=qa-warden/evals/_lib/shop-project.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../_lib" && pwd)/shop-project.sh"
replace_in tests/checkout/summary-total.spec.ts \
  'await expect(page.getByTestId('\''order-confirmation'\'')).toHaveCount(0);' \
  'await expect(page.getByTestId('\''order-confirmation'\'')).toHaveCount(1);'
