#!/usr/bin/env bash
# Shared fixture for the rare cases of Check 2: one correct spec + test with two `fault:` steps and
# three barriers. A reviewer that counts a barrier as an orphan assert fails a correct test here.
#   - response fault (payments 503): proved by its paired `network_response_status` oracle
#   - abort fault (recommendations): proved by the handler hit count, a barrier with no oracle item
#   - the `Checkout` heading before the click and `toHaveURL` after it: barriers with no oracle item
# shellcheck source=qa-warden/evals/_lib/base-project.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/base-project.sh"
rm specs/auth/login.md tests/auth/login.spec.ts
mkdir -p specs/checkout tests/checkout

cat > specs/checkout/payment-outage.md <<'SPEC'
# Checkout — a payment outage is reported and the cart survives

The payment API is down, and so is the recommendations service. The guest still reaches the payment
page, sees the outage message after paying, and keeps the one item in the cart. A new guest cart on
the test site always opens with one sample item, so the test adds nothing.

```yaml
name: payment outage keeps the cart
tags: [regression, checkout]
site: app
steps:
  - fault: { url: "**/api/recommendations/**", abort: "connectionfailed" }
  - fault: { url: "**/api/payments", status: 503, json: { error: "unavailable" } }
  - "Navigate to {{base_url}}/checkout"
  - "Click the Continue to payment button"
  - "Click the Pay now button"
oracle:
  network_response_status: { url: "**/api/payments", status: 503 }
  error_shown: "Payment is unavailable. Your cart is saved."
  count_equals: { locator: "getByTestId('cart-line')", n: 1 }
```
SPEC

cat > tests/checkout/payment-outage.spec.ts <<'TEST'
import { test, expect } from '../../fixtures/test';

test.describe('checkout/payment-outage', { tag: ['@regression', '@checkout', '@site:app'] }, () => {
  test('payment outage keeps the cart', async ({ page }) => {
    let recommendationFaults = 0;
    await page.route('**/api/recommendations/**', async (route) => {
      recommendationFaults++;
      await route.abort('connectionfailed');
    });
    await page.route('**/api/payments', async (route) => {
      await route.fulfill({ status: 503, json: { error: 'unavailable' } });
    });

    const recommendationsFailed = page.waitForEvent('requestfailed');
    await page.goto('/checkout');
    await recommendationsFailed;
    expect(recommendationFaults, 'the recommendations fault never fired').toBeGreaterThan(0);
    await expect(page.getByRole('heading', { name: 'Checkout' })).toBeVisible();
    await page.getByRole('button', { name: 'Continue to payment' }).click();
    await expect(page).toHaveURL(/\/checkout\/payment$/);

    const paymentResponse = page.waitForResponse('**/api/payments');
    await page.getByRole('button', { name: 'Pay now' }).click();
    // oracle: network_response_status
    expect((await paymentResponse).status()).toBe(503);
    // oracle: error_shown
    await expect(page.getByRole('alert')).toHaveText('Payment is unavailable. Your cart is saved.');
    // oracle: count_equals
    await expect(page.getByTestId('cart-line')).toHaveCount(1);
  });
});
TEST
