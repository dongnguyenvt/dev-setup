set -euo pipefail
MIN_VALIDATORS_PER_NODE=16
i="$PARTICIPANT_INDEX"
if [ ! -f /host/shared/READY ]; then
  echo "READY missing; genesis job on this node has not finished" >&2
  exit 1
fi
ready=$(tr -d '\r\n' < /host/shared/READY)
if [ "$ready" != "$GENESIS_TIMESTAMP" ]; then
  echo "READY $ready != GENESIS_TIMESTAMP $GENESIS_TIMESTAMP" >&2
  exit 1
fi
vc_dir="/host/vc/${i}"
host_json="${vc_dir}/validators.json"
if [ -f "$host_json" ]; then
  mkdir -p "/work/keystores/node-${i}"
  cp -a "$host_json" "/work/keystores/node-${i}/validators.json"
  exit 0
fi
if [ -d "${vc_dir}/keys" ] || [ -d "${vc_dir}/secrets" ]; then
  echo "vc/${i} has imported keys but validators.json is missing" >&2
  exit 1
fi
MNEMONIC=$(tr -d '\r\n' < /secret/mnemonic)
KEYSTORE_PASS=$(tr -d '\r\n' < /secret-keystore/password)
[ -n "$KEYSTORE_PASS" ] || { echo "keystore password is empty" >&2; exit 1; }
: "${SUGGESTED_FEE_RECIPIENT:?SUGGESTED_FEE_RECIPIENT missing from chain-env; re-run 01-seed.sh}"
[[ "$SUGGESTED_FEE_RECIPIENT" =~ ^0x[0-9a-fA-F]{40}$ ]] \
  || { echo "SUGGESTED_FEE_RECIPIENT is not a 0x-address: $SUGGESTED_FEE_RECIPIENT" >&2; exit 1; }
case "${VALIDATORS_PER_NODE:-}" in
  ''|*[!0-9]*)
    echo "VALIDATORS_PER_NODE must be a positive integer (minimum $MIN_VALIDATORS_PER_NODE)" >&2
    exit 1
    ;;
esac
if [ "$VALIDATORS_PER_NODE" -lt "$MIN_VALIDATORS_PER_NODE" ]; then
  echo "VALIDATORS_PER_NODE must be at least $MIN_VALIDATORS_PER_NODE" >&2
  exit 1
fi
min=$(( (i - 1) * VALIDATORS_PER_NODE ))
out_node="/work/keystores/node-${i}"
mnemonic_file="$(mktemp)"
lh_out="$(mktemp -d)"
cleanup() { rm -f "$mnemonic_file"; rm -rf "$lh_out"; }
trap cleanup EXIT
mkdir -p "$out_node"
printf '%s\n' "$MNEMONIC" > "$mnemonic_file"
testnet_args=()
if [ -f /host/shared/genesis/config.yaml ]; then
  testnet_args=(--testnet-dir /host/shared/genesis)
fi
printf '%s\n' "$KEYSTORE_PASS" | lighthouse validator_manager create \
  --mnemonic-path "$mnemonic_file" \
  --first-index "$min" \
  --count "$VALIDATORS_PER_NODE" \
  --output-path "$lh_out" \
  --eth1-withdrawal-address "$SUGGESTED_FEE_RECIPIENT" \
  --specify-voting-keystore-password \
  --stdin-inputs \
  "${testnet_args[@]}"
[ -f "$lh_out/validators.json" ] || { echo "lighthouse did not write validators.json" >&2; exit 1; }
rm -f "$lh_out/deposits.json"
cp -a "$lh_out/validators.json" "$out_node/validators.json"
chmod 0640 "$out_node/validators.json"
