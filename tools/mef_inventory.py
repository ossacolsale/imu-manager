"""Indicizza gli elenchi MEF e segnala i documenti da acquisire o riesaminare."""

import argparse
import hashlib
import json
import re
from pathlib import Path

from mef_csv import rows


def inventory(year, deliberations, regulations):
    documents = {}
    archived_fields = ("FILE_DELIBERA", "FILE_REGOLAMENTO")
    for kind, path in (("prospetti", deliberations), ("regolamenti", regulations)):
        for row in rows(path):
            code = row["CODICE_CATASTALE"]
            if not re.fullmatch(r"[A-Z][0-9]{3}", code):
                raise ValueError(f"{path}: codice catastale non valido")
            files = [row[field] for field in archived_fields if row.get(field)]
            if not files or any(not re.fullmatch(r"[0-9A-Za-z._-]+\.pdf", name) for name in files):
                raise ValueError(f"{path}: riferimento non riconosciuto per {code}")
            if row["DATA_PUBBLICAZIONE"] == "":
                raise ValueError(f"{path}: data di pubblicazione assente per {code}")
            key = f"{year}/{code}/{kind}/{files[0]}"
            record = {
                "anno": year,
                "codice_catastale": code,
                "tipo": kind,
                "numero": row["NUMERO"],
                "data_documento": row.get("DATA_DELIBERA") or row["DATA_REGOLAMENTO"],
                "data_pubblicazione": row["DATA_PUBBLICAZIONE"],
                "file": files,
                "note": row["NOTE"],
                "comune_fuso": row.get("COMUNE FUSO CON ALIQUOTE DIFFERENZIATE"),
                "ex_comune": row.get("EX_COMUNE"),
            }
            if key in documents and documents[key] != record:
                raise ValueError(f"{path}: riferimenti discordanti per {key}")
            documents[key] = record
    return documents


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("year", type=int)
    parser.add_argument("deliberations", type=Path)
    parser.add_argument("regulations", type=Path)
    parser.add_argument("--previous", type=Path)
    args = parser.parse_args()
    documents = inventory(args.year, args.deliberations, args.regulations)
    previous = json.loads(args.previous.read_text())["documenti"] if args.previous else {}
    if previous and any(row["anno"] != args.year for row in previous.values()):
        parser.error("L’inventario precedente deve riferirsi alla stessa annualità.")
    print(json.dumps({
        "fonti": {
            kind: {
                "url": "https://www1.finanze.gov.it/finanze2/dipartimentopolitichefiscali/"
                       f"fiscalitalocale/nuova_imu/dati/download_csv_IMU.php?anno={args.year}&tipo={kind}",
                "sha256": hashlib.sha256(path.read_bytes()).hexdigest(),
            }
            for kind, path in (("D", args.deliberations), ("R", args.regulations))
        },
        "documenti": documents,
        "da_rivedere": [key for key, row in documents.items() if previous.get(key) != row],
        "rimossi": sorted(previous.keys() - documents.keys()),
    }, ensure_ascii=False, sort_keys=True))


if __name__ == "__main__":
    main()
