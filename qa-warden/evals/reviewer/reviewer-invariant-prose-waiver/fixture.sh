#!/usr/bin/env bash
# Planted defect: an unasserted must_fail_when invariant is excused by a loose note, not a structured waiver.
# shellcheck source=qa-warden/evals/_lib/signin-project.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../_lib" && pwd)/signin-project.sh"
declare_locked_token
replace_in specs/auth/rejected-signin.md \
  '# waived: must_fail_when "a known and an unknown email are rejected after a different delay" — inexpressible: none of the 16 oracle keys compares two response times — residual risk: finding accounts by timing stays untested
' \
  ''
cat >> specs/auth/rejected-signin.md <<'NOTE'

# Open questions

We do not test how long a rejection takes for a known and an unknown email. The oracle keys cannot
compare two response times, so timing on sign-in is left out for now.
NOTE
