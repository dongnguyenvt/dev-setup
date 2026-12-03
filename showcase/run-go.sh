#!/bin/sh
# Run the QVM contract suites from the qvm-showcase-go image (see build.sh).
# Usage: [QVMSC_*=...] MNEMONIC_FILE=path ./showcase/run-go.sh -test.run '^TestQVMContracts$' -test.v
# QVMSC_* variables from your environment are passed into the container.
set -e
mn="${MNEMONIC_FILE:-$(cd "$(dirname "$0")/.." && pwd)/chain/secrets/mnemonic}"
[ -f "$mn" ] || { echo "mnemonic file not found: $mn (set MNEMONIC_FILE)" >&2; exit 1; }
pass=""
for v in $(env | sed -n 's/^\(QVMSC_[A-Z0-9_]*\)=.*/\1/p'); do pass="$pass -e $v"; done
# shellcheck disable=SC2086
exec docker run --rm --network host \
  -v /var/run/docker.sock:/var/run/docker.sock \
  -v "$mn":/mnemonic:ro -e QVMSC_MNEMONIC_FILE=/mnemonic $pass \
  qvm-showcase-go:local "$@"
