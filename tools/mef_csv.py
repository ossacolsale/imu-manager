"""Lettura degli elenchi pubblici MEF in CSV o ZIP."""

import csv
import zipfile
from pathlib import Path


def rows(path):
    if zipfile.is_zipfile(path):
        with zipfile.ZipFile(path) as archive:
            members = [name for name in archive.namelist() if name.lower().endswith(".csv")]
            if len(members) != 1:
                raise ValueError(f"{path}: atteso un solo CSV")
            content = archive.read(members[0])
    else:
        content = Path(path).read_bytes()
    try:
        text = content.decode("utf-8-sig")
    except UnicodeDecodeError:
        text = content.decode("latin-1")
    return csv.DictReader(text.splitlines(), delimiter=";")
