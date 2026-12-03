#!/usr/bin/env bash
# Point the bundle at this machine: the Kubernetes node name and the host data dir.
# Usage: ./scripts/localize.sh [NODE_NAME] [HOST_DATA_DIR]
#   NODE_NAME      default: the single Ready node reported by kubectl
#   HOST_DATA_DIR  default: $HOME/data/pos
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

node="${1:-$(kubectl get nodes -o jsonpath='{.items[?(@.status.conditions[-1].type=="Ready")].metadata.name}')}"
data="${2:-$HOME/data/pos}"
[ -n "$node" ] && [ "$(wc -w <<<"$node")" -eq 1 ] || { echo "pass NODE_NAME: need exactly one Ready node, got: '$node'" >&2; exit 1; }

old_node=ryzen5
old_data=/home/dongnguyen/data/pos
files=$(grep -rlE "$old_node|$old_data" k8s scripts | grep -v localize.sh || true)
[ -n "$files" ] || { echo "nothing to change: bundle already localized (git checkout chain/ to reset)"; exit 0; }
for f in $files; do
  sed -i "s|$old_data|$data|g; s|\bnodeName: $old_node\b|nodeName: $node|g; s|\b$old_node\b|$node|g" "$f"
done
echo "node=$node data=$data"
