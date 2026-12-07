"""
Tests for widgets.field_types – FieldDef dataclass & convenience constructors.
"""
import pytest
from widgets.field_types import (
    FieldDef,
    signal_field,
    int_field,
    float_field,
    bool_field,
    color_field,
    text_field,
    combo_field,
    file_field,
)


# ── FieldDef dataclass ────────────────────────────────────────────────


class TestFieldDef:
    """Tests for the FieldDef dataclass itself."""

    def test_minimal_construction(self):
        """Only required fields: name, field_type, label."""
        fd = FieldDef(name="x", field_type="int", label="X")
        assert fd.name == "x"
        assert fd.field_type == "int"
        assert fd.label == "X"

    def test_defaults(self):
        """All optional fields have sane defaults."""
        fd = FieldDef(name="x", field_type="text", label="X")
        assert fd.default is None
        assert fd.min_val is None
        assert fd.max_val is None
        assert fd.step is None
        assert fd.options == []
        assert fd.group is None
        assert fd.description == ""
        assert fd.required is False
        assert fd.file_filter == ""

    def test_full_construction(self):
        """All fields set explicitly."""
        fd = FieldDef(
            name="speed",
            field_type="float",
            label="Geschwindigkeit",
            default=0.0,
            min_val=-100.0,
            max_val=300.0,
            step=0.5,
            options=["a"],
            group="Sensor",
            description="km/h",
            required=True,
            file_filter="CSV (*.csv)",
        )
        assert fd.default == 0.0
        assert fd.min_val == -100.0
        assert fd.max_val == 300.0
        assert fd.step == 0.5
        assert fd.options == ["a"]
        assert fd.group == "Sensor"
        assert fd.description == "km/h"
        assert fd.required is True
        assert fd.file_filter == "CSV (*.csv)"

    def test_equality(self):
        """Two FieldDefs with identical attrs are equal (dataclass __eq__)."""
        a = FieldDef(name="x", field_type="int", label="X", default=5)
        b = FieldDef(name="x", field_type="int", label="X", default=5)
        assert a == b

    def test_inequality(self):
        a = FieldDef(name="x", field_type="int", label="X", default=5)
        b = FieldDef(name="x", field_type="int", label="X", default=7)
        assert a != b

    def test_options_list_independent(self):
        """Default options list is independent between instances."""
        a = FieldDef(name="a", field_type="combo", label="A")
        b = FieldDef(name="b", field_type="combo", label="B")
        a.options.append("opt1")
        assert "opt1" not in b.options


# ── Convenience constructors ──────────────────────────────────────────


class TestSignalField:
    def test_basic(self):
        fd = signal_field("sig1", "Signal 1")
        assert fd.field_type == "signal"
        assert fd.name == "sig1"
        assert fd.label == "Signal 1"
        assert fd.required is True  # default for signal_field

    def test_optional(self):
        fd = signal_field("sig", "S", required=False, group="G", description="desc")
        assert fd.required is False
        assert fd.group == "G"
        assert fd.description == "desc"


class TestIntField:
    def test_defaults(self):
        fd = int_field("w", "Breite")
        assert fd.field_type == "int"
        assert fd.default == 0
        assert fd.min_val == 0
        assert fd.max_val == 9999
        assert fd.step == 1

    def test_custom(self):
        fd = int_field("w", "Breite", 100, min_val=10, max_val=500, step=5, group="G")
        assert fd.default == 100
        assert fd.min_val == 10
        assert fd.max_val == 500
        assert fd.step == 5
        assert fd.group == "G"


class TestFloatField:
    def test_defaults(self):
        fd = float_field("f", "Faktor")
        assert fd.field_type == "float"
        assert fd.default == 0.0
        assert fd.min_val == -999_999_999_999.0
        assert fd.max_val == 999_999_999_999.0
        assert fd.step == 0.1

    def test_custom(self):
        fd = float_field("f", "F", 1.5, min_val=0.0, max_val=10.0, step=0.01)
        assert fd.default == 1.5
        assert fd.step == 0.01


class TestBoolField:
    def test_defaults(self):
        fd = bool_field("flag", "Aktiv")
        assert fd.field_type == "bool"
        assert fd.default is False

    def test_true_default(self):
        fd = bool_field("flag", "Aktiv", True)
        assert fd.default is True


class TestColorField:
    def test_defaults(self):
        fd = color_field("c", "Farbe")
        assert fd.field_type == "color"
        assert fd.default == "#FFFFFF"

    def test_custom_default(self):
        fd = color_field("c", "Farbe", "#FF0000")
        assert fd.default == "#FF0000"


class TestTextField:
    def test_defaults(self):
        fd = text_field("t", "Titel")
        assert fd.field_type == "text"
        assert fd.default == ""

    def test_custom(self):
        fd = text_field("t", "Titel", "hello", group="G", description="d")
        assert fd.default == "hello"
        assert fd.group == "G"


class TestComboField:
    def test_auto_default_from_options(self):
        fd = combo_field("c", "Modus", ["A", "B", "C"])
        assert fd.field_type == "combo"
        assert fd.default == "A"
        assert fd.options == ["A", "B", "C"]

    def test_explicit_default(self):
        fd = combo_field("c", "M", ["A", "B"], default="B")
        assert fd.default == "B"

    def test_empty_options(self):
        fd = combo_field("c", "M", [])
        assert fd.default == ""
        assert fd.options == []


class TestFileField:
    def test_defaults(self):
        fd = file_field("f", "Datei")
        assert fd.field_type == "file"
        assert fd.default == ""
        assert fd.file_filter == "All Files (*)"

    def test_custom_filter(self):
        fd = file_field("f", "Bild", file_filter="PNG (*.png)")
        assert fd.file_filter == "PNG (*.png)"
