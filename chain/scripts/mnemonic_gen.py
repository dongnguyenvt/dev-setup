#!/usr/bin/env python3
"""Generate a BIP-39 English mnemonic (default 24 words). Stdlib only."""

from __future__ import annotations

import argparse
import hashlib
import secrets
from pathlib import Path


def load_wordlist() -> list[str]:
    path = Path(__file__).with_name("bip39_english.txt")
    words = path.read_text(encoding="utf-8").split()
    if len(words) != 2048 or words[0] != "abandon" or words[-1] != "zoo":
        raise SystemExit("bip39_english.txt is not the BIP-39 English wordlist")
    return words


def entropy_to_mnemonic(entropy: bytes, wordlist: list[str]) -> str:
    if len(entropy) not in (16, 20, 24, 28, 32):
        raise ValueError("entropy length must be 16, 20, 24, 28, or 32 bytes")
    checksum_len = len(entropy) * 8 // 32
    bits = "".join(f"{b:08b}" for b in entropy)
    checksum = "".join(f"{b:08b}" for b in hashlib.sha256(entropy).digest())[:checksum_len]
    combined = bits + checksum
    words = [wordlist[int(combined[i : i + 11], 2)] for i in range(0, len(combined), 11)]
    return " ".join(words)


def generate_mnemonic(words: int = 24) -> str:
    wordlist = load_wordlist()
    entropy_bytes = {12: 16, 15: 20, 18: 24, 21: 28, 24: 32}[words]
    return entropy_to_mnemonic(secrets.token_bytes(entropy_bytes), wordlist)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("-o", "--output", type=Path, required=True, help="write mnemonic (one line)")
    parser.add_argument("--words", type=int, default=24, choices=(12, 15, 18, 21, 24))
    args = parser.parse_args()
    phrase = generate_mnemonic(args.words)
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(phrase + "\n", encoding="utf-8")
    args.output.chmod(0o600)


if __name__ == "__main__":
    main()
