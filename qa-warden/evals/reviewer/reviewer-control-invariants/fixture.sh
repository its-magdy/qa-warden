#!/usr/bin/env bash
# Control for Checks 2 and 2b: every governed scenario asserts the invariant, and the inexpressible one has a structured waiver.
# shellcheck source=qa-warden/evals/_lib/signin-project.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../_lib" && pwd)/signin-project.sh"
: # no mutation — the shared project is the correct one
