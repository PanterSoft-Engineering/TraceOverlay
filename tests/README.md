# Test Suite Documentation

## Overview

This directory contains the test suite for TraceOverlay, the Python backend behind the Flutter app.

## Running Tests

### Prerequisites

Install development dependencies:
```bash
pip install -r requirements-dev.txt
```

### Run All Tests
```bash
pytest tests/ -v
```

### Run Unit Tests Only
```bash
pytest tests/unit/ -v
```

### Run with Coverage
```bash
pytest tests/ --cov=src --cov-report=html
# Open htmlcov/index.html in browser to view coverage report
```

### Run Specific Test File
```bash
pytest tests/unit/test_bridge.py -v
```

### Run Specific Test
```bash
pytest tests/unit/test_bridge.py::test_signal_to_variable_name -v
```

## Test Structure

```
tests/
├── __init__.py
├── conftest.py              # Puts src/ on sys.path
└── unit/                    # Unit tests
    ├── test_bridge.py
    ├── test_bridge_process.py
    ├── test_course_gradient.py
    ├── test_course_lap_tracker.py
    ├── test_course_projection.py
    ├── test_field_types.py
    ├── test_hardware_encoder.py
    └── test_widget_presets.py
```

## Important Notes

### Mocking

Many tests use `unittest.mock` to mock:
- File system operations
- UI components
- External dependencies (asammdf, etc.)
- Complex object interactions

### Test Isolation

Each test should:
- Clean up global state in `teardown_method`
- Not depend on other tests
- Use fixtures for shared data

## Coverage Goals

- Core modules: >80% coverage
- Critical paths: >90% coverage
- UI components: >60% coverage (due to complexity)

## Troubleshooting

### Import Errors

If you see import errors:
- Ensure you're running from the project root
- Check that `src/` is in the Python path
- Verify virtual environment is activated

### Test Failures

- Run tests with `-v` for verbose output
- Use `--tb=short` for shorter tracebacks
- Check that all dependencies are installed

## CI/CD

Tests run automatically on:
- Push to `main` or `develop` branches
- Pull requests to `main` or `develop`

See `.github/workflows/ci.yml` for CI configuration.

