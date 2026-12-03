#!/bin/sh
# Run a Python showcase test in a stock python:3.12-slim container; no image build.
# eth-account is installed at start (needs internet); xlink-cli-bls is mounted
# from the xlink image.
# Usage: MNEMONIC_FILE=path ./showcase/run-py.sh python xlink-bls/validate_bls_set_get.py [--offline]
# RPC_URL defaults to http://127.0.0.1:8545 (a port-forward to el-1).
set -e
here="$(cd "$(dirname "$0")" && pwd)"
mn="${MNEMONIC_FILE:-$here/../chain/secrets/mnemonic}"
[ -f "$mn" ] || { echo "mnemonic file not found: $mn (set MNEMONIC_FILE)" >&2; exit 1; }
exec docker run --rm --network host -w /app \
  -v "$here":/app:ro -v "$mn":/mnemonic:ro \
  --mount type=image,source=img.qan.dev/qvmtest/xlink:latest,target=/xlink,image-subpath=usr/local/bin \
  -e MNEMONIC_FILE=/mnemonic -e XLINK_CLI_BLS=/xlink/xlink-cli-bls \
  -e RPC_URL="${RPC_URL:-http://127.0.0.1:8545}" \
  -e PIP_ROOT_USER_ACTION=ignore -e PIP_DISABLE_PIP_VERSION_CHECK=1 -e PYTHONDONTWRITEBYTECODE=1 \
  python:3.12-slim sh -c 'pip install -q --no-cache-dir eth-account==0.13.7 && exec "$@"' sh "$@"
