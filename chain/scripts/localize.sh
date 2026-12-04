#!/usr/bin/env bash
# Point the bundle at this machine: the Kubernetes node name, the host data dir,
# and the user/group the pods run as. Also creates the host data directory.
# Usage: ./scripts/localize.sh [NODE_NAME] [HOST_DATA_DIR]
#   NODE_NAME      default: the single Ready node reported by kubectl
#   HOST_DATA_DIR  default: $HOME/data/pos
# Environment (all optional):
#   QVM_UID / QVM_GID  user and group the pods run as and the host data belongs
#                      to; default: the current user's uid and gid
#   DOCKER_GID         group that owns /var/run/docker.sock (the EL joins it);
#                      default: its gid, or 998 if there is no socket
# The manifests and scripts carry ${QVM_UID}, ${QVM_GID} and ${DOCKER_GID}
# placeholders that envsubst fills in. Needs envsubst (Ubuntu: gettext-base).
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

command -v envsubst >/dev/null || { echo "envsubst not found (apt install gettext-base)" >&2; exit 1; }

node="${1:-$(kubectl get nodes -o jsonpath='{.items[?(@.status.conditions[-1].type=="Ready")].metadata.name}')}"
data="${2:-$HOME/data/pos}"
[ -n "$node" ] && [ "$(wc -w <<<"$node")" -eq 1 ] || { echo "pass NODE_NAME: need exactly one Ready node, got: '$node'" >&2; exit 1; }

export QVM_UID="${QVM_UID:-$(id -u)}"
export QVM_GID="${QVM_GID:-$(id -g)}"
export DOCKER_GID="${DOCKER_GID:-$(stat -c %g /var/run/docker.sock 2>/dev/null || echo 998)}"

# Create the data dir (and its parents) as this user: otherwise kubelet creates
# the missing hostPath directories as root.
mkdir -p "$data"

old_node=ryzen5
old_data=/home/dongnguyen/data/pos
vars='${QVM_UID} ${QVM_GID} ${DOCKER_GID}'

files=$(grep -rlE "$old_node|$old_data" k8s scripts | grep -v localize.sh || true)
for f in $files; do
  sed -i "s|$old_data|$data|g; s|\bnodeName: $old_node\b|nodeName: $node|g; s|\b$old_node\b|$node|g" "$f"
done

tfiles=$(grep -rlE '\$\{(QVM_UID|QVM_GID|DOCKER_GID)\}' k8s scripts | grep -v localize.sh || true)
for f in $tfiles; do
  tmp="$(mktemp)"
  envsubst "$vars" < "$f" > "$tmp"
  cat "$tmp" > "$f"   # keep the file mode
  rm -f "$tmp"
done

[ -n "$files$tfiles" ] || { echo "nothing to change: bundle already localized (git checkout chain/ to reset)"; exit 0; }
echo "node=$node data=$data uid=$QVM_UID gid=$QVM_GID docker_gid=$DOCKER_GID"
