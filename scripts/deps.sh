#!/usr/bin/env bash
# Installs everything TraceOverlay needs on macOS / Linux: the Python venv,
# FFmpeg, the desktop toolchain (Xcode + CocoaPods / GTK + clang) and Flutter.
# Safe to re-run: every step checks first and only installs what is missing.
#
#   bash scripts/deps.sh [--python-only]

set -euo pipefail
cd "$(dirname "$0")/.."

OS=$(uname -s)
FLUTTER_HOME="$HOME/develop/flutter"
PYTHON_CANDIDATES=(python3.13 python3.12 python3.11 python3)

step() { printf '\n\033[36m==> %s\033[0m\n' "$*"; }
ok()   { printf '    \033[32m%s\033[0m\n' "$*"; }
warn() { printf '    \033[33m%s\033[0m\n' "$*"; }
fail() { printf '\n\033[31mERROR: %s\033[0m\n' "$*"; exit 1; }
have() { command -v "$1" >/dev/null 2>&1; }

# pkg_install <brew formula> <apt packages...>
pkg_install() {
    local formula=$1; shift
    if [ "$OS" = Darwin ]; then
        have brew || fail "Homebrew is missing. Install it from https://brew.sh and re-run."
        brew install "$formula"
    elif have apt-get; then
        sudo apt-get update -qq
        sudo apt-get install -y "$@"
    else
        fail "no supported package manager found; install manually: $*"
    fi
}

# --- Python ------------------------------------------------------------------

install_requirements() { .venv/bin/python -m pip install --disable-pip-version-check -r requirements-dev.txt; }
venv_ok() { [ -x .venv/bin/python ] && .venv/bin/python -c "import numpy, asammdf, cv2, pytest" 2>/dev/null; }

find_python() {
    local c
    for c in "${PYTHON_CANDIDATES[@]}"; do
        if have "$c"; then echo "$c"; return; fi
    done
}

step "Python environment (.venv)"
venv_ready=false
if [ -x .venv/bin/python ]; then
    if install_requirements && venv_ok; then
        venv_ready=true
    else
        warn ".venv is broken, recreating it"
        rm -rf .venv
    fi
fi
if [ "$venv_ready" = false ]; then
    py=$(find_python)
    if [ -z "$py" ]; then
        warn "no Python found, installing it"
        pkg_install python@3.13 python3 python3-venv python3-pip
        py=$(find_python)
        [ -n "$py" ] || fail "could not install Python"
    fi
    if ! "$py" -m venv .venv; then
        # Debian/Ubuntu ship venv support as a separate package.
        rm -rf .venv
        pkg_install python@3.13 python3-venv
        "$py" -m venv .venv
    fi
    install_requirements && venv_ok || fail "installing the Python requirements failed (see above)"
fi
ok "ready ($(.venv/bin/python --version))"

[ "${1:-}" = "--python-only" ] && exit 0

# --- FFmpeg (video export) ---------------------------------------------------

step "FFmpeg"
if have ffmpeg; then ok "found"; else pkg_install ffmpeg ffmpeg && ok "installed"; fi

# --- Desktop toolchain -------------------------------------------------------

if [ "$OS" = Darwin ]; then
    step "Xcode"
    if xcodebuild -version >/dev/null 2>&1; then
        ok "found"
    elif [ -d /Applications/Xcode.app ]; then
        warn "selecting /Applications/Xcode.app (asks for your password)"
        sudo xcode-select -s /Applications/Xcode.app/Contents/Developer
        sudo xcodebuild -runFirstLaunch
    else
        warn "Xcode is required for macOS builds and can only be installed from the App Store."
        open "macappstore://apps.apple.com/app/id497799835" || true
        fail "install Xcode, open it once, then re-run make deps"
    fi

    step "CocoaPods"
    if have pod; then ok "found"; else pkg_install cocoapods && ok "installed"; fi
else
    step "Linux desktop build packages"
    # Flutter's Linux toolchain plus libmpv for media_kit (video playback).
    pkgs=(curl git unzip xz-utils zip clang cmake ninja-build pkg-config libgtk-3-dev liblzma-dev libmpv-dev mpv)
    if have dpkg; then
        missing=()
        for p in "${pkgs[@]}"; do dpkg -s "$p" >/dev/null 2>&1 || missing+=("$p"); done
        if [ ${#missing[@]} -eq 0 ]; then ok "found"; else pkg_install - "${missing[@]}"; fi
    else
        warn "not a Debian-based system; make sure these (or equivalents) are installed: ${pkgs[*]}"
    fi
fi

# --- Flutter SDK -------------------------------------------------------------

step "Flutter SDK"
if have flutter; then
    FLUTTER=$(command -v flutter)
    ok "found ($FLUTTER)"
else
    if [ ! -x "$FLUTTER_HOME/bin/flutter" ]; then
        have git || pkg_install git git
        warn "cloning Flutter (stable) into $FLUTTER_HOME"
        mkdir -p "$(dirname "$FLUTTER_HOME")"
        git clone -b stable https://github.com/flutter/flutter.git "$FLUTTER_HOME"
    fi
    case "${SHELL:-}" in
        */zsh)  rc="$HOME/.zshrc" ;;
        */bash) rc="$HOME/.bashrc" ;;
        *)      rc="$HOME/.profile" ;;
    esac
    line='export PATH="$HOME/develop/flutter/bin:$PATH"'
    if ! grep -qsF "$line" "$rc"; then
        printf '\n# Flutter SDK (added by TraceOverlay make deps)\n%s\n' "$line" >> "$rc"
        ok "added Flutter to PATH in $rc (takes effect in new terminals)"
    fi
    FLUTTER="$FLUTTER_HOME/bin/flutter"
fi

step "Flutter packages"
(cd app && "$FLUTTER" pub get) || fail "flutter pub get failed"

step "flutter doctor"
"$FLUTTER" doctor || true

printf '\n\033[32mDone. Start the app with: make run\033[0m\n'
