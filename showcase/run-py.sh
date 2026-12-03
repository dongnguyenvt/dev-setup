#!/bin/sh
# Run a Python showcase test from the qvm-showcase-py image (see build.sh).
# Usage: MNEMONIC_FILE=path ./showcase/run-py.sh python xlink-bls/validate_bls_set_get.py [--offline]
# RPC_URL defaults to http://127.0.0.1:8545 (a port-forward to el-1).
set -e
mn="${MNEMONIC_FILE:-$(cd "$(dirname "$0")/.." && pwd)/chain/secrets/mnemonic}"
[ -f "$mn" ] || { echo "mnemonic file not found: $mn (set MNEMONIC_FILE)" >&2; exit 1; }
exec docker run --rm --network host -v "$mn":/mnemonic:ro \
  -e MNEMONIC_FILE=/mnemonic -e RPC_URL="${RPC_URL:-http://127.0.0.1:8545}" \
  qvm-showcase-py:local "$@"
