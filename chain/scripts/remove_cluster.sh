#!/usr/bin/env bash
set -euo pipefail

confirm() {
  local reply
  read -r -p "$1 [y/N] " reply || true
  [[ "${reply:-N}" =~ ^[Yy]$ ]]
}

kubectl -n chaintest delete job --all --ignore-not-found
kubectl -n chaintest delete deployment,statefulset,service,configmap,secret,pvc,daemonset --all --ignore-not-found
kubectl delete namespace chaintest --ignore-not-found --wait=false
if [ "${1:-}" = "--host-data" ]; then
  echo "Host data directory: /home/dongnguyen/data/pos (this machine)"
  if confirm "Delete /home/dongnguyen/data/pos on this machine?"; then
    if rm -rf /home/dongnguyen/data/pos 2>/dev/null; then
      echo "Removed /home/dongnguyen/data/pos."
    elif confirm "Permission denied. Retry with sudo rm -rf /home/dongnguyen/data/pos?"; then
      sudo rm -rf /home/dongnguyen/data/pos
      echo "Removed /home/dongnguyen/data/pos."
    else
      echo "Aborted; host data left in place."
      exit 1
    fi
  else
    echo "Aborted; host data left in place."
    exit 1
  fi
fi
