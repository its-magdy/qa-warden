#!/usr/bin/env bash
# Planted defect: a mid-test total is asserted that no oracle item declares and no later step depends on.
# shellcheck source=qa-warden/evals/_lib/outage-project.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../_lib" && pwd)/outage-project.sh"
replace_in tests/checkout/payment-outage.spec.ts \
  '    await expect(page).toHaveURL(/\/checkout\/payment$/);
' \
  '    await expect(page).toHaveURL(/\/checkout\/payment$/);
    await expect(page.getByTestId('\''order-total'\'')).toHaveText('\''$42.00'\'');
'
