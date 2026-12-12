"""Importa prospetti MEF revisionati, bloccando revisioni o strutture inattese."""
import hashlib
import json
import re
import subprocess
import sys
from pathlib import Path

root = Path(__file__).resolve().parents[1]
manifest = json.loads((root / "data/mef-prospetti.json").read_text())
bundle = json.loads((root / "app/assets/rules.json").read_text())
imported = {(e["year"], e.get("comune", "F205")) for e in manifest["prospetti"]}
bundle["rates"] = [r for r in bundle["rates"] if (r["year"], r["comune"]) not in imported]
base = "https://www1.finanze.gov.it/finanze2/dipartimentopolitichefiscali/fiscalitalocale/nuova_imu/download_lib.php"
labels = {
    "main_home": r"Abitazione principale di categoria catastale",
    "rural": r"Fabbricati rurali ad uso strumentale",
    "productive_d": r"Fabbricati appartenenti al gruppo catastale D \(esclusa",
    "farmland": r"Terreni agricoli",
    "building_land": r"Aree fabbricabili",
    "ordinary": r"Altri fabbricati \(fabbricati diversi dall'abitazione principale",
}

for entry in manifest["prospetti"]:
    pdf = Path(sys.argv[1]) / entry["file"]
    if hashlib.sha256(pdf.read_bytes()).hexdigest() != entry["sha256"]:
        raise ValueError(f"{pdf}: il prospetto non corrisponde al digest revisionato")
    text = subprocess.check_output(["pdftotext", "-layout", str(pdf), "-"], text=True)
    identity = f"ID Prospetto {entry['number']} riferito all'anno {entry['year']}"
    if identity not in text or f"Comune di {entry.get('name', 'MILANO')}" not in text:
        raise ValueError(f"{pdf}: intestazione inattesa")
    commune = entry.get("comune", "F205")
    scenarios = {}
    for scenario, label in labels.items():
        matches = re.findall(rf"^[ \t]*{label}[^\n]*?\s(\d+,\d+)%", text, re.M)
        if len(matches) != 1:
            raise ValueError(f"{pdf}: aliquota ambigua per {scenario}")
        scenarios[scenario] = matches[0]
    if commune == "F205":
        rental = re.findall(r"^\s*Altri fabbricati .*?Abitazione locata o in comodato\s+(\d+,\d+)%", text, re.M)
        if len(rental) != 2 or not all(term in text for term in ["n.431/1998", "Locazione a canone libero"]):
            raise ValueError(f"{pdf}: struttura delle aliquote di locazione inattesa")
        scenarios.update(zip(("agreed_rent", "free_rent"), rental))
    source = f"{base}?key={entry['key']}&nome={entry['file']}"
    publication = f" · pubblicato il {entry['publish_date']}" if "publish_date" in entry else ""
    for scenario, value in scenarios.items():
        whole, decimals = value.split(",")
        fraction = int(whole) * 1000 + int(decimals.ljust(3, "0"))
        bundle["rates"].append({
            "year": entry["year"], "comune": commune, "scenario": scenario,
            "per_100000": fraction,
            **({"minimum": {"cents": manifest["minimum_euros"] * 100, "inclusive": True,
                             "defer_advance": False}} if commune == "F205"
               else {"minimum_euros": manifest["minimum_euros"]}),
            **({"requires": ["tenant_main"]} if scenario == "agreed_rent" and commune == "F205" else {}),
            "source": f"{source}{publication} · {manifest['minimum_sources'][commune]}",
        })
print(json.dumps(bundle, ensure_ascii=False, indent=2))
