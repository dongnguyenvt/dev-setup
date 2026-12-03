#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

kubectl -n chaintest get configmap chain-env >/dev/null
kubectl -n chaintest get configmap el-peers >/dev/null
kubectl -n chaintest get secret mnemonic >/dev/null
kubectl -n chaintest get secret regcred >/dev/null
kubectl -n chaintest get secret nodekeys >/dev/null
kubectl -n chaintest get secret jwt >/dev/null
kubectl -n chaintest get secret keystore-pass >/dev/null
test -n "$(kubectl -n chaintest get secret nodekeys -o jsonpath='{.data.node-1}')"
test -n "$(kubectl -n chaintest get configmap el-peers -o jsonpath='{.data.ENODE_1}')"
test -n "$(kubectl -n chaintest get secret nodekeys -o jsonpath='{.data.node-2}')"
test -n "$(kubectl -n chaintest get configmap el-peers -o jsonpath='{.data.ENODE_2}')"
test -n "$(kubectl -n chaintest get secret nodekeys -o jsonpath='{.data.node-3}')"
test -n "$(kubectl -n chaintest get configmap el-peers -o jsonpath='{.data.ENODE_3}')"
test -n "$(kubectl -n chaintest get secret nodekeys -o jsonpath='{.data.node-4}')"
test -n "$(kubectl -n chaintest get configmap el-peers -o jsonpath='{.data.ENODE_4}')"
test -n "$(kubectl -n chaintest get secret nodekeys -o jsonpath='{.data.node-5}')"
test -n "$(kubectl -n chaintest get configmap el-peers -o jsonpath='{.data.ENODE_5}')"
test -n "$(kubectl -n chaintest get secret nodekeys -o jsonpath='{.data.node-6}')"
test -n "$(kubectl -n chaintest get configmap el-peers -o jsonpath='{.data.ENODE_6}')"
test -n "$(kubectl -n chaintest get secret nodekeys -o jsonpath='{.data.node-7}')"
test -n "$(kubectl -n chaintest get configmap el-peers -o jsonpath='{.data.ENODE_7}')"
test -n "$(kubectl -n chaintest get secret jwt -o jsonpath='{.data.jwtsecret}')"

kubectl -n chaintest delete job genesis-1 --ignore-not-found=true --wait=true
kubectl apply -f k8s/jobs/genesis-1.yaml
kubectl -n chaintest wait --for=condition=complete job/genesis-1 --timeout=1800s

# vc-keys Jobs: delete and apply, then wait for all in parallel
for i in $(seq 1 7); do
  kubectl -n chaintest delete job "vc-keys-$i" --ignore-not-found=true --wait=true
  kubectl apply -f "k8s/jobs/vc-keys-$i.yaml"
done
vc_keys_wait_pids=()
for i in $(seq 1 7); do
  kubectl -n chaintest wait --for=condition=complete "job/vc-keys-$i" --timeout=600s &
  vc_keys_wait_pids+=($!)
done
vc_keys_wait_fail=0
for pid in "${vc_keys_wait_pids[@]}"; do
  if ! wait "$pid"; then
    vc_keys_wait_fail=1
  fi
done
[ "$vc_keys_wait_fail" -eq 0 ]

kubectl apply -f k8s/qvm/valkey-secret.yaml
kubectl apply -f k8s/qvm/valkey-service.yaml
kubectl apply -f k8s/qvm/valkey-statefulset.yaml

kubectl apply -f k8s/chain/el-1-service.yaml
kubectl apply -f k8s/chain/el-1-statefulset.yaml
kubectl apply -f k8s/chain/cl-1-service.yaml
kubectl apply -f k8s/chain/cl-1-statefulset.yaml
kubectl apply -f k8s/chain/vc-1-service.yaml
kubectl apply -f k8s/chain/vc-1-statefulset.yaml
sleep 3
kubectl apply -f k8s/chain/el-2-service.yaml
kubectl apply -f k8s/chain/el-2-statefulset.yaml
kubectl apply -f k8s/chain/cl-2-service.yaml
kubectl apply -f k8s/chain/cl-2-statefulset.yaml
kubectl apply -f k8s/chain/vc-2-service.yaml
kubectl apply -f k8s/chain/vc-2-statefulset.yaml
sleep 3
kubectl apply -f k8s/chain/el-3-service.yaml
kubectl apply -f k8s/chain/el-3-statefulset.yaml
kubectl apply -f k8s/chain/cl-3-service.yaml
kubectl apply -f k8s/chain/cl-3-statefulset.yaml
kubectl apply -f k8s/chain/vc-3-service.yaml
kubectl apply -f k8s/chain/vc-3-statefulset.yaml
sleep 3
kubectl apply -f k8s/chain/el-4-service.yaml
kubectl apply -f k8s/chain/el-4-statefulset.yaml
kubectl apply -f k8s/chain/cl-4-service.yaml
kubectl apply -f k8s/chain/cl-4-statefulset.yaml
kubectl apply -f k8s/chain/vc-4-service.yaml
kubectl apply -f k8s/chain/vc-4-statefulset.yaml
sleep 3
kubectl apply -f k8s/chain/el-5-service.yaml
kubectl apply -f k8s/chain/el-5-statefulset.yaml
kubectl apply -f k8s/chain/cl-5-service.yaml
kubectl apply -f k8s/chain/cl-5-statefulset.yaml
kubectl apply -f k8s/chain/vc-5-service.yaml
kubectl apply -f k8s/chain/vc-5-statefulset.yaml
sleep 3
kubectl apply -f k8s/chain/el-6-service.yaml
kubectl apply -f k8s/chain/el-6-statefulset.yaml
kubectl apply -f k8s/chain/cl-6-service.yaml
kubectl apply -f k8s/chain/cl-6-statefulset.yaml
kubectl apply -f k8s/chain/vc-6-service.yaml
kubectl apply -f k8s/chain/vc-6-statefulset.yaml
sleep 3
kubectl apply -f k8s/chain/el-7-service.yaml
kubectl apply -f k8s/chain/el-7-statefulset.yaml
kubectl apply -f k8s/chain/cl-7-service.yaml
kubectl apply -f k8s/chain/cl-7-statefulset.yaml
kubectl apply -f k8s/chain/vc-7-service.yaml
kubectl apply -f k8s/chain/vc-7-statefulset.yaml
sleep 3

# Wait for VCs, then import validators.json into each live VC
for i in $(seq 1 7); do
  kubectl -n chaintest rollout status statefulset/vc-$i --timeout=600s
done

# vc-import Jobs: delete and apply, then wait for all in parallel
for i in $(seq 1 7); do
  kubectl -n chaintest delete job "vc-import-$i" --ignore-not-found=true --wait=true
  kubectl apply -f "k8s/jobs/vc-import-$i.yaml"
done
vc_import_wait_pids=()
for i in $(seq 1 7); do
  kubectl -n chaintest wait --for=condition=complete "job/vc-import-$i" --timeout=900s &
  vc_import_wait_pids+=($!)
done
vc_import_wait_fail=0
for pid in "${vc_import_wait_pids[@]}"; do
  if ! wait "$pid"; then
    vc_import_wait_fail=1
  fi
done
[ "$vc_import_wait_fail" -eq 0 ]
kubectl apply -f k8s/qvm/qvmm-service.yaml
kubectl apply -f k8s/qvm/qvmm-daemonset.yaml
sleep 20

kubectl apply -f k8s/explorers/dora-configmap.yaml
kubectl apply -f k8s/explorers/dora-service.yaml
kubectl apply -f k8s/explorers/dora-deployment.yaml
kubectl -n chaintest rollout status deployment/dora --timeout=300s

kubectl apply -f k8s/chain/xlink-1-statefulset.yaml
kubectl apply -f k8s/chain/xlink-2-statefulset.yaml
kubectl apply -f k8s/chain/xlink-3-statefulset.yaml
kubectl apply -f k8s/chain/xlink-4-statefulset.yaml
kubectl apply -f k8s/chain/xlink-5-statefulset.yaml
kubectl apply -f k8s/chain/xlink-6-statefulset.yaml
kubectl apply -f k8s/chain/xlink-7-statefulset.yaml
kubectl apply -f k8s/chain/xlink-1000-statefulset.yaml
kubectl apply -f k8s/chain/xlink-1001-statefulset.yaml
kubectl apply -f k8s/chain/xlink-1002-statefulset.yaml
kubectl apply -f k8s/chain/xlink-1003-statefulset.yaml
kubectl apply -f k8s/chain/xlink-1004-statefulset.yaml

kubectl apply -f k8s/apps/send-fund.yaml
kubectl apply -f k8s/apps/xlink-contract-eoa.yaml

# Validator enrollment check: every beacon validator must be BLS-enrolled in XLINK.
kubectl -n chaintest delete job validator-enrollment-check --ignore-not-found=true --wait=true
kubectl apply -f k8s/jobs/validator-enrollment-check.yaml
if ! kubectl -n chaintest wait --for=condition=complete job/validator-enrollment-check --timeout=1200s; then
  kubectl -n chaintest logs job/validator-enrollment-check || true
  echo "02-apply.sh: validator enrollment check FAILED (see logs above)" >&2
  exit 1
fi

echo "02-apply.sh: chain, explorers, xlink signers, and send-fund applied."