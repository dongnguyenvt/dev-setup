set -euo pipefail
MIN_VALIDATORS_PER_NODE=16
if [ -f /host/shared/READY ]; then
  ready=$(tr -d '\r\n' < /host/shared/READY)
  if [ "$ready" != "$GENESIS_TIMESTAMP" ]; then
    echo "READY $ready != GENESIS_TIMESTAMP $GENESIS_TIMESTAMP" >&2
    exit 1
  fi
  test -f /host/shared/genesis/genesis.json
  test -f /host/shared/genesis/genesis.ssz
  test -f /host/shared/genesis/config.yaml
  if [ ! -f /host/shared/genesis/validators-bls-pubkeys.txt ]; then
    echo "genesis predates validators-bls-pubkeys.txt: wipe host data and re-seed" >&2
    exit 1
  fi
  mkdir -p /work/genesis
  cp -a /host/shared/genesis/. /work/genesis/
  exit 0
fi
if [ -d /host/shared/genesis ] && [ -n "$(ls -A /host/shared/genesis 2>/dev/null)" ]; then
  echo "genesis exists without READY" >&2
  exit 1
fi
MNEMONIC=$(tr -d '\r\n' < /secret/mnemonic)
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
umask 077
mkdir -p /work/genesis /config
cat > /config/values.env <<EOF
export PRESET_BASE="mainnet"
export CHAIN_ID="${CHAIN_ID}"
export DEPOSIT_CONTRACT_ADDRESS="0x00000000219ab540356cBB839Cbe05303d7705Fa"
export EL_AND_CL_MNEMONIC="${MNEMONIC}"
export CL_EXEC_BLOCK="0"
export SLOT_DURATION_IN_SECONDS=${SLOT_DURATION_SECONDS}
export SLOT_DURATION_MS=${SLOT_DURATION_SECONDS}000
export DEPOSIT_CONTRACT_BLOCK="0x0000000000000000000000000000000000000000000000000000000000000000"
export NUMBER_OF_VALIDATORS=$((NUM_PARTICIPANTS * VALIDATORS_PER_NODE))
export GENESIS_FORK_VERSION="0x10000038"
export ALTAIR_FORK_VERSION="0x20000038"
export ALTAIR_FORK_EPOCH="0"
export BELLATRIX_FORK_VERSION="0x30000038"
export BELLATRIX_FORK_EPOCH="0"
export CAPELLA_FORK_VERSION="0x40000038"
export CAPELLA_FORK_EPOCH="0"
export DENEB_FORK_VERSION="0x50000038"
export DENEB_FORK_EPOCH="0"
export ELECTRA_FORK_VERSION="0x60000038"
export ELECTRA_FORK_EPOCH="0"
export FULU_FORK_VERSION="0x70000038"
export FULU_FORK_EPOCH="18446744073709551615"
export GLOAS_FORK_VERSION="0x80000038"
export GLOAS_FORK_EPOCH="18446744073709551615"
export EIP7805_FORK_VERSION="0x90000038"
export EIP7805_FORK_EPOCH="18446744073709551615"
export EIP7441_FORK_VERSION="0xa0000038"
export EIP7441_FORK_EPOCH="18446744073709551615"
export WITHDRAWAL_TYPE="0x02"
export WITHDRAWAL_ADDRESS="${SUGGESTED_FEE_RECIPIENT}"
export VALIDATOR_BALANCE="32000000000"
export GENESIS_TIMESTAMP=${GENESIS_TIMESTAMP}
export GENESIS_DELAY=${GENESIS_DELAY}
export GENESIS_GASLIMIT=${GAS_LIMIT}
export MAX_PER_EPOCH_ACTIVATION_CHURN_LIMIT=8
export CHURN_LIMIT_QUOTIENT=65536
export EJECTION_BALANCE=16000000000
export ETH1_FOLLOW_DISTANCE=2048
export SHADOW_FORK_FILE=
export MIN_VALIDATOR_WITHDRAWABILITY_DELAY=256
export SHARD_COMMITTEE_PERIOD=256
export ATTESTATION_DUE_BPS_GLOAS=2500
export AGGREGATE_DUE_BPS_GLOAS=5000
export SYNC_MESSAGE_DUE_BPS_GLOAS=2500
export CONTRIBUTION_DUE_BPS_GLOAS=5000
export PAYLOAD_ATTESTATION_DUE_BPS=7500
export VIEW_FREEZE_CUTOFF_BPS=7500
export INCLUSION_LIST_SUBMISSION_DUE_BPS=6667
export PROPOSER_INCLUSION_LIST_CUTOFF_BPS=9167
export DATA_COLUMN_SIDECAR_SUBNET_COUNT=128
export SAMPLES_PER_SLOT=8
export CUSTODY_REQUIREMENT=4
export MAX_BLOBS_PER_BLOCK_ELECTRA=9
export TARGET_BLOBS_PER_BLOCK_ELECTRA=6
export MAX_REQUEST_BLOCKS_DENEB=128
export MAX_REQUEST_BLOB_SIDECARS_ELECTRA=1152
export BASEFEE_UPDATE_FRACTION_ELECTRA=5007716
export ADDITIONAL_PRELOADED_CONTRACTS=/config/additional-contracts.json
export MAX_PAYLOAD_SIZE=10485760
export BPO_1_EPOCH="18446744073709551615"
export BPO_1_MAX_BLOBS=15
export BPO_1_TARGET_BLOBS=10
export BPO_1_BASE_FEE_UPDATE_FRACTION=8346193
export BPO_2_EPOCH="18446744073709551615"
export BPO_2_MAX_BLOBS=21
export BPO_2_TARGET_BLOBS=14
export BPO_2_BASE_FEE_UPDATE_FRACTION=11684671
export BPO_3_EPOCH="18446744073709551615"
export BPO_3_MAX_BLOBS=0
export BPO_3_TARGET_BLOBS=0
export BPO_3_BASE_FEE_UPDATE_FRACTION=0
export BPO_4_EPOCH="18446744073709551615"
export BPO_4_MAX_BLOBS=0
export BPO_4_TARGET_BLOBS=0
export BPO_4_BASE_FEE_UPDATE_FRACTION=0
export BPO_5_EPOCH="18446744073709551615"
export BPO_5_MAX_BLOBS=0
export BPO_5_TARGET_BLOBS=0
export BPO_5_BASE_FEE_UPDATE_FRACTION=0
export MIN_EPOCHS_FOR_DATA_COLUMN_SIDECARS_REQUESTS=4096
export MIN_EPOCHS_FOR_BLOCK_REQUESTS=33024
EOF
cat > /work/deposit-alloc.json <<'DEPOSIT_EOF'
__DEPOSIT_ALLOC_JSON__
DEPOSIT_EOF
cat > /work/xlink-bls-alloc.py <<'XLINK_BLS_ALLOC_PY'
__XLINK_BLS_ALLOC_PY__
XLINK_BLS_ALLOC_PY
# Deposit contract + XLINK contract with every genesis validator's BLS Link enrolled.
# Payloads come from the xlink-bls-payloads init container (/xlink-bls/payloads).
python3 -I /work/xlink-bls-alloc.py /xlink-bls/payloads "$((NUM_PARTICIPANTS * VALIDATORS_PER_NODE))" /work/deposit-alloc.json > /config/additional-contracts.json
cat > /work/xlink-bls-pubkeys.py <<'XLINK_BLS_PUBKEYS_PY'
__XLINK_BLS_PUBKEYS_PY__
XLINK_BLS_PUBKEYS_PY
cd /work
./entrypoint.sh all
mkdir -p /work/genesis
cp -a /data/metadata/. /work/genesis/
if [ -d /data/parsed ]; then
  cp -a /data/parsed /work/genesis/parsed
fi
# Genesis validator BLS pubkeys for geth --genesis-validators-pubkey (EL startup check).
python3 -I /work/xlink-bls-pubkeys.py /xlink-bls/payloads "$((NUM_PARTICIPANTS * VALIDATORS_PER_NODE))" /work/genesis/validators-bls-pubkeys.txt
test -f /work/genesis/genesis.json
test -f /work/genesis/genesis.ssz
test -f /work/genesis/config.yaml
