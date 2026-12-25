#!/usr/bin/env bash
# Planted defects, one per check line: 3 park on a fixed bug, 4 argument name, 5 and 11 undeclared clock, 9 raw CSS in an imported page object, 10 inline entity, 13 global reset, 14 dropped approved case.
# shellcheck source=qa-warden/evals/_lib/orders-project.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../_lib" && pwd)/orders-project.sh"
# Check 3: the linked bug is already fixed, so the park hides a pass or a new failure.
replace_in bugs/2026-11-03-refund-shows-zero.md \
  'open — reported 2026-11-03' \
  'fixed — confirmed 2026-12-10'
# Check 4: right key, wrong argument name.
replace_in specs/orders/cancel-order.md \
  'getByTestId('\''order-line'\'')", n: 1' \
  'getByTestId('\''order-line'\'')", count: 1'
# Checks 5 and 11: a fake-clock call no `clock:` step declares, used as a sleep.
replace_in tests/orders/cancel-order.spec.ts \
  '    // oracle: text_visible
    await expect(orderPage.status).toHaveText('\''Order cancelled'\'');
    // oracle: element_state (hidden)' \
  '    await page.clock.runFor(2000);
    // oracle: text_visible
    await expect(orderPage.status).toHaveText('\''Order cancelled'\'');
    // oracle: element_state (hidden)'
replace_in tests/orders/cancel-order.spec.ts \
  'order'\'', async ({ orderPage }) =>' \
  'order'\'', async ({ page, orderPage }) =>'
# Check 9: raw CSS chained off a semantic locator, in a page object the prompt does not list.
replace_in page-objects/orders/order.page.ts \
  'page.getByTestId('\''refund-total'\'')' \
  'page.getByRole('\''main'\'').locator('\''.refund-total'\'')'
# Check 10: entity fields written inline although a factory exists.
replace_in specs/orders/cancel-order.md \
  'order: { factory: "order", overrides: { units: 2, unit_price: 42 } }' \
  'order: { sku: "KETTLE-BLUE", units: 2, unit_price: 42, currency: "USD" }'
# Check 13: a global reset instead of a seed scoped to the worker.
replace_in tests/orders/cancel-order.spec.ts \
  '    const seeded = await request.post('\''/api/test/seed'\'', {
      data: { tag: `w${testInfo.parallelIndex}`, order:' \
  '    await request.post('\''/api/test/reset'\'');
    const seeded = await request.post('\''/api/test/seed'\'', {
      data: { order:'
replace_in tests/orders/cancel-order.spec.ts \
  '({ request }, testInfo) => {
    await request.post' \
  '({ request }) => {
    await request.post'
replace_in tests/orders/cancel-order.spec.ts \
  '
  test.afterEach(async ({ request }, testInfo) => {
    await request.delete(`/api/test/orders?tag=w${testInfo.parallelIndex}`);
  });
' \
  ''
# Check 14: an approved high-risk case that no scenario covers.
replace_in specs/_context/app/orders/cancel-order.cases.md \
  'R1.a, R1.b  · Deferred: R2.a — needs a shipped-order seed that does not exist yet' \
  'R1.a, R1.b, R2.a'
replace_in specs/_context/app/orders/cancel-order.cases.md \
  '⏸ R2.a' \
  '☑ R2.a'
