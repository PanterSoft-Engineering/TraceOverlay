# Tests

Python tests for the backend (`src/`). The Flutter UI has its own tests in `app/test/`.

```bash
make test        # pytest with coverage (settings in pytest.ini), report in htmlcov/
make ui_test     # Dart tests
.venv/bin/python -m pytest tests/unit/test_bridge.py::test_signal_to_variable_name   # one test
```

```
tests/
├── conftest.py              # Puts src/ on sys.path
└── unit/
    ├── test_bridge.py
    ├── test_bridge_process.py
    ├── test_course_gradient.py
    ├── test_course_lap_tracker.py
    ├── test_course_projection.py
    ├── test_field_types.py
    ├── test_hardware_encoder.py
    ├── test_l10n.py         # every catalog translates the widget schema
    ├── test_symbols.py      # every shipped symbol has a source and license
    └── test_widget_presets.py
```

CI (`.github/workflows/release.yml`) runs both suites on every push to `main` and on pull requests.
