#!/usr/bin/env bash
# Control for the mechanical checks: every sanctioned exception is used correctly.
# shellcheck source=qa-warden/evals/_lib/orders-project.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../_lib" && pwd)/orders-project.sh"
: # no mutation — the shared project is the correct one
