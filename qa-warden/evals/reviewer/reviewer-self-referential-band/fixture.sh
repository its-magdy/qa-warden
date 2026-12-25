#!/usr/bin/env bash
# Planted defect: the summary total is compared with a value read from the summary total itself.
# shellcheck source=qa-warden/evals/_lib/shop-project.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../_lib" && pwd)/shop-project.sh"
replace_in specs/checkout/summary-total.md \
  '  - "Navigate to {{base_url}}/cart and read getByTestId('\''cart-total'\'') as {{cart_total}}"
  - "Click the Checkout link"
' \
  '  - "Navigate to {{base_url}}/cart"
  - "Click the Checkout link and read getByTestId('\''summary-total'\'') as {{cart_total}}"
'
replace_in tests/checkout/summary-total.spec.ts \
  '    const cartTotal = await amount(page.getByTestId('\''cart-total'\''));
    expect(cartTotal, '\''the cart shows no total'\'').toBeGreaterThan(0);
' \
  ''
replace_in tests/checkout/summary-total.spec.ts \
  '    // oracle: value_between
' \
  '    const cartTotal = await amount(page.getByTestId('\''summary-total'\''));
    expect(cartTotal, '\''the summary shows no total'\'').toBeGreaterThan(0);
    // oracle: value_between
'
