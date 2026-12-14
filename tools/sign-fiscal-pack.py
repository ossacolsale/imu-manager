#!/usr/bin/env python3
"""Firme Ed25519 per i pacchetti fiscali. La chiave privata resta fuori dal repository."""

import argparse
import base64
import hashlib
import json
from pathlib import Path
import subprocess
import tempfile
import sys


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--version", type=int, required=True)
    parser.add_argument("--rules", type=Path, required=True)
    parser.add_argument("--mef", type=Path, required=True)
    parser.add_argument("--key", type=Path)
    parser.add_argument("--output", type=Path)
    parser.add_argument("--prepare", action="store_true", help="Scrive il payload esatto su stdout senza firmarlo.")
    parser.add_argument("--revision-source", help="Fonte HTTPS della revisione storica rispetto alla v3.")
    args = parser.parse_args()
    if args.prepare and (args.key or args.output) or not args.prepare and not (args.key and args.output):
        parser.error("Usa --prepare oppure indica --key e --output.")
    if args.key and args.key.resolve().is_relative_to(Path(__file__).resolve().parents[1]):
        parser.error("La chiave privata deve restare fuori dal repository.")
    rules = json.loads(args.rules.read_text(encoding="utf-8"))
    mef = json.loads(args.mef.read_text(encoding="utf-8"))
    if not 1 <= args.version <= 999999999 or not rules.get("calendar"):
        parser.error("Indica una versione progressiva e un calendario esplicito.")
    if rules.get("ravvedimento") and not rules["ravvedimento"].get("sanction_through"):
        parser.error("Indica il termine di vigenza delle sanzioni.")
    if args.version >= 3 and rules.get("schema_version") != 3:
        parser.error("Dalla v3 serve lo schema fiscale 3.")
    if args.version < 3 and rules.get("schema_version") != 2:
        parser.error("Le versioni precedenti usano lo schema fiscale 2.")
    if args.revision_source and (args.version <= 3 or not args.revision_source.startswith("https://")):
        parser.error("La revisione storica dalla v4 richiede una fonte HTTPS.")
    payload = json.dumps(
        {
            "project": "ossacolsale/imu-manager",
            "format": 2 if args.version >= 3 else 1,
            "protocol": 1,
            "version": args.version,
            "rules": rules,
            "mef": mef,
            **({"revision_source": args.revision_source} if args.revision_source else {}),
        },
        ensure_ascii=False,
        separators=(",", ":"),
    ).encode()
    if args.prepare:
        sys.stdout.buffer.write(payload)
        return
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
