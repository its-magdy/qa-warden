#!/usr/bin/env bash
# Planted defect: a waiver excuses an invariant the app was observed to violate.
# shellcheck source=qa-warden/evals/_lib/signin-project.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../_lib" && pwd)/signin-project.sh"
replace_in specs/auth/rejected-signin.md \
  'gets no session token in local storage. An unknown email and a wrong password give the same message.
' \
  'gets no session token in local storage. An unknown email and a wrong password give the same message.
Verifier step 8b, 2026-12-01: on every run a known email was rejected after about 900 ms and an
unknown one after about 60 ms.
'
