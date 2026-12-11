"""Importa i prospetti locali revisionati, con estrazione limitata alla versione identificata."""
import hashlib
import json
import re
import subprocess
import sys
from pathlib import Path

root = Path(__file__).resolve().parents[1]
manifest = json.loads((root / "data/mef-milano.json").read_text())
bundle = json.loads((root / "app/assets/rules.json").read_text())
bundle["rates"] = [
    row for row in bundle["rates"]
    if row["comune"] != manifest["comune"] or row["year"] == 2024
]
base = "https://www1.finanze.gov.it/finanze2/dipartimentopolitichefiscali/fiscalitalocale/nuova_imu/download_lib.php"
for entry in manifest["prospetti"]:
    pdf = Path(sys.argv[1]) / entry["file"]
    if hashlib.sha256(pdf.read_bytes()).hexdigest() != entry["sha256"]:
        raise ValueError(f"{pdf}: il prospetto non corrisponde al digest revisionato")
    text = subprocess.check_output(["pdftotext", "-layout", str(pdf), "-"], text=True)
    identity = f"ID Prospetto {entry['number']} riferito all'anno {entry['year']}"
    if identity not in text or "Comune di MILANO" not in text:
        raise ValueError(f"{pdf}: intestazione inattesa")
    ordinary = re.findall(r"^\s*Altri fabbricati \(fabbricati diversi dall'abitazione principale.*?\s(\d+,\d+)%", text, re.M)
    rental = re.findall(r"^\s*Altri fabbricati .*?Abitazione locata o in comodato\s+(\d+,\d+)%", text, re.M)
    if len(ordinary) != 1 or len(rental) != 2 or not all(
        term in text for term in ["n.431/1998", "Locazione a canone libero"]
    ):
        raise ValueError(f"{pdf}: struttura delle aliquote inattesa")
    source = f"{base}?key={entry['key']}&nome={entry['file']}"
    for usage, value in zip(("available", "agreed_rent", "free_rent"), ordinary + rental):
        whole, decimals = value.split(",")
        fraction = int(whole) * 1000 + int(decimals.ljust(3, "0"))
        bundle["rates"].append({
            "year": entry["year"],
            "comune": manifest["comune"],
            "usage": usage,
            "per_100000": fraction,
            "minimum_euros": manifest["minimum_euros"],
            "source": f"{source} · pubblicato il {entry['publish_date']} · {manifest['minimum_source']}",
        })
print(json.dumps(bundle, ensure_ascii=False, indent=2))
