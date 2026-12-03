set -eu
complete=0
if [ -f /host/shared/READY ]; then
  ready=$(tr -d '\r\n' < /host/shared/READY)
  if [ "$ready" != "$GENESIS_TIMESTAMP" ]; then
    echo "READY $ready != GENESIS_TIMESTAMP $GENESIS_TIMESTAMP" >&2
    exit 1
  fi
  test -f /host/shared/genesis/genesis.json
  test -f /host/shared/genesis/genesis.ssz
  test -f /host/shared/genesis/config.yaml
  complete=1
fi
if [ "$complete" -eq 0 ]; then
  if [ -d /host/shared/genesis ] && [ -n "$(ls -A /host/shared/genesis 2>/dev/null)" ]; then
    echo "genesis exists without READY" >&2
    exit 1
  fi
  for i in __PARTICIPANT_LIST__; do
    for dir in "/host/el/$i" "/host/cl/$i" "/host/vc/$i"; do
      if [ -d "$dir" ] && [ -n "$(ls -A "$dir" 2>/dev/null)" ]; then
        echo "$dir has chain data but READY is missing" >&2
        exit 1
      fi
    done
  done
  mkdir -p /host/shared/genesis /host/el /host/cl /host/vc /host/dora
  cp -a /work/genesis/. /host/shared/genesis/
  printf '%s\n' "$GENESIS_TIMESTAMP" > /host/shared/READY
  chown -R ${QVM_UID}:${QVM_GID} /host/shared/genesis /host/shared/READY
  chmod 0750 /host/shared /host/shared/genesis /host/el /host/cl /host/vc
  chown ${QVM_UID}:${QVM_GID} /host /host/shared /host/el /host/cl /host/vc /host/dora
fi
for i in __PARTICIPANT_LIST__; do
  mkdir -p "/host/el/$i" "/host/cl/$i" "/host/vc/$i"
  if [ "$complete" -eq 0 ]; then
    touch "/host/el/$i/nodekey"  # mount point of the nodekey Secret file
    chown -R ${QVM_UID}:${QVM_GID} "/host/el/$i" "/host/cl/$i" "/host/vc/$i"
    chmod 0750 "/host/el/$i" "/host/cl/$i" "/host/vc/$i"
  fi
done
