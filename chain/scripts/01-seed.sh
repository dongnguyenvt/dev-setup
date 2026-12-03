#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

NAMESPACE="chaintest"
CHAIN_ID="1121"
SLOT_DURATION_SECONDS="6"
VALIDATORS_PER_NODE="16"
NUM_PARTICIPANTS="7"
SUGGESTED_FEE_RECIPIENT="0xeFcCD032b1e7FD0379337034abb59d98C84beb8d"
GAS_LIMIT="60000000"
HOST_DATA_DIR="/home/dongnguyen/data/pos"
GENESIS_OFFSET_SECONDS="${GENESIS_OFFSET_SECONDS:-60}"
# Xlink contract address, derived in code as
# common.BytesToAddress(crypto.Keccak256([]byte("QAN_BUILTIN" + "XLINK"))).
XLINK_CONTRACT_ADDR="0x1df4c5f54b2ca7d63a7baf051aae24a4460cd74f"

JWT_DEFAULT="$REPO_ROOT/secrets/jwt"
KEYSTORE_PASS_DEFAULT="$REPO_ROOT/secrets/keystore-pass"
MNEMONIC_DEFAULT="$REPO_ROOT/secrets/mnemonic"

generate_mnemonic_file() {
  local out="$1"
  setup_venv
  mkdir -p "$(dirname "$out")"
  "$VENV_DIR/bin/python" "$SCRIPT_DIR/mnemonic_gen.py" -o "$out" --words 24 \
    || die "failed to generate mnemonic with mnemonic_gen.py"
}

warn_unless_24_words() {
  local path="$1" words
  words="$(sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' "$path" | wc -w | tr -d ' ')"
  if [ "$words" != 24 ]; then
    echo "WARNING: mnemonic has $words words; xlink /daemon requires 24 words (seed generates 24 by default)." >&2
  fi
}

is_tty() { [ -t 0 ]; }

die() { echo "01-seed.sh: $*" >&2; exit 1; }

prompt_yn() {
  local prompt="$1" default="$2" reply
  if [ "$default" = y ]; then
    read -r -p "$prompt [Y/n] " reply || true
    reply="${reply:-Y}"
    [[ "$reply" =~ ^[Yy] ]]
  else
    read -r -p "$prompt [y/N] " reply || true
    reply="${reply:-N}"
    [[ "$reply" =~ ^[Yy] ]]
  fi
}

kubectl_ns() { kubectl -n "$NAMESPACE" "$@"; }

secret_exists() {
  kubectl get secret "$1" -n "$NAMESPACE" >/dev/null 2>&1
}

configmap_exists() {
  kubectl get configmap "$1" -n "$NAMESPACE" >/dev/null 2>&1
}

validate_mnemonic_file() {
  local path="$1" words line
  [ -f "$path" ] || die "mnemonic file not found: $path"
  [ -s "$path" ] || die "mnemonic file is empty: $path"
  line="$(tr -d '\r' < "$path" | sed -e '/^[[:space:]]*$/d' | wc -l | tr -d ' ')"
  [ "$line" = 1 ] || die "mnemonic file must be a single line: $path"
  words="$(sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' "$path" | wc -w | tr -d ' ')"
  case "$words" in
    12|15|18|21|24) ;;
    *) die "mnemonic must be 12, 15, 18, 21, or 24 words (got $words): $path" ;;
  esac
}

read_mnemonic_trimmed() {
  local path="$1"
  sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' "$path" | tr -d '\n\r'
}

jwt_file_valid() {
  local path="$1"
  [ -f "$path" ] && grep -qE '^0x[0-9a-f]{64}$' "$path"
}

jwt_secret_bytes() {
  kubectl_ns get secret jwt -o "jsonpath={.data.jwtsecret}" 2>/dev/null | base64 -d 2>/dev/null || true
}

jwt_secret_matches_file() {
  local path="$1" tmp
  [ -f "$path" ] || return 1
  tmp="$(mktemp)"
  jwt_secret_bytes > "$tmp"
  cmp -s "$path" "$tmp"
  local rc=$?
  rm -f "$tmp"
  return "$rc"
}

regcred_server_present() {
  kubectl_ns get secret regcred -o "jsonpath={.data.\.dockerconfigjson}" 2>/dev/null \
    | base64 -d 2>/dev/null \
    | sed -n 's/.*"\([^"]*\)":\s*{.*/\1/p' \
    | head -1
}

keystore_pass_valid() {
  local path="$1" lines
  [ -f "$path" ] || return 1
  [ -s "$path" ] || return 1
  lines="$(tr -d '\r' < "$path" | sed -e '/^[[:space:]]*$/d' | wc -l | tr -d ' ')"
  [ "$lines" = 1 ]
}

keystore_secret_bytes() {
  kubectl_ns get secret keystore-pass -o "jsonpath={.data.password}" 2>/dev/null | base64 -d 2>/dev/null || true
}

keystore_secret_matches_file() {
  local path="$1" tmp
  [ -f "$path" ] || return 1
  tmp="$(mktemp)"
  keystore_secret_bytes > "$tmp"
  cmp -s "$path" "$tmp"
  local rc=$?
  rm -f "$tmp"
  return "$rc"
}

read_keystore_typed() {
  local typed
  read -r -s -p "Keystore password (empty = random): " typed || true
  echo >&2
  printf '%s' "$typed"
}

create_keystore_pass_file() {
  local pass_file="$1" pass
  if [ -n "${KEYSTORE_TYPED:-}" ]; then
    pass="$KEYSTORE_TYPED"
  else
    pass="$(openssl rand -hex 16)"
  fi
  mkdir -p "$(dirname "$pass_file")"
  ( umask 077; printf '%s\n' "$pass" > "$pass_file" )
  chmod 600 "$pass_file"
}

apply_keystore_pass_secret() {
  local pass_file="$1"
  if secret_exists keystore-pass; then
    local key_present
    key_present="$(kubectl_ns get secret keystore-pass -o "jsonpath={.data.password}" 2>/dev/null || true)"
    if [ -z "$key_present" ]; then
      die "Secret keystore-pass exists but key password is missing or empty; delete the Secret before re-seeding"
    fi
    if [ ! -f "$pass_file" ]; then
      return 0
    fi
    keystore_pass_valid "$pass_file" || die "keystore password file invalid: $pass_file"
    if keystore_secret_matches_file "$pass_file"; then
      return 0
    fi
    if is_tty; then
      echo "Secret keystore-pass differs from $pass_file."
      echo "Existing keystores keep the old password; wipe host keystores before the next apply to take effect."
      if prompt_yn "Replace Secret keystore-pass from the file?" n; then
        kubectl_ns delete secret keystore-pass --ignore-not-found
      else
        die "keystore-pass Secret differs from file; aborted"
      fi
    else
      die "keystore-pass Secret differs from file (non-interactive)"
    fi
  fi
  keystore_pass_valid "$pass_file" || die "keystore password file missing or invalid: $pass_file"
  kubectl create secret generic keystore-pass \
    --namespace "$NAMESPACE" \
    --from-file=password="$pass_file" \
    --dry-run=client -o yaml | kubectl apply -f -
}

nodekeys_complete() {
  local i
  for i in $(seq 1 "$NUM_PARTICIPANTS"); do
    if ! kubectl_ns get secret nodekeys -o "jsonpath={.data.node-${i}}" 2>/dev/null | grep -q .; then
      return 1
    fi
    if ! kubectl_ns get configmap el-peers -o "jsonpath={.data.ENODE_${i}}" 2>/dev/null | grep -q .; then
      return 1
    fi
  done
  return 0
}

apply_namespace() {
  kubectl create namespace "$NAMESPACE" --dry-run=client -o yaml | kubectl apply -f -
}

apply_mnemonic_secret() {
  local path="$1"
  validate_mnemonic_file "$path"
  local phrase
  phrase="$(read_mnemonic_trimmed "$path")"
  kubectl create secret generic mnemonic \
    --namespace "$NAMESPACE" \
    --from-literal=mnemonic="$phrase" \
    --dry-run=client -o yaml | kubectl apply -f -
}

apply_regcred() {
  local server="$1" user="$2" pass="$3" email="${4:-unused@example.invalid}"
  [ -n "$pass" ] || die "REGISTRY_PASSWORD is required"
  kubectl create secret docker-registry regcred \
    --namespace "$NAMESPACE" \
    --docker-server="$server" \
    --docker-username="$user" \
    --docker-password="$pass" \
    --docker-email="$email" \
    --dry-run=client -o yaml | kubectl apply -f -
}

chain_env_literal_keys() {
  cat <<EOF
GENESIS_DELAY=0
CHAIN_ID=$CHAIN_ID
SLOT_DURATION_SECONDS=$SLOT_DURATION_SECONDS
VALIDATORS_PER_NODE=$VALIDATORS_PER_NODE
NUM_PARTICIPANTS=$NUM_PARTICIPANTS
SUGGESTED_FEE_RECIPIENT=$SUGGESTED_FEE_RECIPIENT
GAS_LIMIT=$GAS_LIMIT
HOST_DATA_DIR=$HOST_DATA_DIR
QAN_GENESIS_CONFIG=/shared/genesis/genesis.json
QAN_JWT_SECRET_PATH=/shared/jwt/jwtsecret
QAN_DATADIR=/data/private/db
QAN_SIGNER_KEYFILE_NODE=/data/private/nodekey
QAN_RPC_LISTEN_ADDR=0.0.0.0:8545
QAN_RPC_LISTEN_HOSTNAME=*
QAN_WS_RPC_ENABLE=true
QAN_ALLOW_INSECURE_UNLOCK=true
QAN_NAT_EXTIP=true
QAN_LOGLEVEL=debug
QAN_QVM_MGR_ENDPOINT=qvmm:50006
GETH_HTTP_API=eth,net,web3,qan,engine,debug,txpool
GETH_WS_API=eth,net,web3,qan,engine,debug,txpool
GETH_BOOTNODES=,
GETH_SYNCMODE=full
GETH_GCMODE=archive
GETH_MINER_RECOMMIT=2s
GETH_GENESIS_VALIDATORS_PUBKEY=/shared/genesis/validators-bls-pubkeys.txt
EOF
}

apply_chain_env() {
  local genesis_ts="$1"
  local tmp
  tmp="$(mktemp)"
  {
    echo "GENESIS_TIMESTAMP=$genesis_ts"
    chain_env_literal_keys
  } > "$tmp"
  kubectl create configmap chain-env \
    --namespace "$NAMESPACE" \
    --from-env-file="$tmp" \
    --dry-run=client -o yaml | kubectl apply -f -
  rm -f "$tmp"
}

existing_genesis_timestamp() {
  kubectl_ns get configmap chain-env -o "jsonpath={.data.GENESIS_TIMESTAMP}" 2>/dev/null || true
}

compute_new_genesis_timestamp() {
  echo $(( $(date +%s) + GENESIS_OFFSET_SECONDS ))
}

VENV_DIR="$REPO_ROOT/.venv"

setup_venv() {
  if [ ! -x "$VENV_DIR/bin/python" ]; then
    python3 -m venv "$VENV_DIR" 2>/dev/null \
      || die "failed to create venv (missing python3-venv? apt install python3-venv)"
  fi
  "$VENV_DIR/bin/pip" install -q -r "$SCRIPT_DIR/requirements.txt" \
    || die "pip install -r $SCRIPT_DIR/requirements.txt failed"
}

run_nodekey_py() {
  local mnemonic_file="$1"
  setup_venv
  if [ -n "$mnemonic_file" ]; then
    "$VENV_DIR/bin/python" "$SCRIPT_DIR/nodekey.py" \
      --namespace "$NAMESPACE" \
      --participants "$NUM_PARTICIPANTS" \
      --mnemonic-file "$mnemonic_file"
  else
    "$VENV_DIR/bin/python" "$SCRIPT_DIR/nodekey.py" \
      --namespace "$NAMESPACE" \
      --participants "$NUM_PARTICIPANTS" \
      --mnemonic-from-secret
  fi
}

apply_jwt_secret() {
  local jwt_file="$1"
  jwt_file_valid "$jwt_file" || die "JWT file invalid: $jwt_file"
  if secret_exists jwt; then
    local key_present
    key_present="$(kubectl_ns get secret jwt -o "jsonpath={.data.jwtsecret}" 2>/dev/null || true)"
    if [ -z "$key_present" ]; then
      die "Secret jwt exists but key jwtsecret is missing or empty; delete the Secret before re-seeding"
    fi
    if jwt_secret_matches_file "$jwt_file"; then
      return 0
    fi
    if is_tty; then
      echo "Secret jwt differs from $jwt_file."
      echo "A running chain needs EL and CL pods restarted after JWT replacement."
      if prompt_yn "Replace Secret jwt from the file?" n; then
        kubectl_ns delete secret jwt --ignore-not-found
      else
        die "JWT Secret differs from file; aborted"
      fi
    else
      die "JWT Secret differs from file (non-interactive)"
    fi
  fi
  kubectl create secret generic jwt \
    --namespace "$NAMESPACE" \
    --from-file=jwtsecret="$jwt_file" \
    --dry-run=client -o yaml | kubectl apply -f -
}

create_jwt_file() {
  local jwt_file="$1"
  mkdir -p "$(dirname "$jwt_file")"
  ( umask 077; printf '0x%s\n' "$(openssl rand -hex 32)" > "$jwt_file" )
  chmod 600 "$jwt_file"
}

show_image_list() {
  echo "  EL: img.qan.dev/research/geth-integration:latest"
  echo "  CL: docker.io/sigp/lighthouse:v8.2.3"
  echo "  VC: docker.io/sigp/lighthouse:v8.2.3"
  echo "  CURL (CL init): docker.io/curlimages/curl:8.11.1"
  echo "  Genesis generator: ethpandaops/ethereum-genesis-generator:6.2.3"
  echo "  Alpine (install): alpine:3.21"
  echo "  Valkey: valkey/valkey:8-alpine"
  echo "  Dora: ethpandaops/dora:v1.24.4-amd64"
  echo "  QVM manager: img.qan.dev/qvmtest/qvm:latest"
  echo "  Xlink: img.qan.dev/qvmtest/xlink:latest"
}

# --- resolve mnemonic path (section 7 step 1) ---
MNEMONIC_PATH=""
if [ "${1:-}" != "" ]; then
  MNEMONIC_PATH="$1"
elif [ -n "${MNEMONIC_FILE:-}" ]; then
  MNEMONIC_PATH="$MNEMONIC_FILE"
fi

REPLACE_MNEMONIC=0
MNEMONIC_KNOWN_PATH=""

if is_tty; then
  if secret_exists mnemonic; then
    echo "Secret mnemonic: present"
    if [ -z "$MNEMONIC_PATH" ]; then
      if prompt_yn "Keep existing mnemonic Secret?" y; then
        REPLACE_MNEMONIC=0
      else
        read -r -p "Path to new mnemonic file (empty = generate new 24-word): " MNEMONIC_PATH || true
        if [ -z "$MNEMONIC_PATH" ]; then
          MNEMONIC_PATH="${MNEMONIC_FILE:-$MNEMONIC_DEFAULT}"
          generate_mnemonic_file "$MNEMONIC_PATH"
          echo "Generated new 24-word mnemonic at $MNEMONIC_PATH"
        fi
        REPLACE_MNEMONIC=1
      fi
    else
      if prompt_yn "Replace mnemonic Secret from $MNEMONIC_PATH?" n; then
        REPLACE_MNEMONIC=1
      fi
    fi
  else
    if [ -z "$MNEMONIC_PATH" ]; then
      read -r -p "Mnemonic file path (empty = generate new 24-word): " MNEMONIC_PATH || true
      if [ -z "$MNEMONIC_PATH" ]; then
        MNEMONIC_PATH="${MNEMONIC_FILE:-$MNEMONIC_DEFAULT}"
        generate_mnemonic_file "$MNEMONIC_PATH"
        echo "Generated new 24-word mnemonic at $MNEMONIC_PATH"
      fi
    fi
    REPLACE_MNEMONIC=1
  fi
  if [ "$REPLACE_MNEMONIC" = 1 ]; then
    validate_mnemonic_file "$MNEMONIC_PATH"
    warn_unless_24_words "$MNEMONIC_PATH"
    MNEMONIC_KNOWN_PATH="$MNEMONIC_PATH"
    echo "Replacing the mnemonic does not regenerate genesis while READY matches GENESIS_TIMESTAMP."
    echo "It replaces nodekeys and el-peers; wipe host data on every node before the next apply."
  fi
else
  if secret_exists mnemonic; then
    REPLACE_MNEMONIC=0
  else
    [ -n "$MNEMONIC_PATH" ] || die "MNEMONIC_FILE or positional argument required when Secret mnemonic is absent"
    validate_mnemonic_file "$MNEMONIC_PATH"
    REPLACE_MNEMONIC=1
    MNEMONIC_KNOWN_PATH="$MNEMONIC_PATH"
  fi
fi

# --- JWT file (section 7.5) ---
JWT_FILE="${JWT_FILE:-$JWT_DEFAULT}"
CREATE_JWT=0

if is_tty; then
  if [ -f "$JWT_FILE" ]; then
    if jwt_file_valid "$JWT_FILE"; then
      echo "JWT file $JWT_FILE: present"
      if prompt_yn "Keep this JWT file?" y; then
        CREATE_JWT=0
      else
        CREATE_JWT=1
      fi
    else
      die "JWT file exists but does not match ^0x[0-9a-f]{64}\$; fix or remove it before seeding"
    fi
  else
    echo "JWT file $JWT_FILE: absent"
    if prompt_yn "Create a new JWT file at that path?" y; then
      CREATE_JWT=1
    else
      die "JWT file missing; aborted"
    fi
  fi
else
  [ -f "$JWT_FILE" ] || die "JWT file missing: $JWT_FILE"
  jwt_file_valid "$JWT_FILE" || die "JWT file invalid: $JWT_FILE"
  echo "JWT file $JWT_FILE: present"
fi

if [ "$CREATE_JWT" = 1 ]; then
  create_jwt_file "$JWT_FILE"
  echo "JWT file $JWT_FILE: present"
fi

# --- keystore password file (section 7.6) ---
KEYSTORE_PASS_FILE="${KEYSTORE_PASSWORD_FILE:-$KEYSTORE_PASS_DEFAULT}"
CREATE_KEYSTORE_PASS=0
KEYSTORE_TYPED=""

if is_tty; then
  if secret_exists keystore-pass; then
    echo "Secret keystore-pass: present"
    if prompt_yn "Keep existing keystore-pass Secret?" y; then
      CREATE_KEYSTORE_PASS=0
    else
      KEYSTORE_TYPED="$(read_keystore_typed)"
      CREATE_KEYSTORE_PASS=1
    fi
  elif [ -f "$KEYSTORE_PASS_FILE" ]; then
    if keystore_pass_valid "$KEYSTORE_PASS_FILE"; then
      echo "Keystore password file $KEYSTORE_PASS_FILE: present"
      if prompt_yn "Keep this keystore password file?" y; then
        CREATE_KEYSTORE_PASS=0
      else
        KEYSTORE_TYPED="$(read_keystore_typed)"
        CREATE_KEYSTORE_PASS=1
      fi
    else
      die "keystore password file exists but is not a single non-empty line; fix or remove it before seeding"
    fi
  else
    echo "Keystore password file $KEYSTORE_PASS_FILE: absent"
    KEYSTORE_TYPED="$(read_keystore_typed)"
    CREATE_KEYSTORE_PASS=1
  fi
else
  if secret_exists keystore-pass; then
    CREATE_KEYSTORE_PASS=0
  elif [ -f "$KEYSTORE_PASS_FILE" ]; then
    keystore_pass_valid "$KEYSTORE_PASS_FILE" || die "keystore password file invalid: $KEYSTORE_PASS_FILE"
    CREATE_KEYSTORE_PASS=0
  else
    CREATE_KEYSTORE_PASS=1
  fi
fi

if [ "$CREATE_KEYSTORE_PASS" = 1 ]; then
  create_keystore_pass_file "$KEYSTORE_PASS_FILE"
  echo "Keystore password file $KEYSTORE_PASS_FILE: present"
fi

# --- registry and images (section 7.2, step 2 prompt) ---
REPLACE_REGCRED=0
REGISTRY_SERVER="${REGISTRY_SERVER:-img.qan.dev}"
REGISTRY_USERNAME="${REGISTRY_USERNAME:-dummy}"
REGISTRY_PASSWORD="${REGISTRY_PASSWORD:-dummy}"
REGISTRY_EMAIL="${REGISTRY_EMAIL:-unused@example.invalid}"

if is_tty; then
  if secret_exists regcred; then
    srv="$(regcred_server_present || true)"
    if [ -n "$srv" ]; then
      echo "Secret regcred: present (registry server $srv)"
    else
      echo "Secret regcred: present"
    fi
    if prompt_yn "Keep existing regcred?" y; then
      REPLACE_REGCRED=0
    else
      REPLACE_REGCRED=1
    fi
  else
    REPLACE_REGCRED=1
  fi
  if [ "$REPLACE_REGCRED" = 1 ]; then
    [ -n "${REGISTRY_PASSWORD:-}" ] || read -r -s -p "Registry password (REGISTRY_PASSWORD): " REGISTRY_PASSWORD || true
    echo
    [ -n "$REGISTRY_PASSWORD" ] || die "REGISTRY_PASSWORD is required"
  fi
  echo "Container images (baked into this bundle; changing them requires a new bundle):"
  show_image_list
  prompt_yn "Continue with these images?" y || die "image confirmation declined"
else
  if secret_exists regcred; then
    REPLACE_REGCRED=0
  else
    REPLACE_REGCRED=1
    [ -n "$REGISTRY_PASSWORD" ] || die "REGISTRY_PASSWORD required when regcred is absent"
  fi
fi

# --- genesis timestamp (section 7.3) ---
OVERRIDE_GENESIS_TS=0
NEW_GENESIS_TS=""
EXISTING_TS=""
if kubectl get namespace "$NAMESPACE" >/dev/null 2>&1; then
  EXISTING_TS="$(existing_genesis_timestamp)"
fi

if is_tty; then
  if [ -n "$EXISTING_TS" ]; then
    echo "GENESIS_TIMESTAMP=$EXISTING_TS ($(date -u -d "@$EXISTING_TS" '+%Y-%m-%d %H:%M:%S UTC' 2>/dev/null || date -u -r "$EXISTING_TS" '+%Y-%m-%d %H:%M:%S UTC'))"
    if prompt_yn "Keep GENESIS_TIMESTAMP?" y; then
      OVERRIDE_GENESIS_TS=0
      NEW_GENESIS_TS="$EXISTING_TS"
    else
      OVERRIDE_GENESIS_TS=1
      echo "Override warns: host data for the old timestamp makes genesis and vc-keys Jobs exit 1."
      NEW_GENESIS_TS="$(compute_new_genesis_timestamp)"
    fi
  else
    NEW_GENESIS_TS="$(compute_new_genesis_timestamp)"
    echo "New GENESIS_TIMESTAMP=$NEW_GENESIS_TS ($(date -u -d "@$NEW_GENESIS_TS" '+%Y-%m-%d %H:%M:%S UTC' 2>/dev/null || date -u -r "$NEW_GENESIS_TS" '+%Y-%m-%d %H:%M:%S UTC'))"
  fi
else
  if [ -n "$EXISTING_TS" ]; then
    NEW_GENESIS_TS="$EXISTING_TS"
  else
    NEW_GENESIS_TS="$(compute_new_genesis_timestamp)"
  fi
fi

# --- apply (section 7 steps 3–7) ---
apply_namespace

if [ "$REPLACE_MNEMONIC" = 1 ]; then
  apply_mnemonic_secret "$MNEMONIC_KNOWN_PATH"
elif ! secret_exists mnemonic; then
  die "Secret mnemonic missing and keep was selected"
fi

if [ "$REPLACE_REGCRED" = 1 ]; then
  apply_regcred "$REGISTRY_SERVER" "$REGISTRY_USERNAME" "$REGISTRY_PASSWORD" "$REGISTRY_EMAIL"
elif ! secret_exists regcred; then
  die "Secret regcred missing"
fi

if configmap_exists chain-env && [ "$OVERRIDE_GENESIS_TS" = 0 ] && [ -n "$EXISTING_TS" ]; then
  NEW_GENESIS_TS="$EXISTING_TS"
fi
apply_chain_env "$NEW_GENESIS_TS"

# nodekeys (section 7.4)
RUN_NODEKEYS=0
if [ "$REPLACE_MNEMONIC" = 1 ]; then
  RUN_NODEKEYS=1
elif ! nodekeys_complete; then
  RUN_NODEKEYS=1
fi

if [ "$RUN_NODEKEYS" = 1 ]; then
  if [ -n "$MNEMONIC_KNOWN_PATH" ]; then
    run_nodekey_py "$MNEMONIC_KNOWN_PATH"
  else
    run_nodekey_py ""
  fi
fi

apply_jwt_secret "$JWT_FILE"

apply_keystore_pass_secret "$KEYSTORE_PASS_FILE"

echo "01-seed.sh: namespace $NAMESPACE configured."
