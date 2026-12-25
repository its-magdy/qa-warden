#!/usr/bin/env bash
# Planted defect: an aborted request has no hit count, so a stub that never fires passes unseen.
# shellcheck source=qa-warden/evals/_lib/outage-project.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../_lib" && pwd)/outage-project.sh"
replace_in tests/checkout/payment-outage.spec.ts \
  '    let recommendationFaults = 0;
' \
  ''
replace_in tests/checkout/payment-outage.spec.ts \
  '      recommendationFaults++;
' \
  ''
replace_in tests/checkout/payment-outage.spec.ts \
  '    const recommendationsFailed = page.waitForEvent('\''requestfailed'\'');
' \
  ''
replace_in tests/checkout/payment-outage.spec.ts \
  '    await recommendationsFailed;
    expect(recommendationFaults, '\''the recommendations fault never fired'\'').toBeGreaterThan(0);
' \
  ''
