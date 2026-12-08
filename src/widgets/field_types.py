"""
Declarative field type definitions for widget configuration schemas.

Each widget defines its configurable parameters via a list of FieldDef instances.
The config dialog, serialization, and validation all operate on this schema.
"""

from __future__ import annotations

from dataclasses import dataclass, field
from typing import Any, Literal


FieldType = Literal[
    'signal',    # Signal-Auswahl (QComboBox mit verfügbaren Signalen)
    'text',      # Freitext (QLineEdit)
    'int',       # Ganzzahl (QSpinBox)
    'float',     # Fließkomma (QDoubleSpinBox)
    'bool',      # Checkbox (QCheckBox)
    'color',     # Farbwähler (QPushButton + QColorDialog)
    'combo',     # Auswahl (QComboBox mit festen Optionen)
    'file',      # Dateipfad (QLineEdit + Browse-Button)
]


@dataclass
class FieldDef:
    """
    Definition eines konfigurierbaren Widget-Parameters.

    Wird verwendet für:
    - Automatische Dialog-Generierung
    - Config-Serialisierung/-Deserialisierung
    - Validierung
    - Live-Preview-Updates

    Attributes:
        name:        Interner Schlüsselname (z.B. 'signal_name', 'bar_width')
        field_type:  Art des Eingabefelds
        label:       Anzeige-Label im Dialog (deutsch)
        default:     Standardwert
        min_val:     Minimum für int/float-Felder
        max_val:     Maximum für int/float-Felder
        step:        Schrittweite für int/float-Felder
        options:     Liste von Optionen für 'combo'-Felder
        group:       Optionale Gruppierung (für Tabs/GroupBox im Dialog)
        description: Tooltip-Text
        required:    Ob das Feld ausgefüllt sein muss
        file_filter: Dateifilter für 'file'-Felder (z.B. "Images (*.png *.jpg)")
    """
    name: str
    field_type: FieldType
    label: str
    default: Any = None
    min_val: float | None = None
    max_val: float | None = None
    step: float | None = None
    options: list[str] = field(default_factory=list)
    # English display text per option; the option itself is what configs store.
    option_labels: list[str] = field(default_factory=list)
    group: str | None = None
    description: str = ""
    required: bool = False
    file_filter: str = ""


# ── Convenience-Konstruktoren ──────────────────────────────────────────

def signal_field(name: str, label: str, *, group: str | None = None,
                 required: bool = True, description: str = "") -> FieldDef:
    """Kurzform für ein Signal-Auswahlfeld."""
    return FieldDef(
        name=name, field_type='signal', label=label,
        group=group, required=required, description=description,
    )


def int_field(name: str, label: str, default: int = 0, *,
              min_val: int = 0, max_val: int = 9999, step: int = 1,
              group: str | None = None, description: str = "") -> FieldDef:
    """Kurzform für ein Ganzzahl-Feld."""
    return FieldDef(
        name=name, field_type='int', label=label, default=default,
        min_val=min_val, max_val=max_val, step=step,
        group=group, description=description,
    )


def float_field(name: str, label: str, default: float = 0.0, *,
                min_val: float = -999_999_999_999.0, max_val: float = 999_999_999_999.0,
                step: float = 0.1, group: str | None = None,
                description: str = "") -> FieldDef:
    """Kurzform für ein Fließkomma-Feld."""
    return FieldDef(
        name=name, field_type='float', label=label, default=default,
        min_val=min_val, max_val=max_val, step=step,
        group=group, description=description,
    )


def bool_field(name: str, label: str, default: bool = False, *,
               group: str | None = None, description: str = "") -> FieldDef:
    """Kurzform für ein Checkbox-Feld."""
    return FieldDef(
        name=name, field_type='bool', label=label, default=default,
        group=group, description=description,
    )


def color_field(name: str, label: str, default: str = "#FFFFFF", *,
                group: str | None = None, description: str = "") -> FieldDef:
    """Kurzform für ein Farbwähler-Feld. Default als Hex-String."""
    return FieldDef(
        name=name, field_type='color', label=label, default=default,
        group=group, description=description,
    )


def text_field(name: str, label: str, default: str = "", *,
               group: str | None = None, description: str = "") -> FieldDef:
    """Kurzform für ein Freitext-Feld."""
    return FieldDef(
        name=name, field_type='text', label=label, default=default,
        group=group, description=description,
    )


def combo_field(name: str, label: str, options: list[str], default: str = "", *,
                group: str | None = None, description: str = "",
                option_labels: list[str] | None = None) -> FieldDef:
    """Kurzform für ein Auswahl-Feld."""
    return FieldDef(
        name=name, field_type='combo', label=label, default=default or (options[0] if options else ""),
        options=options, option_labels=option_labels or [], group=group,
        description=description,
    )


def file_field(name: str, label: str, default: str = "", *,
               file_filter: str = "All Files (*)", group: str | None = None,
               description: str = "") -> FieldDef:
    """Kurzform für ein Dateipfad-Feld."""
    return FieldDef(
        name=name, field_type='file', label=label, default=default,
        file_filter=file_filter, group=group, description=description,
    )
