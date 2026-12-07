"""
Contract between assets/widget_presets.json and the widget schemas.

Preset parameters are matched by name against ``widget_schemas.SCHEMAS``; a name
that no longer exists is dropped silently and the widget loads with defaults.
Four shipped presets had drifted that way, so the contract is asserted here.
"""
import json
from pathlib import Path

import pytest

from widget_schemas import SCHEMAS


PRESET_PATH = Path(__file__).parents[2] / "assets" / "widget_presets.json"


@pytest.fixture(scope="module")
def presets():
    with open(PRESET_PATH, encoding="utf-8") as f:
        return json.load(f)


def _entries(presets):
    for preset_name, preset in presets.items():
        for entry in preset["widgets"]:
            yield preset_name, entry


def test_every_preset_has_a_description_and_widgets(presets):
    assert presets, "preset file is empty"
    for name, preset in presets.items():
        assert preset.get("description"), f"{name} has no description"
        assert preset.get("widgets"), f"{name} has no widgets"


def test_widget_ids_are_unique_within_a_preset(presets):
    for name, preset in presets.items():
        ids = [w["widget_id"] for w in preset["widgets"]]
        assert len(ids) == len(set(ids)), f"{name} has duplicate widget_ids: {ids}"


def test_widget_types_are_registered(presets):
    available = set(SCHEMAS)
    for preset_name, entry in _entries(presets):
        assert entry["widget_type"] in available, (
            f"{preset_name} references unknown widget type {entry['widget_type']!r}"
        )


def test_parameters_match_the_widget_schema(presets):
    """A stale parameter name is a silent no-op – catch it here instead."""
    for preset_name, entry in _entries(presets):
        known = {f.name for f in SCHEMAS[entry["widget_type"]]}
        unknown = set(entry["parameters"]) - known
        assert not unknown, (
            f"{preset_name}/{entry['widget_id']} ({entry['widget_type']}) "
            f"sets unknown parameters: {sorted(unknown)}"
        )

