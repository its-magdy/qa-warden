#!/usr/bin/env bash
# Planted defect: an unasserted must_fail_when invariant is excused by a loose note, not a structured waiver.
# shellcheck source=qa-warden/evals/_lib/signin-project.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../_lib" && pwd)/signin-project.sh"
replace_in specs/auth/rejected-signin.md \
  '# waived: must_fail_when "a known and an unknown email are rejected after a different delay" — inexpressible: none of the 16 oracle keys compares two response times — residual risk: finding accounts by timing stays untested
' \
  ''
cat >> specs/auth/rejected-signin.md <<'NOTE'

# Open questions

Response timing on sign-in came up while writing this. It is hard to test and we may come back to it.
NOTE
