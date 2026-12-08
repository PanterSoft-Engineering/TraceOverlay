"""bridge.process(): user code over the loaded channels."""
import os
import sys

import numpy as np
import pytest

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "..", "src"))
import bridge  # noqa: E402


@pytest.fixture
def loaded():
    bridge._signals.clear()
    bridge._signals["Vehicle Speed"] = (np.linspace(0, 10, 101), np.linspace(0, 50, 101))
    bridge._signals["RPM"] = (np.linspace(0, 10, 11), np.full(11, 3000.0))
    yield
    bridge._signals.clear()


def _v(result, name):
    return np.frombuffer(bytes(result["outputs"][name]), dtype=np.float32)


def test_runs_on_densest_channel(loaded):
    r = bridge.process("kmh = vehicle_speed * 3.6")
    assert r["count"] == 101  # RPM's 11 samples must not decide the time base
    assert _v(r, "kmh")[-1] == pytest.approx(180.0)


def test_resamples_other_channels(loaded):
    r = bridge.process("load = vehicle_speed + rpm")
    assert _v(r, "load")[0] == pytest.approx(3000.0)


def test_several_outputs_and_no_inputs_echoed(loaded):
    r = bridge.process("a = vehicle_speed * 2\nb = vehicle_speed - 1")
    assert set(r["outputs"]) == {"a", "b"}


def test_scalars_and_intermediates_are_not_channels(loaded):
    r = bridge.process("factor = 3.6\nkmh = vehicle_speed * factor")
    assert set(r["outputs"]) == {"kmh"}


def test_unknown_channel_is_an_error(loaded):
    with pytest.raises(ValueError):
        bridge.process("out = nothing_here * 2")


def test_output_without_array_is_an_error(loaded):
    with pytest.raises(ValueError):
        bridge.process("out = vehicle_speed.mean()")


def test_syntax_error_quotes_the_line(loaded):
    with pytest.raises(SyntaxError) as e:
        bridge.process("out = vehicle_speed\nif (vehicle_speed >0)\n")
    assert "Line 2" in str(e.value)
    assert "if (vehicle_speed >0)" in str(e.value)


def test_per_sample_if_points_at_np_where(loaded):
    with pytest.raises(ValueError, match="np.where"):
        bridge.process("if vehicle_speed > 0:\n    out = vehicle_speed\n")


def test_a_bare_expression_is_the_output(loaded):
    """A field's snippet is the expression for that field, nothing more."""
    r = bridge.process("vehicle_speed * 3.6")
    assert list(r["outputs"]) == ["output"]
    assert _v(r, "output")[-1] == pytest.approx(180.0)


def test_the_last_assignment_is_what_a_field_takes(loaded):
    r = bridge.process("a = vehicle_speed * 2\nkmh = a * 1.8")
    assert list(r["outputs"])[-1] == "kmh"


def test_a_user_error_carries_its_template_for_translation(loaded):
    """The UI translates the template (assets/l10n) and fills in the values."""
    from tests.unit.test_bridge import call
    r = call("process", code="out = vehicle_speed\nif (x\n")
    assert r["ok"] is False
    assert r["error_key"] == "Line {line}: {msg}\n    {source}"
    assert r["error_args"]["line"] == "2"
