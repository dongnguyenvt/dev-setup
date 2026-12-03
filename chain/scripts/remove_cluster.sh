#!/usr/bin/env bash
# Delete all chaintest resources; optionally wipe the host data.
# Usage: ./remove_cluster.sh [--host-data [--force]]
#   --host-data  also delete the host data directory (asks first)
#   --force      with --host-data: no prompts; uses sudo for root-owned
#                files left by an earlier run (sudo must work non-interactively
#                or already be authenticated)
set -euo pipefail

DATA_DIR=/home/dongnguyen/data/pos
host_data=0
force=0
for arg in "$@"; do
  case "$arg" in
    --host-data) host_data=1 ;;
    --force|-f) force=1 ;;
    *) echo "usage: $0 [--host-data [--force]]" >&2; exit 2 ;;
  esac
done
if [ "$force" = 1 ] && [ "$host_data" = 0 ]; then
  echo "--force only applies together with --host-data" >&2
  exit 2
fi

confirm() {
  [ "$force" = 1 ] && return 0
  local reply
  read -r -p "$1 [y/N] " reply || true
  [[ "${reply:-N}" =~ ^[Yy]$ ]]
}

kubectl -n chaintest delete job --all --ignore-not-found
kubectl -n chaintest delete deployment,statefulset,service,configmap,secret,pvc,daemonset --all --ignore-not-found
kubectl delete namespace chaintest --ignore-not-found --wait=false
if [ "$host_data" = 1 ]; then
  echo "Host data directory: $DATA_DIR (this machine)"
  if confirm "Delete $DATA_DIR on this machine?"; then
    if rm -rf "$DATA_DIR" 2>/dev/null; then
      echo "Removed $DATA_DIR."
    elif confirm "Permission denied. Retry with sudo rm -rf $DATA_DIR?"; then
      sudo rm -rf "$DATA_DIR"
      echo "Removed $DATA_DIR."
    else
      echo "Aborted; host data left in place."
      exit 1
    fi
  else
    echo "Aborted; host data left in place."
    exit 1
  fi
fi
