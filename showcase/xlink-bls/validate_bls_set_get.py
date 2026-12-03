#!/usr/bin/env python3
"""BLS set/get check for the builtin xlink contract, run against the live chain.

Mirrors the reference client in nats/xlink (cmd/xlinkproxy: blsset.go, pow.go,
xlinkset.go):

  1. xlink-cli-bls builds a BLS Link payload (PEM, type "QAN XLINK").
  2. qan_xlinkDifficulty gives a salt and a threshold. The nonce is solved so
     sha256(salt8 || nonce) < threshold.
  3. set(nonce, powToken=salt8, payload) is sent from a funded sender. A BLS
     link is not bound to the sender, so any funded account can submit it.
  4. get side: checkBlsPub, checkBlsPubHashSHA3, getByBlsPub and
     getByBlsPubHashSHA3 are read with eth_call and must agree.
  5. Negatives: an unknown BLS key is not found, a tampered payload reverts,
     and qan_xlinkGet rejects a 48-byte BLS key (it only takes 20-byte EC or
     32-byte xlink addresses).

Usage:
  kubectl -n chaintest port-forward svc/el-1 8545:8545 &
  python3 showcase/xlink-bls/validate_bls_set_get.py           # live chain
  python3 showcase/xlink-bls/validate_bls_set_get.py --offline # no RPC needed

Env:
  XLINK_CLI_BLS   path to xlink-cli-bls
                  (set to /usr/local/bin/xlink-cli-bls in the showcase image)
  MNEMONIC_FILE   mnemonic file for the CLI and the wallet (live mode reads it
                  from the chaintest/mnemonic Secret when unset)
  RPC_URL         EL RPC (default http://127.0.0.1:8545, from xlink-eoa)

Exits 1 if any check does not match its expectation.
"""

from __future__ import annotations

import base64
import hashlib
import os
import random
import subprocess
import sys
import tempfile
from dataclasses import dataclass
from pathlib import Path

from eth_abi import decode, encode
from eth_account import Account
from eth_utils import keccak

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent / "xlink-eoa"))
import validate_eoa_balance as eoa  # noqa: E402  (shared RPC, wallet and receipt helpers)

CHAIN_ID = 1121
XLINK_CONTRACT = "0x1DF4c5f54b2Ca7D63A7BAF051aaE24A4460CD74f"
SENDER_SLOT = 1001  # enrolled and funded; sender for every set() below
BLS_INDEX = 2000  # derivation index for the BLS key; not an xlink pod slot
DEFAULT_CLI = HERE / "xlink-cli-bls"  # the showcase image sets XLINK_CLI_BLS
CLI = Path(os.environ.get("XLINK_CLI_BLS", str(DEFAULT_CLI)))
PEM_TYPE = "QAN XLINK"

# Layout of a BLS Link payload (nats/xlink, internal/qan/xlink/xlink-bls/payload.go):
# version(1) | payloadHash(32) | timestamp(4) | ecSig(96) | blsPub(48) | pqSig(3309) | pqPub(1952)
VERSION_SIZE, HASH_SIZE, TS_SIZE, EC_SIG_SIZE, BLS_PUB_SIZE = 1, 32, 4, 96, 48
PQ_SIG_SIZE, PQ_PUB_SIZE = 3309, 1952
BLS_PAYLOAD_SIZE = VERSION_SIZE + HASH_SIZE + TS_SIZE + EC_SIG_SIZE + BLS_PUB_SIZE + PQ_SIG_SIZE + PQ_PUB_SIZE
BLS_PUB_OFFSET = VERSION_SIZE + HASH_SIZE + TS_SIZE + EC_SIG_SIZE
MAX_POW_TRIES = 1 << 26

GET_OUTPUTS = ["uint64", "uint64", "uint64", "address", "bytes32", "string"]
SET_SIG = "set(bytes32,bytes,bytes)"


@dataclass
class Check:
    name: str
    passed: bool
    detail: str


def parse_pem_payload(out: bytes) -> bytes:
    """Return the raw payload from the CLI's PEM output."""
    text = out.decode("ascii", "replace")
    begin, end = f"-----BEGIN {PEM_TYPE}-----", f"-----END {PEM_TYPE}-----"
    if begin not in text or end not in text:
        raise ValueError(f"output is not a {PEM_TYPE} PEM block")
    body = text.split(begin, 1)[1].split(end, 1)[0]
    # Skip PEM headers (lines containing ':') and whitespace before decoding.
    b64 = "".join(line.strip() for line in body.splitlines() if line.strip() and ":" not in line)
    raw = base64.b64decode(b64)
    if not raw:
        raise ValueError("empty payload")
    return raw


def bls_payload(mnemonic_file: Path, index: int) -> bytes:
    cmd = [str(CLI), "-mnemonic", str(mnemonic_file), "-index", str(index),
           "-chain-id", str(CHAIN_ID), "-format", "pem"]
    res = subprocess.run(cmd, capture_output=True, check=False)
    if res.returncode != 0:
        raise RuntimeError(f"xlink-cli-bls failed: {res.stderr.decode(errors='replace').strip()}")
    return parse_pem_payload(res.stdout)


def bls_pub(payload: bytes) -> bytes:
    return payload[BLS_PUB_OFFSET:BLS_PUB_OFFSET + BLS_PUB_SIZE]


def pow_solve(salt_hex: str, difficulty_hex: str) -> tuple[bytes, bytes]:
    """Return (timestamp8, nonce32) with sha256(timestamp8 || nonce32) < threshold."""
    timestamp = int(salt_hex, 16).to_bytes(8, "big")
    threshold = int(difficulty_hex, 16)
    if threshold <= 0:
        return timestamp, bytes(32)
    if (1 << 256) // threshold > MAX_POW_TRIES:
        raise RuntimeError(f"difficulty {difficulty_hex} needs more than 2^26 hashes; not solvable here")
    while True:
        nonce = os.urandom(32)
        if int.from_bytes(hashlib.sha256(timestamp + nonce).digest(), "big") < threshold:
            return timestamp, nonce


def set_gas_limit(data: bytes) -> int:
    # Same formula as setGasLimit in nats/xlink xlinkset.go.
    zeros = data.count(0)
    nonzeros = len(data) - zeros
    return 21000 + zeros * 4 + nonzeros * 16 + 2600 + 16 * len(data) + 100000


def set_calldata(nonce: bytes, token: bytes, payload: bytes) -> bytes:
    selector = keccak(text=SET_SIG)[:4]
    return selector + encode(["bytes32", "bytes", "bytes"], [nonce, token, payload])


def send_set(key, payload: bytes, pow_timestamp: bytes, pow_nonce: bytes) -> dict:
    """Send set() from the sender key and return its receipt."""
    data = set_calldata(pow_nonce, pow_timestamp, payload)
    sender = Account.from_key(key).address
    tx = {
        "nonce": eoa.nonce(sender, "pending"),
        "gasPrice": int(eoa.rpc("eth_gasPrice"), 16),
        "gas": set_gas_limit(data),
        "to": XLINK_CONTRACT,
        "value": 0,
        "data": "0x" + data.hex(),
        "chainId": CHAIN_ID,
    }
    signed = Account.sign_transaction(tx, key)
    raw = getattr(signed, "raw_transaction", None) or signed.rawTransaction
    tx_hash = eoa.rpc("eth_sendRawTransaction", ["0x" + raw.hex()])
    receipt = eoa.wait_receipt(tx_hash, eoa.RECEIPT_TIMEOUT_SECONDS)
    if receipt is None:
        raise RuntimeError(f"no receipt for {tx_hash}")
    return receipt


def call(sig: str, types: list[str], args: list) -> bytes:
    data = keccak(text=sig)[:4] + encode(types, args)
    return bytes.fromhex(eoa.rpc("eth_call", [{"to": XLINK_CONTRACT, "data": "0x" + data.hex()}, "latest"])[2:])


def call_reverts(sig: str, types: list[str], args: list) -> bool:
    try:
        call(sig, types, args)
    except eoa.RpcError:
        return True
    return False


def get_outputs(ret: bytes) -> tuple:
    return decode(GET_OUTPUTS, ret)


def run_offline(mnemonic_file: Path) -> list[Check]:
    checks: list[Check] = []
    payload = bls_payload(mnemonic_file, BLS_INDEX)
    checks.append(Check("cli payload size", len(payload) == BLS_PAYLOAD_SIZE,
                        f"{len(payload)} bytes, want {BLS_PAYLOAD_SIZE}"))
    checks.append(Check("cli payload version", payload[0] == 1, f"version={payload[0]}"))
    pub = bls_pub(payload)
    checks.append(Check("bls pub is 48 bytes", len(pub) == BLS_PUB_SIZE and any(pub), f"{pub.hex()[:16]}..."))
    # The contract indexes BLS keys by SHA3-256 (FIPS-202) of the 48-byte key.
    pub_hash = hashlib.sha3_256(pub).digest()
    checks.append(Check("bls pub hash is 32 bytes", len(pub_hash) == 32, pub_hash.hex()[:16] + "..."))
    ts, nonce = pow_solve("0x" + (1 << 40).to_bytes(8, "big").hex(), hex(1 << 248))
    ok = int.from_bytes(hashlib.sha256(ts + nonce).digest(), "big") < (1 << 248)
    checks.append(Check("pow nonce meets threshold", ok, f"nonce={nonce.hex()[:16]}..."))
    data = set_calldata(nonce, ts, payload)
    checks.append(Check("set selector", data[:4] == keccak(text=SET_SIG)[:4], data[:4].hex()))
    decoded = decode(["bytes32", "bytes", "bytes"], data[4:])
    checks.append(Check("set args round-trip", decoded[2] == payload and decoded[1] == ts,
                        "payload and powToken decode unchanged"))
    return checks


def run_live(mnemonic_file: Path) -> list[Check]:
    checks: list[Check] = []
    key = eoa.wallet(eoa.read_mnemonic(), SENDER_SLOT).key
    payload = bls_payload(mnemonic_file, BLS_INDEX)
    pub = bls_pub(payload)
    pub_hash = hashlib.sha3_256(pub).digest()

    diff = eoa.rpc("qan_xlinkDifficulty", [])
    ts, nonce = pow_solve(diff["salt"], diff["difficulty"])
    receipt = send_set(key, payload, ts, nonce)
    status = int(receipt["status"], 16)
    checks.append(Check("bls set mined", status == 1, f"status={status} block={int(receipt['blockNumber'], 16)}"))

    # Read back. A BLS link is stored by its BLS key, so the get side is keyed by pub or pub hash.
    (found_pub,) = decode(["bool"], call("checkBlsPub(bytes)", ["bytes"], [pub]))
    checks.append(Check("checkBlsPub(pub) true", found_pub is True, f"{found_pub}"))
    (found_hash,) = decode(["bool"], call("checkBlsPubHashSHA3(bytes32)", ["bytes32"], [pub_hash]))
    checks.append(Check("checkBlsPubHashSHA3(hash) true", found_hash is True, f"{found_hash}"))

    by_pub = get_outputs(call("getByBlsPub(bytes)", ["bytes"], [pub]))
    by_hash = get_outputs(call("getByBlsPubHashSHA3(bytes32)", ["bytes32"], [pub_hash]))
    checks.append(Check("getByBlsPub == getByBlsPubHashSHA3", by_pub == by_hash, "same record both ways"))
    version, created, valid_until, ec_addr, xlink_addr, pem = by_pub
    checks.append(Check("record version is 1", version == 1, f"version={version}"))
    checks.append(Check("record created matches payload",
                        created == int.from_bytes(payload[VERSION_SIZE + HASH_SIZE:VERSION_SIZE + HASH_SIZE + TS_SIZE], "big"),
                        f"created={created}"))
    checks.append(Check("record validUntil after created", valid_until > created, f"validUntil={valid_until}"))
    checks.append(Check("bls record not bound to an EC address",
                        ec_addr == "0x" + "00" * 20, f"ecAddr={ec_addr}"))
    checks.append(Check("record xlinkAddr non-zero", any(xlink_addr), f"xlinkAddr=0x{xlink_addr.hex()[:16]}..."))
    checks.append(Check("record includes pem", len(pem) > 0 and pem.startswith("-----BEGIN"), f"pem bytes={len(pem)}"))

    # Negatives.
    unknown = os.urandom(BLS_PUB_SIZE)
    (absent,) = decode(["bool"], call("checkBlsPub(bytes)", ["bytes"], [unknown]))
    checks.append(Check("unknown bls pub not found", absent is False, f"{absent}"))
    checks.append(Check("getByBlsPub(unknown) reverts",
                        call_reverts("getByBlsPub(bytes)", ["bytes"], [unknown]), "revert expected"))

    tampered = bytearray(payload)
    tampered[-1] ^= 0x01  # flip one bit of the PQ public key; ValidateVerbose must reject it
    t_diff = eoa.rpc("qan_xlinkDifficulty", [])
    t_ts, t_nonce = pow_solve(t_diff["salt"], t_diff["difficulty"])
    try:
        t_receipt = send_set(key, bytes(tampered), t_ts, t_nonce)
        t_status = int(t_receipt["status"], 16)
        checks.append(Check("tampered bls payload set reverts", t_status == 0, f"status={t_status}"))
    except eoa.RpcError as err:
        checks.append(Check("tampered bls payload set reverts", True, f"rejected at submission: {err}"))

    try:
        eoa.rpc("qan_xlinkGet", ["0x" + pub.hex(), False])
        checks.append(Check("qan_xlinkGet rejects 48-byte key", False, "accepted"))
    except eoa.RpcError as err:
        checks.append(Check("qan_xlinkGet rejects 48-byte key", "invalid address length" in str(err), str(err)))
    return checks


def main() -> int:
    offline = "--offline" in sys.argv[1:]
    tmp = None
    if os.environ.get("MNEMONIC_FILE"):
        mnemonic_file = Path(os.environ["MNEMONIC_FILE"])
    else:
        tmp = tempfile.NamedTemporaryFile("w", delete=False, prefix="xlink-bls-mnemonic-")
        os.chmod(tmp.name, 0o600)
        tmp.write(eoa.read_mnemonic())
        tmp.close()
        mnemonic_file = Path(tmp.name)
    try:
        checks = run_offline(mnemonic_file) if offline else run_live(mnemonic_file)
    finally:
        if tmp is not None:
            os.unlink(tmp.name)

    width = max(len(c.name) for c in checks)
    for c in checks:
        print(f"{'PASS' if c.passed else 'FAIL'}  {c.name:<{width}}  {c.detail}")
    failed = [c for c in checks if not c.passed]
    print(f"\n{len(checks) - len(failed)}/{len(checks)} checks passed")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
