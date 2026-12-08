"""
Declarative field type definitions for widget configuration schemas.

Each widget defines its configurable parameters via a list of FieldDef instances.
The config dialog, serialization, and validation all operate on this schema.
"""

from __future__ import annotations

from dataclasses import dataclass, field
from typing import Any, Literal


FieldType = Literal[
    'signal',    # one of the loaded MF4 channels
    'text',      # free text
    'int',       # whole number
    'float',     # decimal number
    'bool',      # on/off
    'color',     # colour, stored as a hex string
    'combo',     # one of fixed options
    'file',      # file path (image fields also offer the symbol library)
]


@dataclass
class FieldDef:
    """
    One configurable widget parameter.

    The Flutter config dialog builds its inputs from these (via
    ``bridge.widget_types``), and saved configs key values by ``name``.

    Attributes:
        name:          key in configs (e.g. 'signal_name', 'bar_width')
        field_type:    kind of input, see FieldType
        label:         English dialog label; the UI translates it (assets/l10n)
        default:       value of a new widget
        min_val:       lower limit of int/float fields
        max_val:       upper limit of int/float fields
        step:          increment of int/float fields
        options:       the values a combo field stores
        option_labels: English display text per option, if it differs
        group:         dialog tab the field sits on
        description:   help text under the field
        required:      the field must be filled
        file_filter:   file types of a file field, e.g. "Images (*.png *.jpg)"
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
    """A signal (channel) field."""
    return FieldDef(
        name=name, field_type='signal', label=label,
        group=group, required=required, description=description,
    )


def int_field(name: str, label: str, default: int = 0, *,
              min_val: int = 0, max_val: int = 9999, step: int = 1,
              group: str | None = None, description: str = "") -> FieldDef:
    """A whole-number field."""
    return FieldDef(
        name=name, field_type='int', label=label, default=default,
        min_val=min_val, max_val=max_val, step=step,
        group=group, description=description,
    )


def float_field(name: str, label: str, default: float = 0.0, *,
                min_val: float = -999_999_999_999.0, max_val: float = 999_999_999_999.0,
                step: float = 0.1, group: str | None = None,
                description: str = "") -> FieldDef:
    """A decimal-number field."""
    return FieldDef(
        name=name, field_type='float', label=label, default=default,
        min_val=min_val, max_val=max_val, step=step,
        group=group, description=description,
    )


def bool_field(name: str, label: str, default: bool = False, *,
               group: str | None = None, description: str = "") -> FieldDef:
    """An on/off field."""
    return FieldDef(
        name=name, field_type='bool', label=label, default=default,
        group=group, description=description,
    )


def color_field(name: str, label: str, default: str = "#FFFFFF", *,
                group: str | None = None, description: str = "") -> FieldDef:
    """A colour field; the default is a hex string."""
    return FieldDef(
        name=name, field_type='color', label=label, default=default,
        group=group, description=description,
    )


def text_field(name: str, label: str, default: str = "", *,
               group: str | None = None, description: str = "") -> FieldDef:
    """A free-text field."""
    return FieldDef(
        name=name, field_type='text', label=label, default=default,
        group=group, description=description,
    )


def combo_field(name: str, label: str, options: list[str], default: str = "", *,
                group: str | None = None, description: str = "",
                option_labels: list[str] | None = None) -> FieldDef:
    """A field with fixed options."""
    return FieldDef(
        name=name, field_type='combo', label=label, default=default or (options[0] if options else ""),
        options=options, option_labels=option_labels or [], group=group,
        description=description,
    )


def file_field(name: str, label: str, default: str = "", *,
               file_filter: str = "All Files (*)", group: str | None = None,
               description: str = "") -> FieldDef:
    """A file path field."""
    return FieldDef(
        name=name, field_type='file', label=label, default=default,
        file_filter=file_filter, group=group, description=description,
    )
