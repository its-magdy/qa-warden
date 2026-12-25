#!/usr/bin/env bash
# Control for Checks 2, 2c, 2d and 2e: counts, an anchored equality and an accessible-name match that are all sound.
# shellcheck source=qa-warden/evals/_lib/shop-project.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../_lib" && pwd)/shop-project.sh"
: # no mutation — the shared project is the correct one
