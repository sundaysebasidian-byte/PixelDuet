#!/usr/bin/env python3
"""Validate a separately enrolled, public-only Sparkle key before using it in a local build."""
import base64
import binascii
import sys
from pathlib import Path

KNOWN_TEST_KEYS = {
    bytes.fromhex("d75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a"),
    bytes.fromhex("3d4017c3e843895a92b70aa74d1b7ebc9c982ccf2ec4968cc0cd55f12af4660c"),
    bytes.fromhex("fc51cd8e6218a1a38da47ed00230f0580816ed13ba3303ac5deb911548908025"),
    b"\x01" + bytes(31),
}


def public_key(path: Path) -> str:
    if not path.is_absolute() or not path.is_file() or path.stat().st_size > 512:
        raise ValueError("provide the enrolled public key as an absolute file path")
    value = path.read_text(encoding="ascii").strip()
    decoded = base64.b64decode(value, validate=True)
    if len(decoded) != 32 or value != base64.b64encode(decoded).decode("ascii"):
        raise ValueError("expected a canonical Sparkle Ed25519 public key")
    if decoded in KNOWN_TEST_KEYS or len(set(decoded)) < 8:
        raise ValueError("public test-vector and placeholder keys cannot enroll the app")
    return value


if __name__ == "__main__":
    try:
        print(public_key(Path(sys.argv[1])))
    except (IndexError, OSError, UnicodeError, ValueError, binascii.Error) as error:
        raise SystemExit(f"Pixel Duet local update enrollment rejected: {error}")
