#!/bin/sh
# Build the showcase test image (needs the qvmctl image from the build phase).
set -e
cd "$(dirname "$0")"
docker build -t qvm-showcase-go:local -f Dockerfile.go qvm-smartcontract
