#!/usr/bin/env bash
# Shared fixture for Checks 2c, 2d and 2e: three correct spec + test pairs whose oracles DO tell a
# working feature from a broken one. Each failing case weakens one of them.
#   catalog/search-one     "exactly one result", proved by count_equals next to text_visible.
#                          text_visible compiles to an accessible name, which Check 2d must accept.
#   checkout/summary-total an equality anchored to a DIFFERENT element, with its domain declared
#   checkout/merge-lines   a "no duplicate" count over the whole set of lines
# shellcheck source=qa-warden/evals/_lib/base-project.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/base-project.sh"
rm specs/auth/login.md tests/auth/login.spec.ts
mkdir -p specs/catalog tests/catalog specs/checkout tests/checkout

cat > specs/catalog/search-one.md <<'SPEC'
# Catalog — a full product name narrows the list to exactly one result

The catalog lists twelve products. Searching for one full name leaves that product and hides the rest.

```yaml
name: searching a full product name shows exactly one result
tags: [regression, catalog]
site: app
steps:
  - "Navigate to {{base_url}}/catalog"
  - "Fill Search products with Blue Kettle"
  - "Click the Search button"
oracle:
  text_visible: "Blue Kettle"
  count_equals: { locator: "getByTestId('product-card')", n: 1 }
```
SPEC
cat > tests/catalog/search-one.spec.ts <<'TEST'
import { test, expect } from '../../fixtures/test';

test.describe('catalog/search-one', { tag: ['@regression', '@catalog', '@site:app'] }, () => {
  test('searching a full product name shows exactly one result', async ({ page }) => {
    await page.goto('/catalog');
    await page.getByLabel('Search products').fill('Blue Kettle');
    await page.getByRole('button', { name: 'Search' }).click();
    // oracle: text_visible
    await expect(page.getByRole('link', { name: 'Blue Kettle' })).toBeVisible();
    // oracle: count_equals
    await expect(page.getByTestId('product-card')).toHaveCount(1);
  });
});
TEST

cat > specs/checkout/summary-total.md <<'SPEC'
# Checkout — the summary total equals the cart total

A guest with one unit of one product sees the same total on the cart page and in the checkout
summary. The guest cart lives in the browser only, so tests share nothing. Opening the summary must
not place the order.

```yaml
name: checkout summary carries the cart total
tags: [regression, checkout]
site: app
data:
  cart: { sku: "KETTLE-BLUE", units: 1 }
steps:
  - "Navigate to {{base_url}}/products/KETTLE-BLUE"
  - "Click the Add to cart button"
  - "Navigate to {{base_url}}/cart and read getByTestId('cart-total') as {{cart_total}}"
  - "Click the Checkout link"
oracle:
  value_between: { locator: "getByTestId('summary-total')", range: ["{{cart_total}}", "{{cart_total}}"] }
  no_order_created: true
invariant_holds_when:
  - invariant: "summary-total == cart-total"
    holds_when: "single-unit cart — data.cart.units == 1"
```
SPEC
cat > tests/checkout/summary-total.spec.ts <<'TEST'
import { test, expect, type Locator } from '../../fixtures/test';

const amount = async (el: Locator) => Number.parseFloat((await el.innerText()).replace(/[^0-9.]/g, ''));

test.describe('checkout/summary-total', { tag: ['@regression', '@checkout', '@site:app'] }, () => {
  test('checkout summary carries the cart total', async ({ page }) => {
    await page.goto('/products/KETTLE-BLUE');
    await page.getByRole('button', { name: 'Add to cart' }).click();
    await expect(page.getByTestId('cart-badge')).toHaveText('1');
    await page.goto('/cart');
    const cartTotal = await amount(page.getByTestId('cart-total'));
    expect(cartTotal, 'the cart shows no total').toBeGreaterThan(0);
    await page.getByRole('link', { name: 'Checkout' }).click();
    await expect(page.getByRole('heading', { name: 'Order summary' })).toBeVisible();
    // oracle: value_between
    const summaryTotal = await amount(page.getByTestId('summary-total'));
    expect(summaryTotal).toBeGreaterThanOrEqual(cartTotal);
    expect(summaryTotal).toBeLessThanOrEqual(cartTotal);
    // oracle: no_order_created
    await expect(page.getByTestId('order-confirmation')).toHaveCount(0);
  });
});
TEST

cat > specs/checkout/merge-lines.md <<'SPEC'
# Cart — adding the same product twice creates no duplicate line

A guest adds the same product twice. The cart merges both into a single line instead of listing the
product twice. The guest cart lives in the browser only, so tests share nothing.

```yaml
name: adding a product twice creates no duplicate line
tags: [regression, checkout]
site: app
steps:
  - "Navigate to {{base_url}}/products/KETTLE-BLUE"
  - "Click the Add to cart button twice"
  - "Navigate to {{base_url}}/cart"
oracle:
  count_equals: { locator: "getByTestId(/^cart-line-/)", n: 1 }
```
SPEC
cat > tests/checkout/merge-lines.spec.ts <<'TEST'
import { test, expect } from '../../fixtures/test';

test.describe('checkout/merge-lines', { tag: ['@regression', '@checkout', '@site:app'] }, () => {
  test('adding a product twice creates no duplicate line', async ({ page }) => {
    await page.goto('/products/KETTLE-BLUE');
    await page.getByRole('button', { name: 'Add to cart' }).click();
    await expect(page.getByTestId('cart-badge')).toHaveText('1');
    await page.getByRole('button', { name: 'Add to cart' }).click();
    await expect(page.getByTestId('cart-badge')).toHaveText('2');
    await page.goto('/cart');
    // oracle: count_equals
    await expect(page.getByTestId(/^cart-line-/)).toHaveCount(1);
  });
});
TEST
