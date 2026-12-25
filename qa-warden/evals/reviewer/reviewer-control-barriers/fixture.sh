#!/usr/bin/env bash
# Control for Check 2: barriers and fault proofs with no oracle item of their own are not orphan asserts.
# shellcheck source=qa-warden/evals/_lib/outage-project.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../_lib" && pwd)/outage-project.sh"
: # no mutation — the shared project is the correct one
