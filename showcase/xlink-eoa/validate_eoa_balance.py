#!/usr/bin/env python3
"""Deploy EoaBalanceProbe to the private chain and check the xlink rules.

Rules under test (enforced by the EL node, not by this script):
  1. Tx sender must be xlink enrolled. Checked at submission.
  2. Contract creation is allowed for enrolled senders.
  3. Contract call: skipped at block building if it raises a non-enrolled
     EoA's balance from 0. The tx stays pending and the sender's later nonces
     are blocked, so this script replaces the stuck nonce afterwards.
  4. Plain transfer to an EoA: recipient must be xlink enrolled. Checked at
     submission.

Enrolled on this chain: mnemonic slots 1..7 and 1000..1004 (xlink-<slot> pods).
Slot 0 is funded but not enrolled. A fresh random address is neither enrolled
nor funded.

Usage (needs kubectl access to the cluster):
  kubectl -n chaintest port-forward svc/el-1 8545:8545 &
  python3 showcase/xlink-eoa/validate_eoa_balance.py

The mnemonic is read from Secret chaintest/mnemonic and never printed. Needs
solc on PATH, eth_account, and kubectl. Exits 1 if any case does not match
its expectation.
"""

from __future__ import annotations

import base64
import json
import os
import subprocess
import sys
import tempfile
import time
import urllib.request
from dataclasses import dataclass
from pathlib import Path

from eth_abi import decode, encode
from eth_account import Account
from eth_utils import keccak, to_checksum_address

Account.enable_unaudited_hdwallet_features()

HERE = Path(__file__).resolve().parent
RPC_URL = os.environ.get("RPC_URL", "http://127.0.0.1:8545")
NAMESPACE = os.environ.get("NAMESPACE", "chaintest")
EL_POD = os.environ.get("EL_POD", "el-1-0")

NOT_ENROLLED_SLOT = 0  # funded (1e9 ETH), nonce 0, never sends
ENROLLED_SLOT = 1000  # enrolled; sender for every probe call. Spends ~2 ETH per run, so it needs refunding
ENROLLED_FUNDED_SLOT = 1001  # enrolled, holds balance

ETH = 10**18
GAS_DEPLOY = 800_000
GAS_CALL = 200_000
GAS_TRANSFER = 21_000
PRIORITY_FEE_WEI = 10**9
RECEIPT_TIMEOUT_SECONDS = 120
REJECT_WINDOW_SECONDS = 30  # about 5 slots; a block-time skip is logged within seconds
RECEIPT_POLL_SECONDS = 2
XLINK_MARKER = "xlink"


class RpcError(Exception):
    pass


@dataclass
class Row:
    name: str
    expected: str  # "accept" or "reject"
    actual: str  # "accept", "reverted", "reject" (at submission), or "skipped" (pending, EL skipped)
    detail: str
    passed: bool


@dataclass
class Sent:
    tx_hash: str | None
    error: str  # submission error, empty if the pool accepted the tx


def rpc(method: str, params: list | None = None):
    body = json.dumps(
        {"jsonrpc": "2.0", "id": 1, "method": method, "params": params or []}
    ).encode()
    req = urllib.request.Request(
        RPC_URL, data=body, headers={"Content-Type": "application/json"}
    )
    with urllib.request.urlopen(req, timeout=15) as resp:
        payload = json.load(resp)
    if "error" in payload:
        raise RpcError(payload["error"].get("message", str(payload["error"])))
    return payload["result"]


def read_mnemonic() -> str:
    # In the xlink-contract-eoa pod, the Secret is mounted and MNEMONIC_FILE points at it.
    mnemonic_file = os.environ.get("MNEMONIC_FILE", "")
    if mnemonic_file:
        return " ".join(Path(mnemonic_file).read_text(encoding="utf-8").split())
    raw = subprocess.check_output(
        ["kubectl", "-n", NAMESPACE, "get", "secret", "mnemonic",
         "-o", "jsonpath={.data.mnemonic}"]
    )
    return " ".join(base64.b64decode(raw).decode().split())


def wallet(mnemonic: str, slot: int) -> Account:
    # Same derivation as the xlink signers and scripts/send_fund.py.
    return Account.from_mnemonic(mnemonic, account_path=f"m/44'/60'/0'/0/{slot}")


def enrolled(address: str) -> bool:
    return int(rpc("qan_xlinkValid", [address]), 16) != 0


def balance(address: str) -> int:
    return int(rpc("eth_getBalance", [address, "latest"]), 16)


def nonce(address: str, block: str) -> int:
    return int(rpc("eth_getTransactionCount", [address, block]), 16)


def compile_probe() -> str:
    out = Path(tempfile.mkdtemp(prefix="eoa-probe-"))
    subprocess.run(
        ["solc", "--evm-version", "paris", "--optimize", "--bin", "--abi",
         "-o", str(out), str(HERE / "EoaBalanceProbe.sol")],
        check=True, capture_output=True, text=True,
    )
    return "0x" + (out / "EoaBalanceProbe.bin").read_text().strip()


def calldata(signature: str, types: list[str], args: list) -> str:
    selector = keccak(text=signature)[:4]
    return "0x" + (selector + encode(types, args)).hex()


def fee_caps() -> tuple[int, int]:
    gas_price = int(rpc("eth_gasPrice"), 16)
    return 2 * gas_price, min(PRIORITY_FEE_WEI, 2 * gas_price)


def wait_receipt(tx_hash: str, timeout: float) -> dict | None:
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        receipt = rpc("eth_getTransactionReceipt", [tx_hash])
        if receipt is not None:
            return receipt
        time.sleep(RECEIPT_POLL_SECONDS)
    return None


def revert_reason(tx_hash: str) -> str:
    # The receipt has no return data. The callTracer output holds the revert payload.
    try:
        trace = rpc("debug_traceTransaction", [tx_hash, {"tracer": "callTracer"}])
    except RpcError as exc:
        return f"trace unavailable: {exc}"
    data = bytes.fromhex((trace.get("output") or "0x")[2:])
    if data[:4] != keccak(text="Error(string)")[:4]:
        return f"non-Error(string) output 0x{data.hex()}"
    (reason,) = decode(["string"], data[4:])
    return reason


def skip_reason(tx_hash: str) -> str:
    # geth logs "Transaction failed, account skipped hash=<first6>..<last6> err=..."
    # each time it tries to build a block. The full hash is not in the log.
    short = f"hash={tx_hash[2:8]}..{tx_hash[-6:]}"
    try:
        logs = subprocess.run(
            ["kubectl", "-n", NAMESPACE, "logs", EL_POD, "--since=10m"],
            capture_output=True, text=True, check=False,
        ).stdout
    except FileNotFoundError:  # no kubectl in the pod: the skip reason is left empty
        return ""
    for line in reversed(logs.splitlines()):
        if short in line and "err=" in line:
            return line.split("err=", 1)[1].strip().strip('"')
    return ""


def submit(chain_id: int, signer: Account, to: str | None, data: str,
           value: int, gas: int) -> Sent:
    max_fee, priority = fee_caps()
    tx = {
        "type": 2,
        "chainId": chain_id,
        "nonce": nonce(signer.address, "pending"),
        "data": data,
        "value": value,
        "gas": gas,
        "maxFeePerGas": max_fee,
        "maxPriorityFeePerGas": priority,
    }
    if to is not None:
        tx["to"] = to
    signed = signer.sign_transaction(tx)
    try:
        tx_hash = rpc("eth_sendRawTransaction", ["0x" + bytes(signed.raw_transaction).hex()])
    except RpcError as exc:
        return Sent(tx_hash=None, error=str(exc))
    return Sent(tx_hash=tx_hash, error="")


def stuck_fees(address: str, stuck_nonce: int) -> tuple[int, int] | None:
    content = rpc("txpool_content")
    for bucket in ("pending", "queued"):
        for sender, txs in content.get(bucket, {}).items():
            if sender.lower() != address.lower():
                continue
            entry = txs.get(str(stuck_nonce))
            if entry:
                return int(entry["maxFeePerGas"], 16), int(entry["maxPriorityFeePerGas"], 16)
    return None


def unstick(chain_id: int, signer: Account) -> None:
    # A skipped tx holds its nonce and blocks the account's later nonces.
    # Replace it with a zero-value self-transfer at the same nonce, with fees
    # doubled so the pool accepts the replacement.
    latest = nonce(signer.address, "latest")
    if latest == nonce(signer.address, "pending"):
        return
    max_fee, priority = fee_caps()
    stuck = stuck_fees(signer.address, latest)
    if stuck:
        max_fee = max(max_fee, 2 * stuck[0])
        priority = max(priority, 2 * stuck[1])
    tx = {
        "type": 2,
        "chainId": chain_id,
        "nonce": latest,
        "to": signer.address,
        "data": "0x",
        "value": 0,
        "gas": GAS_TRANSFER,
        "maxFeePerGas": max_fee,
        "maxPriorityFeePerGas": priority,
    }
    signed = signer.sign_transaction(tx)
    tx_hash = rpc("eth_sendRawTransaction", ["0x" + bytes(signed.raw_transaction).hex()])
    receipt = wait_receipt(tx_hash, RECEIPT_TIMEOUT_SECONDS)
    if receipt is None or receipt.get("status") != "0x1":
        raise RuntimeError(f"could not unstick nonce {latest} for {signer.address}")
    print(f"  unstuck {signer.address} nonce {latest} with self-transfer {tx_hash}")


def run_case(rows: list[Row], chain_id: int, name: str, expect_accept: bool,
             signer: Account, to: str | None, data: str, value: int = 0,
             gas: int = GAS_CALL, watch: str | None = None) -> dict | None:
    before = balance(watch) if watch else None
    sent = submit(chain_id, signer, to, data, value, gas)
    receipt = None
    if sent.error:
        actual, detail = "reject", sent.error
    else:
        receipt = wait_receipt(
            sent.tx_hash,
            RECEIPT_TIMEOUT_SECONDS if expect_accept else REJECT_WINDOW_SECONDS,
        )
        if receipt is None:
            actual = "skipped"
            detail = skip_reason(sent.tx_hash) or f"no receipt for {sent.tx_hash}"
            unstick(chain_id, signer)
        elif receipt.get("status") == "0x1":
            actual, detail = "accept", f"included in block {int(receipt['blockNumber'], 16)}"
        else:
            actual = "reverted"
            detail = f"included in block {int(receipt['blockNumber'], 16)}, status 0x0; " \
                     f"revert reason: {revert_reason(sent.tx_hash)}"

    expected = "accept" if expect_accept else "reject"
    if expect_accept:
        passed = actual == "accept"
    else:
        # Sender and top-level recipient rules reject at submission with an xlink error.
        # The EoA balance rule reverts the call. Its reason must name xlink.
        passed = (actual == "reject" and XLINK_MARKER in detail) or \
                 (actual == "reverted" and XLINK_MARKER in detail)

    if watch:
        delta = balance(watch) - before
        detail += f"; watched balance delta {delta / ETH:g} ETH"
        if delta != (value if expect_accept else 0):
            passed = False

    rows.append(Row(name=name, expected=expected, actual=actual, detail=detail, passed=passed))
    return receipt


def fresh_address() -> str:
    address = Account.create().address
    if balance(address) != 0 or enrolled(address):
        raise RuntimeError(f"fresh address {address} is not zero-balance and unenrolled")
    return address


def require_preconditions(mnemonic: str) -> None:
    checks = [
        (NOT_ENROLLED_SLOT, False),
        (ENROLLED_SLOT, True),
        (ENROLLED_FUNDED_SLOT, True),
    ]
    failures = []
    for slot, want_enrolled in checks:
        address = wallet(mnemonic, slot).address
        is_enrolled = enrolled(address)
        bal = balance(address)
        if is_enrolled != want_enrolled:
            failures.append(
                f"slot {slot} ({address}): enrolled={is_enrolled}, expected {want_enrolled}"
            )
        if bal == 0:
            failures.append(
                f"slot {slot} ({address}): balance is 0, expected nonzero"
            )
    if failures:
        raise RuntimeError("precondition failed: " + "; ".join(failures))


def main() -> int:
    mnemonic = read_mnemonic()
    chain_id = int(rpc("eth_chainId"), 16)
    require_preconditions(mnemonic)

    not_enrolled = wallet(mnemonic, NOT_ENROLLED_SLOT)  # funded, not enrolled
    enrolled_sender = wallet(mnemonic, ENROLLED_SLOT)
    enrolled_recipient = wallet(mnemonic, ENROLLED_FUNDED_SLOT).address
    not_enrolled_funded = not_enrolled.address

    unstick(chain_id, enrolled_sender)  # clear any nonce left stuck by an earlier run
    bytecode = compile_probe()
    rows: list[Row] = []

    # Rules 1 and 2: creation.
    run_case(rows, chain_id, "create from non-enrolled sender", False,
             not_enrolled, None, bytecode, gas=GAS_DEPLOY)
    deployed = run_case(rows, chain_id, "create from enrolled sender", True,
                        enrolled_sender, None, bytecode, gas=GAS_DEPLOY)
    if deployed is None or deployed.get("status") != "0x1" or not deployed.get("contractAddress"):
        print_rows(rows)
        print("probe deploy failed; stopping", file=sys.stderr)
        return 1
    probe = to_checksum_address(deployed["contractAddress"])
    print(f"probe deployed at {probe}")

    # Rule 3: contract calls that move ETH to EoAs. Fresh targets are zero-balance and unenrolled.
    fresh_1, fresh_2, fresh_3, fresh_4, fresh_5 = (fresh_address() for _ in range(5))

    run_case(rows, chain_id, "call pays enrolled EoA (balance > 0)", True, enrolled_sender,
             probe, calldata("pay(address)", ["address"], [enrolled_recipient]), value=ETH)
    run_case(rows, chain_id, "call pays non-enrolled EoA with balance (not 0 -> >0)", True,
             enrolled_sender, probe,
             calldata("pay(address)", ["address"], [not_enrolled_funded]),
             value=ETH, watch=not_enrolled_funded)
    run_case(rows, chain_id, "call pays fresh non-enrolled EoA 1 ETH (0 -> >0)", False,
             enrolled_sender, probe,
             calldata("pay(address)", ["address"], [fresh_1]),
             value=ETH, watch=fresh_1)
    run_case(rows, chain_id, "call pays fresh non-enrolled EoA 0 ETH (no increase)", True,
             enrolled_sender, probe,
             calldata("pay(address)", ["address"], [fresh_2]),
             value=0, watch=fresh_2)
    run_case(rows, chain_id, "call splits 2 ETH: enrolled + fresh non-enrolled", False,
             enrolled_sender, probe,
             calldata("payTwo(address,address)", ["address", "address"],
                      [enrolled_recipient, fresh_3]),
             value=2 * ETH, watch=fresh_3)
    run_case(rows, chain_id, "call with no value moves nothing", True, enrolled_sender,
             probe, calldata("noop()", [], []))

    # Rule 1 applied to a contract call: sender must be enrolled.
    run_case(rows, chain_id, "call from non-enrolled sender to fresh EoA", False,
             not_enrolled, probe,
             calldata("pay(address)", ["address"], [fresh_4]),
             value=ETH, watch=fresh_4)

    # Rule 4 control: plain transfers, no contract in the path.
    run_case(rows, chain_id, "plain transfer to fresh non-enrolled EoA", False,
             enrolled_sender, fresh_5, "0x", value=ETH, watch=fresh_5, gas=GAS_TRANSFER)
    run_case(rows, chain_id, "plain transfer to non-enrolled EoA with balance", False,
             enrolled_sender, not_enrolled_funded, "0x", value=ETH,
             watch=not_enrolled_funded, gas=GAS_TRANSFER)

    print_rows(rows)
    return 0 if all(row.passed for row in rows) else 1


def print_rows(rows: list[Row]) -> None:
    width = max(len(row.name) for row in rows)
    for row in rows:
        verdict = "PASS" if row.passed else "FAIL"
        print(f"{verdict}  {row.name:<{width}}  expected={row.expected:<6}  "
              f"actual={row.actual:<8}  {row.detail}")
    failed = sum(1 for row in rows if not row.passed)
    print(f"{len(rows) - failed}/{len(rows)} cases matched expectations")


if __name__ == "__main__":
    sys.exit(main())
