#!/usr/bin/env python3
"""Derive EL node keys and apply Secret nodekeys and ConfigMap el-peers."""

import argparse
import base64
import hashlib
import hmac
import os
import subprocess
import sys
import tempfile
from pathlib import Path

P = 0xFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFEFFFFFC2F
N = 0xFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFEBAAEDCE6AF48A03BBFD25E8CD0364141
GX = 0x79BE667EF9DCBBAC55A06295CE870B07029BFCDB2DCE28D959F2815B16F81798
GY = 0x483ADA7726A3C4655DA4FBFC0E1108A8FD17B448A68554199C47D08FFB10D4B8
SELF_MNEMONIC = (
    "abandon abandon abandon abandon abandon abandon "
    "abandon abandon abandon abandon abandon about"
)
SELF_NODEKEY = "a309a11ed30689f00bd153a5243172279955b84cdebcfd263aa68a3e96f4765e"
SELF_ENODE = (
    "e3972725471c2cebbb91c8e86af620810eb2e9dc3731b51ee42b77fc74613dc0"
    "fd6206968b1ec86dc920cf7145a6077bbec18023526ec0fa5a6b8bf8f07261ff"
)


def point_add(p1, p2):
    if p1 is None:
        return p2
    if p2 is None:
        return p1
    x1, y1 = p1
    x2, y2 = p2
    if x1 == x2 and (y1 + y2) % P == 0:
        return None
    if p1 == p2:
        lam = (3 * x1 * x1) * pow(2 * y1 % P, -1, P) % P
    else:
        lam = (y2 - y1) * pow((x2 - x1) % P, -1, P) % P
    x3 = (lam * lam - x1 - x2) % P
    y3 = (lam * (x1 - x3) - y1) % P
    return x3, y3


def point_mul(k):
    result = None
    addend = (GX, GY)
    while k:
        if k & 1:
            result = point_add(result, addend)
        addend = point_add(addend, addend)
        k >>= 1
    return result


def ser32(i):
    return i.to_bytes(4, "big")


def ser256(k):
    return k.to_bytes(32, "big")


def compressed(point):
    x, y = point
    prefix = b"\x02" if y % 2 == 0 else b"\x03"
    return prefix + ser256(x)


def ckd_priv(k, chain, index):
    if index >= 0x80000000:
        data = b"\x00" + ser256(k) + ser32(index)
    else:
        data = compressed(point_mul(k)) + ser32(index)
    digest = hmac.new(chain, data, hashlib.sha512).digest()
    il, ir = digest[:32], digest[32:]
    child = (int.from_bytes(il, "big") + k) % N
    if int.from_bytes(il, "big") >= N or child == 0:
        raise SystemExit("invalid BIP-32 child")
    return child, ir


def master_key(seed):
    digest = hmac.new(b"Bitcoin seed", seed, hashlib.sha512).digest()
    k = int.from_bytes(digest[:32], "big")
    if k == 0 or k >= N:
        raise SystemExit("invalid BIP-32 master")
    return k, digest[32:]


def derive_private(seed, index):
    k, chain = master_key(seed)
    for purpose in (44, 60, 0):
        k, chain = ckd_priv(k, chain, purpose + 0x80000000)
    k, chain = ckd_priv(k, chain, 0)
    return ckd_priv(k, chain, index)[0]


def load_wordlist():
    path = Path(__file__).with_name("bip39_english.txt")
    words = path.read_text(encoding="utf-8").split()
    if len(words) != 2048 or words[0] != "abandon" or words[-1] != "zoo":
        raise SystemExit("bip39_english.txt is not the BIP-39 English wordlist")
    return words


def validate_mnemonic(phrase, wordlist):
    words = phrase.split()
    if len(words) not in (12, 15, 18, 21, 24):
        raise SystemExit("mnemonic word count must be 12, 15, 18, 21, or 24")
    try:
        indexes = [wordlist.index(word) for word in words]
    except ValueError:
        raise SystemExit("mnemonic contains an unknown word")
    bits = "".join(f"{i:011b}" for i in indexes)
    checksum_len = len(words) // 3
    entropy_bits, checksum = bits[:-checksum_len], bits[-checksum_len:]
    entropy = int(entropy_bits, 2).to_bytes(len(entropy_bits) // 8, "big")
    expect = "".join(f"{b:08b}" for b in hashlib.sha256(entropy).digest())[:checksum_len]
    if checksum != expect:
        raise SystemExit("mnemonic checksum failed")


def nodekey_and_enode(mnemonic, index, wordlist):
    validate_mnemonic(mnemonic, wordlist)
    seed = hashlib.pbkdf2_hmac("sha512", mnemonic.encode(), b"mnemonic", 2048, 64)
    nodekey = hashlib.sha256(ser256(derive_private(seed, index))).digest()
    scalar = int.from_bytes(nodekey, "big")
    if scalar == 0 or scalar >= N:
        raise SystemExit("nodekey scalar out of range")
    x, y = point_mul(scalar)
    return nodekey.hex(), (ser256(x) + ser256(y)).hex()


def kubectl(*args, input_text=None):
    proc = subprocess.run(
        ["kubectl", *args],
        input=input_text,
        text=True,
        capture_output=True,
    )
    if proc.returncode != 0:
        sys.stderr.write(proc.stderr)
        raise SystemExit(proc.returncode)
    return proc


def read_mnemonic(args):
    if args.mnemonic_file:
        phrase = Path(args.mnemonic_file).read_text(encoding="utf-8")
    else:
        proc = kubectl(
            "-n", args.namespace, "get", "secret", "mnemonic",
            "-o", "jsonpath={.data.mnemonic}",
        )
        if not proc.stdout:
            raise SystemExit("secret mnemonic has no mnemonic key")
        phrase = base64.b64decode(proc.stdout).decode()
    return " ".join(phrase.split())


def apply_objects(namespace, participants, mnemonic, wordlist):
    enodes = []
    with tempfile.TemporaryDirectory() as tmp:
        cmd = [
            "create", "secret", "generic", "nodekeys",
            "-n", namespace, "--dry-run=client", "-o", "yaml",
        ]
        for i in range(1, participants + 1):
            nodekey, enode = nodekey_and_enode(mnemonic, i, wordlist)
            path = Path(tmp) / f"node-{i}"
            path.write_text(nodekey + "\n", encoding="utf-8")
            os.chmod(path, 0o600)
            cmd.append(f"--from-file=node-{i}={path}")
            enodes.append((i, enode))
        created = kubectl(*cmd)
        applied = kubectl("apply", "-f", "-", input_text=created.stdout)
        sys.stdout.write(applied.stdout)
    cmap = [
        "create", "configmap", "el-peers",
        "-n", namespace, "--dry-run=client", "-o", "yaml",
    ]
    for i, enode in enodes:
        url = f"enode://{enode}@el-{i}:30303"
        cmap.append(f"--from-literal=ENODE_{i}={url}")
        print(f"ENODE {i} {url}")
    created = kubectl(*cmap)
    applied = kubectl("apply", "-f", "-", input_text=created.stdout)
    sys.stdout.write(applied.stdout)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--self-check", action="store_true")
    parser.add_argument("--namespace")
    parser.add_argument("--participants", type=int)
    source = parser.add_mutually_exclusive_group()
    source.add_argument("--mnemonic-file")
    source.add_argument("--mnemonic-from-secret", action="store_true")
    args = parser.parse_args()
    wordlist = load_wordlist()
    if args.self_check:
        nodekey, enode = nodekey_and_enode(SELF_MNEMONIC, 1, wordlist)
        if nodekey != SELF_NODEKEY or enode != SELF_ENODE:
            raise SystemExit("self-check failed")
        print("self-check ok")
        return
    if not args.namespace or args.participants is None or args.participants < 1:
        raise SystemExit("--namespace and --participants >= 1 are required")
    if not args.mnemonic_file and not args.mnemonic_from_secret:
        raise SystemExit("pass --mnemonic-file or --mnemonic-from-secret")
    apply_objects(args.namespace, args.participants, read_mnemonic(args), wordlist)


if __name__ == "__main__":
    main()
