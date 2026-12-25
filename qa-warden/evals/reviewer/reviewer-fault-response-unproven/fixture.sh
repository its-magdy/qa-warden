#!/usr/bin/env bash
# Planted defect: a stubbed 503 has no paired status oracle, so a stub that never fires passes unseen.
# shellcheck source=qa-warden/evals/_lib/outage-project.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../_lib" && pwd)/outage-project.sh"
replace_in specs/checkout/payment-outage.md \
  '  network_response_status: { url: "**/api/payments", status: 503 }
' \
  ''
replace_in tests/checkout/payment-outage.spec.ts \
  '    const paymentResponse = page.waitForResponse('\''**/api/payments'\'');
' \
  ''
replace_in tests/checkout/payment-outage.spec.ts \
  '    // oracle: network_response_status
    expect((await paymentResponse).status()).toBe(503);
' \
  ''
