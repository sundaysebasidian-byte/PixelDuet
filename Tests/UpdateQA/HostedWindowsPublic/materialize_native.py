"""Emit the exact existing native helper blob, never Windows checkout-transformed text."""
import hashlib
from pathlib import Path
import subprocess
import sys

PIN = "dbef08b93cbc928c0e1a43117920ba8dd1ed7cce6cdc3e03a3aba10fb9a4598c"
BLOB = "HEAD:Tests/UpdateQA/HostedWindowsPublic/native.cs"

def main():
    if len(sys.argv) != 2:
        raise SystemExit("exact task-owned output path required")
    data = subprocess.check_output(["git", "cat-file", "blob", BLOB])
    if len(data) != 15909 or hashlib.sha256(data).hexdigest() != PIN:
        raise SystemExit("original native blob mismatch")
    with Path(sys.argv[1]).open("xb") as out:
        out.write(data)

if __name__ == "__main__":
    main()
