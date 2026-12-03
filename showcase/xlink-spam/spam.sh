#!/usr/bin/env bash
# xlink spammer: generates a fresh mnemonic, then repeatedly spawns a batch of xlink pods
# (QAN_INDEX = consecutive slots starting at 0), waits for each to log
# "xlink bls: set() confirmed in tx" (Link and BLS Link txs done), deletes the batch,
# and loops until TOTAL txs (one Link per slot) were sent.
#
# Env: NAMESPACE=chaintest BATCH=10 TOTAL=1000 TIMEOUT=300 RPC=http://el-1:8545 KEEP_SECRET=0 MNEMONIC_FILE=<reuse>
set -euo pipefail

NS="${NAMESPACE:-chaintest}"
BATCH="${BATCH:-10}"
TOTAL="${TOTAL:-1000}"
TIMEOUT="${TIMEOUT:-300}"
RPC="${RPC:-http://el-1:8545}"
MARK="xlink bls: set() confirmed in tx"
SECRET=xlink-spam-mnemonic
LABEL=app.kubernetes.io/name=xlink-spam
HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$HERE/../.." && pwd)"
K="kubectl -n $NS"

# Reuse image + chain id from the deployed xlink-1 so the spammer matches the cluster.
IMAGE="$($K get sts xlink-1 -o jsonpath='{.spec.template.spec.containers[0].image}')"
NODE="$($K get sts xlink-1 -o jsonpath='{.spec.template.spec.nodeName}')"  # image is cached on this node only
CHAIN_ID="$($K get sts xlink-1 -o jsonpath='{.spec.template.spec.containers[0].env[?(@.name=="QAN_CHAIN_ID")].value}')"

# 1. mnemonic
mf="${MNEMONIC_FILE:-$(mktemp)}"
if [[ -z "${MNEMONIC_FILE:-}" ]]; then
  python3 "$REPO/chain/scripts/mnemonic_gen.py" -o "$mf"
  echo "generated mnemonic -> $mf (chmod 600): $(cat "$mf")"
fi
$K delete secret "$SECRET" --ignore-not-found >/dev/null
$K create secret generic "$SECRET" --from-file=mnemonic="$mf" >/dev/null

cleanup_batch() { $K delete pod -l "$LABEL" --wait=true --grace-period=1 --ignore-not-found >/dev/null; }
trap 'echo "interrupted, cleaning up"; cleanup_batch' INT TERM

pod_yaml() { # $1=slot
cat <<YAML
apiVersion: v1
kind: Pod
metadata:
  name: xlink-spam-$1
  namespace: $NS
  labels: {app.kubernetes.io/name: xlink-spam, app.kubernetes.io/part-of: private-pos}
spec:
  restartPolicy: Never
  nodeName: $NODE
  automountServiceAccountToken: false
  imagePullSecrets: [{name: regcred}]
  containers:
    - name: xlink
      image: $IMAGE
      imagePullPolicy: IfNotPresent
      env:
        - {name: QAN_MNEMO, value: /run/secrets/fmnemonic}
        - {name: QAN_INDEX, value: "$1"}
        - {name: QAN_CHAIN_ID, value: "$CHAIN_ID"}
        - {name: QAN_RPC, value: "$RPC"}
        - {name: DEBUG, value: "1"}
      volumeMounts:
        - {name: fmnemonic, mountPath: /run/secrets/fmnemonic, readOnly: true, subPath: fmnemonic}
  volumes:
    - name: fmnemonic
      secret:
        secretName: $SECRET
        defaultMode: 256
        items: [{key: mnemonic, path: fmnemonic}]
YAML
}

cleanup_batch
sent=0; failed=0; next=0
while (( sent + failed < TOTAL )); do
  n=$(( TOTAL - sent - failed )); (( n > BATCH )) && n=$BATCH
  slots=($(seq "$next" $(( next + n - 1 )))); next=$(( next + n ))
  echo "== batch slots ${slots[0]}..${slots[-1]} (sent=$sent failed=$failed / $TOTAL)"
  for s in "${slots[@]}"; do pod_yaml "$s"; echo ---; done | $K apply -f - >/dev/null

  declare -A done_=()
  deadline=$(( SECONDS + TIMEOUT ))
  while (( ${#done_[@]} < n && SECONDS < deadline )); do
    for s in "${slots[@]}"; do
      [[ -n "${done_[$s]:-}" ]] && continue
      if $K logs "xlink-spam-$s" 2>/dev/null | grep -q "$MARK"; then done_[$s]=ok; continue; fi
      phase="$($K get pod "xlink-spam-$s" -o jsonpath='{.status.phase}' 2>/dev/null || true)"
      if [[ "$phase" == Failed ]]; then done_[$s]=fail; fi
    done
    sleep 2
  done
  ok=0; bad=0
  for s in "${slots[@]}"; do
    case "${done_[$s]:-timeout}" in
      ok) ok=$((ok+1));;
      *) bad=$((bad+1)); echo "!! slot $s ${done_[$s]:-timeout}; last logs:"; $K logs "xlink-spam-$s" 2>&1 | grep -v -E '^(Request|Response|$)' | tail -5;;
    esac
  done
  sent=$((sent+ok)); failed=$((failed+bad))
  echo "   batch ok=$ok bad=$bad; total sent=$sent"
  unset done_
  cleanup_batch
done
echo "done: sent=$sent failed=$failed (mnemonic at $mf, secret $SECRET in $NS)"
