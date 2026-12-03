set -eu
i="$PARTICIPANT_INDEX"
test -f /host/shared/READY
ready=$(tr -d '\r\n' < /host/shared/READY)
if [ "$ready" != "$GENESIS_TIMESTAMP" ]; then
  echo "READY $ready != GENESIS_TIMESTAMP $GENESIS_TIMESTAMP" >&2
  exit 1
fi
test -f "/work/keystores/node-$i/validators.json"
vc_dir="/host/vc/$i"
if [ -f "$vc_dir/validators.json" ]; then
  exit 0
fi
mkdir -p "$vc_dir"
cp -a "/work/keystores/node-$i/validators.json" "$vc_dir/validators.json"
chown -R ${QVM_UID}:${QVM_GID} "$vc_dir"
find "$vc_dir" -type d -exec chmod 0750 {} +
chmod 0640 "$vc_dir/validators.json"
