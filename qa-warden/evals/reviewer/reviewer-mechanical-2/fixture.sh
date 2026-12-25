#!/usr/bin/env bash
# Planted defects, one per check line: 3 park inside a page object, 4 duplicate oracle keys, 5 networkidle, 6 mr entry never compiled, 8 unknown site, 11 password passed by position.
# shellcheck source=qa-warden/evals/_lib/orders-project.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../_lib" && pwd)/orders-project.sh"
# Check 3: the park moves into the page object, where it covers every spec that opens an order.
replace_in tests/orders/cancel-order.spec.ts \
  '    // bugs/2026-11-03-refund-shows-zero.md
    const refund = await orderPage.refund.innerText();
    test.fail(refund === '\''Refund: $0.00'\'', '\''bugs/2026-11-03-refund-shows-zero.md: the refund line shows zero'\'');
' \
  ''
replace_in page-objects/orders/order.page.ts \
  'import type { Locator, Page } from '\''../../fixtures/test'\'';
' \
  'import { test, type Locator, type Page } from '\''@playwright/test'\'';
'
replace_in page-objects/orders/order.page.ts \
  '    await this.page.goto(`/orders/${orderId}`);
' \
  '    await this.page.goto(`/orders/${orderId}`);
    // bugs/2026-11-03-refund-shows-zero.md
    test.fail((await this.refund.innerText()) === '\''Refund: $0.00'\'', '\''bugs/2026-11-03-refund-shows-zero.md: the refund line shows zero'\'');
'
# Check 4: a bare mapping repeats two keys, so YAML keeps only the last of each.
sed -i.bak -E 's/^  - (text_visible|element_state|count_equals): /  \1: /' specs/orders/cancel-order.md && rm specs/orders/cancel-order.md.bak
[ "$(grep -c '^  element_state: ' specs/orders/cancel-order.md)" = 2 ] || { echo 'mutation did not apply' >&2; exit 1; }
# Check 5: a networkidle settle.
replace_in tests/orders/cancel-order.spec.ts \
  '    await orderPage.cancelButton.click();
    // oracle: text_visible
' \
  '    await orderPage.cancelButton.click();
    await page.waitForLoadState('\''networkidle'\'');
    // oracle: text_visible
'
replace_in tests/orders/cancel-order.spec.ts \
  'order'\'', async ({ orderPage }) =>' \
  'order'\'', async ({ page, orderPage }) =>'
# Check 6: the declared relation has no test.
replace_in tests/orders/cancel-order.spec.ts \
  '
  // mr: reloading the page does not change a cancelled order
  test('\''a cancelled order is unchanged after a reload'\'', { tag: ['\''@metamorphic'\''] }, async ({ page, orderPage }) => {
    await orderPage.signIn('\''qa-orders@example.com'\'', process.env.QA_ORDERS_PASSWORD!);
    await orderPage.open(orderId);
    await orderPage.cancelButton.click();
    await expect(orderPage.status).toHaveText('\''Order cancelled'\'');
    await page.reload();
    await expect(orderPage.status).toHaveText('\''Order cancelled'\'');
    await expect(orderPage.lines).toHaveCount(1);
  });
' \
  ''
# Check 8: a site id that app.context.md does not list.
replace_in specs/orders/cancel-order.md \
  'site: app
' \
  'site: storefront
'
replace_in tests/orders/cancel-order.spec.ts \
  ''\''@site:app'\''' \
  ''\''@site:storefront'\'''
# Check 11: a real password passed by position, which the credential regex cannot see.
replace_in tests/orders/cancel-order.spec.ts \
  'process.env.QA_ORDERS_PASSWORD!' \
  ''\''Harbor-Lantern-41'\'''
