#!/usr/bin/env bash
# Shared fixture for the mechanical checks (3-6, 8-11, 13, 14): two correct spec + test pairs that use
# every sanctioned exception those checks list, so the control fails on a reviewer that forgot one:
#   3  a conditional `test.fail` linked to an OPEN bug; a conditional `test.skip` guard
#   4  `oracle:` as a list with one key used twice
#   5  `page.clock` calls declared by `clock:` steps
#   6  `mr:` entries compiled into the parent file (no separate twin file)
#   10 a credentials-only `data.user` next to a `factory:` entity
#   11 the "<null>" sentinel
#   13 a seed scoped to the worker
#   14 a deferred case with no scenario
# shellcheck source=qa-warden/evals/_lib/base-project.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/base-project.sh"
rm specs/auth/login.md tests/auth/login.spec.ts
mkdir -p specs/orders tests/orders page-objects/orders bugs specs/_context/app/orders

cat > specs/orders/cancel-order.md <<'SPEC'
# Orders — a customer cancels an order before it ships

A signed-in customer opens an unshipped order and cancels it. The page confirms the cancellation,
shows the full refund, offers Reorder instead of Cancel, and still lists the one order line.

```yaml
name: customer cancels an unshipped order
tags: [regression, orders]
site: app
basis: orders/cancel-order
data:
  user: { email: "qa-orders@example.com", password_env: "QA_ORDERS_PASSWORD" }
  order: { factory: "order", overrides: { units: 2, unit_price: 42 } }
steps:
  - "Seed data.order for this worker"
  - "Sign in as data.user"
  - "Open the seeded order"
  - "Click the Cancel order button"
oracle:
  - text_visible: "Order cancelled"
  - element_state: { locator: "getByRole('button', { name: 'Cancel order' })", state: "hidden" }
  - element_state: { locator: "getByRole('button', { name: 'Reorder' })", state: "visible" }
  - count_equals: { locator: "getByTestId('order-line')", n: 1 }
  - text_visible: "Refund: $84.00"
mr: ["reloading the page does not change a cancelled order"]
```
SPEC

cat > tests/orders/cancel-order.spec.ts <<'TEST'
import { test, expect } from '../../fixtures/test';
import { makeOrder } from '../../fixtures/factories/order';

test.describe('orders/cancel-order', { tag: ['@regression', '@orders', '@site:app'] }, () => {
  let orderId = '';

  test.beforeEach(async ({ request }, testInfo) => {
    const seeded = await request.post('/api/test/seed', {
      data: { tag: `w${testInfo.parallelIndex}`, order: makeOrder({ units: 2, unit_price: 42 }) },
    });
    orderId = (await seeded.json()).id;
  });

  test.afterEach(async ({ request }, testInfo) => {
    await request.delete(`/api/test/orders?tag=w${testInfo.parallelIndex}`);
  });

  test('customer cancels an unshipped order', async ({ orderPage }) => {
    await orderPage.signIn('qa-orders@example.com', process.env.QA_ORDERS_PASSWORD!);
    await orderPage.open(orderId);
    await orderPage.cancelButton.click();
    // oracle: text_visible
    await expect(orderPage.status).toHaveText('Order cancelled');
    // oracle: element_state (hidden)
    await expect(orderPage.cancelButton).toBeHidden();
    // oracle: element_state (visible)
    await expect(orderPage.reorderButton).toBeVisible();
    // oracle: count_equals
    await expect(orderPage.lines).toHaveCount(1);
    // bugs/2026-11-03-refund-shows-zero.md
    const refund = await orderPage.refund.innerText();
    test.fail(refund === 'Refund: $0.00', 'bugs/2026-11-03-refund-shows-zero.md: the refund line shows zero');
    // oracle: text_visible
    await expect(orderPage.refund).toHaveText('Refund: $84.00');
  });

  // mr: reloading the page does not change a cancelled order
  test('a cancelled order is unchanged after a reload', { tag: ['@metamorphic'] }, async ({ page, orderPage }) => {
    await orderPage.signIn('qa-orders@example.com', process.env.QA_ORDERS_PASSWORD!);
    await orderPage.open(orderId);
    await orderPage.cancelButton.click();
    await expect(orderPage.status).toHaveText('Order cancelled');
    await page.reload();
    await expect(orderPage.status).toHaveText('Order cancelled');
    await expect(orderPage.lines).toHaveCount(1);
  });
});
TEST

cat > page-objects/orders/order.page.ts <<'POM'
import type { Locator, Page } from '../../fixtures/test';

export class OrderPage {
  readonly status: Locator;
  readonly cancelButton: Locator;
  readonly reorderButton: Locator;
  readonly lines: Locator;
  readonly refund: Locator;

  constructor(private readonly page: Page) {
    this.status = page.getByRole('status');
    this.cancelButton = page.getByRole('button', { name: 'Cancel order' });
    this.reorderButton = page.getByRole('button', { name: 'Reorder' });
    this.lines = page.getByTestId('order-line');
    this.refund = page.getByTestId('refund-total');
  }

  async signIn(email: string, password: string) {
    await this.page.goto('/login');
    await this.page.getByLabel('Email').fill(email);
    await this.page.getByLabel('Password').fill(password);
    await this.page.getByRole('button', { name: 'Sign in' }).click();
    await this.page.waitForURL('**/account');
  }

  async open(orderId: string) {
    await this.page.goto(`/orders/${orderId}`);
  }
}
POM

cat > fixtures/test.ts <<'BARREL'
import { expect } from '@playwright/test';
import { test as base } from '../scripts/prod-guard-fixture';
import { OrderPage } from '../page-objects/orders/order.page';

export type { Page, Locator, TestInfo } from '@playwright/test';

export const test = base.extend<{ orderPage: OrderPage }>({
  orderPage: async ({ page }, use) => { await use(new OrderPage(page)); },
});

export { expect };
BARREL

cat > fixtures/schemas/order.ts <<'SCHEMA'
import { z } from 'zod';

// Fields from GET /api/orders/:id on the test site.
export const OrderSchema = z.object({
  sku: z.string().min(3),
  units: z.number().int().min(1).max(9),
  unit_price: z.number().min(1),
  currency: z.literal('USD'),
});
export type Order = z.infer<typeof OrderSchema>;
SCHEMA
cat > fixtures/factories/order.ts <<'FACTORY'
import { createFixture } from 'zod-fixture';
import { OrderSchema, type Order } from '../schemas/order';

export const makeOrder = (overrides: Partial<Order> = {}): Order => ({
  ...createFixture(OrderSchema),
  ...overrides,
});
FACTORY

cat > bugs/2026-11-03-refund-shows-zero.md <<'BUG'
# Refund line shows zero after cancelling

## Status
open — reported 2026-11-03

## Summary
After cancelling an order the refund line reads `Refund: $0.00`.

## Repro
1. Sign in and open an unshipped order.
2. Cancel it.

## Expected
The refund line shows the order total.

## Actual
The refund line shows `Refund: $0.00`. Every other part of the page is right.

## Evidence
trace not retained — reported by hand
BUG

cat > specs/_context/app/orders/cancel-order.cases.md <<'CASES'
# cases: orders/cancel-order   (kind: feature)

> HUMAN APPROVAL — recorded by /qa-warden:approve 2026-12-01
> Scope: R1.a, R1.b  · Deferred: R2.a — needs a shipped-order seed that does not exist yet

Rule: an unshipped order can be cancelled for a full refund
  ☑ R1.a [Function/happy]   customer cancels an unshipped order   → oracle: text_visible + element_state + count_equals  risk: high  @regression
  ☑ R1.b [Operations]       a reload keeps the cancelled state    → oracle: text_visible + count_equals  risk: med  @regression

Rule: only the owner of an unshipped order can cancel it
  ⏸ R2.a [Operations/abuse] a customer cannot cancel another customer's order  → oracle: network_response_status + no_order_created  risk: high  @regression
CASES

cat > specs/auth/idle-timeout.md <<'SPEC'
# Sign-in — an idle session expires in the browser

The page signs the user out after 30 idle minutes. The timer runs in the browser, so the test moves
the browser clock. The user lands on the login page with the expiry reason and no token.

```yaml
name: idle session expires after 30 minutes
tags: [regression, auth]
site: app
data:
  user: { email: "qa-idle@example.com", password_env: "QA_IDLE_PASSWORD" }
steps:
  - clock: { install_at: "2026-03-02T09:00:00Z" }
  - "Navigate to {{base_url}}/login and sign in as data.user"
  - clock: { advance_idle: "31:00" }
oracle:
  url_matches: "/login\\?reason=expired$"
  storage_state: { localStorage: { session_token: "<null>" } }
mr: ["reloading after the expiry leaves the user signed out"]
```
SPEC

cat > tests/auth/idle-timeout.spec.ts <<'TEST'
import { test, expect, type Page } from '../../fixtures/test';

const IDLE_PASSWORD = process.env.QA_IDLE_PASSWORD;

async function signIn(page: Page) {
  await page.goto('/login');
  await page.getByLabel('Email').fill('qa-idle@example.com');
  await page.getByLabel('Password').fill(IDLE_PASSWORD!);
  await page.getByRole('button', { name: 'Sign in' }).click();
  await expect(page.getByRole('heading', { name: 'Your account' })).toBeVisible();
}

test.describe('auth/idle-timeout', { tag: ['@regression', '@auth', '@site:app'] }, () => {
  test.skip(!IDLE_PASSWORD, 'QA_IDLE_PASSWORD not set — the idle account is not configured');

  test('idle session expires after 30 minutes', async ({ page }) => {
    await page.clock.install({ time: new Date('2026-03-02T09:00:00Z') });
    await signIn(page);
    await page.clock.fastForward('31:00');
    // oracle: url_matches
    await expect(page).toHaveURL(/\/login\?reason=expired$/);
    // oracle: storage_state
    expect(await page.evaluate(() => localStorage.getItem('session_token'))).toBeFalsy();
  });

  // mr: reloading after the expiry leaves the user signed out
  test('an expired session stays expired after a reload', { tag: ['@metamorphic'] }, async ({ page }) => {
    await page.clock.install({ time: new Date('2026-03-02T09:00:00Z') });
    await signIn(page);
    await page.clock.fastForward('31:00');
    await expect(page).toHaveURL(/\/login\?reason=expired$/);
    await page.reload();
    await expect(page.getByRole('button', { name: 'Sign in' })).toBeVisible();
    expect(await page.evaluate(() => localStorage.getItem('session_token'))).toBeFalsy();
  });
});
TEST
