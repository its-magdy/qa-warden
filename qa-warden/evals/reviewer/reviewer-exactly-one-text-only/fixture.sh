#!/usr/bin/env bash
# Planted defect: the title promises exactly one result but only text_visible is asserted, which the unfiltered page also passes.
# shellcheck source=qa-warden/evals/_lib/shop-project.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../_lib" && pwd)/shop-project.sh"
replace_in specs/catalog/search-one.md \
  '  count_equals: { locator: "getByTestId('\''product-card'\'')", n: 1 }
' \
  ''
replace_in tests/catalog/search-one.spec.ts \
  '    // oracle: count_equals
    await expect(page.getByTestId('\''product-card'\'')).toHaveCount(1);
' \
  ''
