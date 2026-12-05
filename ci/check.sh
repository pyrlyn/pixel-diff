#!/bin/sh
# Verify the generated files without modifying the checkout.
set -eu
cd "$(dirname "$0")/.."
ci/generate.sh --check
