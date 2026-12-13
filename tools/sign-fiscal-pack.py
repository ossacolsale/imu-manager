#!/usr/bin/env python3
"""Firme Ed25519 per i pacchetti fiscali. La chiave privata resta fuori dal repository."""

import argparse
import base64
import hashlib
import json
from pathlib import Path
import subprocess
import tempfile


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--version", type=int, required=True)
    parser.add_argument("--rules", type=Path, required=True)
    parser.add_argument("--mef", type=Path, required=True)
    parser.add_argument("--key", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    rules = json.loads(args.rules.read_text(encoding="utf-8"))
    mef = json.loads(args.mef.read_text(encoding="utf-8"))
    if not 1 <= args.version <= 999999999 or not rules.get("calendar"):
        parser.error("Indica una versione progressiva e un calendario esplicito.")
    if rules.get("ravvedimento") and not rules["ravvedimento"].get("sanction_through"):
        parser.error("Indica il termine di vigenza delle sanzioni.")
    payload = json.dumps(
        {
            "project": "ossacolsale/imu-manager",
            "format": 1,
            "protocol": 1,
            "version": args.version,
            "rules": rules,
            "mef": mef,
        },
        ensure_ascii=False,
        separators=(",", ":"),
    ).encode()
    with tempfile.TemporaryDirectory() as temp_dir:
        plain = Path(temp_dir, "payload.json")
        plain.write_bytes(payload)
        signature = subprocess.check_output(
            ["openssl", "pkeyutl", "-sign", "-rawin", "-inkey", str(args.key), "-in", str(plain)]
        )
    envelope = {
        "payload": base64.b64encode(payload).decode("ascii"),
        "sha256": hashlib.sha256(payload).hexdigest(),
        "signature": base64.b64encode(signature).decode("ascii"),
    }
    with args.output.open("x", encoding="utf-8") as file:
        json.dump(envelope, file, indent=2)
        file.write("\n")


if __name__ == "__main__":
    main()
