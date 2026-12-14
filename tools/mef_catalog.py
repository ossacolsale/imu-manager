"""Proietta i CSV territoriali ufficiali MEF. Le aliquote provengono dai prospetti verificati."""
import argparse
import csv
import json
import re
from pathlib import Path


from mef_csv import rows


parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("anpr", type=Path)
parser.add_argument("mef", nargs="+", type=Path)
parser.add_argument("--rules", type=Path, default=Path(__file__).resolve().parents[1] / "app/assets/rules.json")
args = parser.parse_args()
years = json.loads(args.rules.read_text(encoding="utf-8"))["years"]
earliest = f"{min(years)}-01-01"
following = f"{max(years) + 1}-01-01"

with args.anpr.open(encoding="utf-8-sig", newline="") as source:
    anpr = list(csv.DictReader(source))
ambiguous = set()
for path in args.mef:
    for row in rows(path):
        if row.get("COMUNE FUSO CON ALIQUOTE DIFFERENZIATE", "").strip() == "SI":
            ambiguous.add(row["CODICE_CATASTALE"].strip())

catalog = set()
for row in anpr:
    code = row["CODCATASTALE"].strip()
    start, end = row["DATAISTITUZIONE"], row["DATACESSAZIONE"]
    if not re.fullmatch(r"[A-Z]\d{3}", code) or end < earliest or start >= following:
        continue
    province, region = row["SIGLAPROVINCIA"], row["IDREGIONE"]
    regime = {"BZ": "imi", "TN": "imis"}.get(province, "imu")
    if region == "06":
        regime = "ilia"
    if code in ambiguous or not province or not region:
        regime = "unknown"
    catalog.add((code, row["DENOMINAZIONE_IT"], province, regime, row["CODISTAT"], start, end))
if not catalog:
    raise ValueError("Catalogo vuoto")
print(json.dumps(sorted(catalog), ensure_ascii=False, separators=(",", ":")))
