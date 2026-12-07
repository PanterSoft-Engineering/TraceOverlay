# Makefile for building and Running the TraceOverlay Application
# Works on macOS, Linux and Windows (GNU make; on Windows recipes run in cmd.exe).

ifeq ($(OS),Windows_NT)
    SHELL := cmd.exe
    # Default Python interpreter (can be overridden by environment)
    PYTHON ?= python
    VENV_PY := .venv\Scripts\python.exe
    FLUTTER_DEVICE ?= windows
    DEPS := powershell -NoProfile -ExecutionPolicy Bypass -File scripts\deps.ps1
    DEPS_PYTHON_ONLY := -PythonOnly
    # Use flutter from PATH, else the SDK `make deps` installs.
    ifeq ($(shell where flutter 2>nul),)
        FLUTTER := "$(USERPROFILE)\develop\flutter\bin\flutter.bat"
        DART := "$(USERPROFILE)\develop\flutter\bin\dart.bat"
    else
        FLUTTER := flutter
        DART := dart
    endif
else
    SHELL := /bin/bash
    # Using python3 ensures we don't try to execute the script file directly.
    PYTHON ?= python3
    VENV_PY := .venv/bin/python
    ifeq ($(shell uname -s),Darwin)
        FLUTTER_DEVICE ?= macos
    else
        FLUTTER_DEVICE ?= linux
    endif
    DEPS := bash scripts/deps.sh
    DEPS_PYTHON_ONLY := --python-only
    # Use flutter from PATH, else the SDK `make deps` installs.
    FLUTTER := $(shell command -v flutter 2>/dev/null || echo "$(HOME)/develop/flutter/bin/flutter")
    DART := $(shell command -v dart 2>/dev/null || echo "$(HOME)/develop/flutter/bin/dart")
endif

.PHONY: help
help: ## Show this help
	@$(PYTHON) -c "import re,sys; [print('  {:<20} {}'.format(*m.groups())) for l in open(sys.argv[1]) for m in [re.match(r'^([a-zA-Z_-]+):.*## (.*)', l)] if m]" $(firstword $(MAKEFILE_LIST))

.PHONY: deps
deps: ## Install everything needed (Python venv, FFmpeg, C++ toolchain, Flutter)
	$(DEPS)

.PHONY: setup
setup: ## Create .venv and install the Python requirements only
	$(DEPS) $(DEPS_PYTHON_ONLY)

.PHONY: run
run: ## Run the TraceOverlay application (Flutter desktop UI, spawns src/bridge.py)
	cd app && $(FLUTTER) run -d $(FLUTTER_DEVICE)

.PHONY: run_release
run_release: ## Run it compiled (debug builds paint several times slower)
	cd app && $(FLUTTER) run -d $(FLUTTER_DEVICE) --release

.PHONY: run_prepare_video
run_prepare_video: ## Join clips: make run_prepare_video ARGS="out.mp4 a.mp4 b.mp4"
	$(VENV_PY) src/prepare_video.py $(ARGS)

.PHONY: test
test: ## Run the full test suite (headless)
	$(VENV_PY) -m pytest

# --- Flutter UI ------------------------------------------------------------

.PHONY: ui_test
ui_test: ## Run the Dart unit tests
	cd app && $(FLUTTER) test

.PHONY: bench
bench: ## Performance benchmark: bridge calls, overlay frame, export pipe
	$(VENV_PY) benchmark/bench_bridge.py
	cd app && $(FLUTTER) test benchmark/

.PHONY: ui_smoke
ui_smoke: ## Drive the Python bridge from Dart against a real MF4
	$(DART) run app/tool/smoke.dart

.PHONY: ui_build
ui_build: ## Build the release desktop bundle
	cd app && $(FLUTTER) build $(FLUTTER_DEVICE) --release

.PHONY: package
package: ## Build this machine's installer into dist/ (VERSION=1.2.3); CI does it per platform on tags
	$(VENV_PY) -m pip install -q pyinstaller imageio-ffmpeg
	$(VENV_PY) ci/package.py $(or $(VERSION),0.0.0)
