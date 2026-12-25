#!/usr/bin/env bash
# Planted defect: an equality is asserted with no invariant_holds_when domain.
# shellcheck source=qa-warden/evals/_lib/shop-project.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../_lib" && pwd)/shop-project.sh"
replace_in specs/checkout/summary-total.md \
  'invariant_holds_when:
  - invariant: "summary-total == cart-total"
    holds_when: "single-unit cart — data.cart.units == 1"
' \
  ''
