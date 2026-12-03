#!/bin/sh
# Build the showcase test images (needs the qvmctl and xlink images from the build phase).
set -e
cd "$(dirname "$0")"
docker build -t qvm-showcase-go:local -f Dockerfile.go qvm-smartcontract
docker build -t qvm-showcase-py:local -f Dockerfile.py .
