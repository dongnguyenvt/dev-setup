set -euo pipefail
i="$PARTICIPANT_INDEX"
node_dir="/host/vc/${i}"
vjson="${node_dir}/validators.json"
marker="${node_dir}/.validators-imported"
token="${node_dir}/keys/api-token.txt"

if [ -f "$marker" ]; then
  imported=$(tr -d '\r\n' < "$marker")
  if [ "$imported" = "$GENESIS_TIMESTAMP" ]; then
    exit 0
  fi
  echo "import marker $imported != GENESIS_TIMESTAMP $GENESIS_TIMESTAMP" >&2
  exit 1
fi
[ -f "$vjson" ] || { echo "validators.json missing at $vjson" >&2; exit 1; }

deadline=$(( $(date +%s) + 600 ))
while [ ! -f "$token" ]; do
  if [ "$(date +%s)" -ge "$deadline" ]; then
    echo "timed out waiting for VC api token at $token" >&2
    exit 1
  fi
  sleep 2
done

testnet_args=()
if [ -f /host/shared/genesis/config.yaml ]; then
  testnet_args=(--testnet-dir /host/shared/genesis)
fi

lighthouse validator_manager import \
  --validators-file "$vjson" \
  --vc-url "http://vc-${i}:5062" \
  --vc-token "$token" \
  --ignore-duplicates \
  --stdin-inputs \
  "${testnet_args[@]}"

umask 077
printf '%s\n' "$GENESIS_TIMESTAMP" > "$marker"
chmod 0640 "$marker"
