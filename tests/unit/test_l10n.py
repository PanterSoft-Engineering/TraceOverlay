"""Widget schema text reaches the UI through tr(): every catalog must carry it.

An entry may equal the English text ("Signal": "Signal"); a missing one shows
English in that language without anyone noticing.
"""
import json
from pathlib import Path

import widget_schemas

CATALOGS = sorted((Path(__file__).resolve().parents[2] / "app/assets/l10n").glob("*.json"))


def schema_strings():
    for fields in widget_schemas.SCHEMAS.values():
        for f in fields:
            yield from (f.label, f.description, f.group or "", *(f.options if f.translate_options else ()))


def test_every_catalog_translates_the_schema():
    assert CATALOGS, "no catalogs found"
    for path in CATALOGS:
        catalog = json.loads(path.read_text())
        missing = sorted({s for s in schema_strings() if s and s not in catalog})
        assert not missing, f"{path.name} lacks: {missing}"
