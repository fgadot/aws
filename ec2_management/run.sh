#!/bin/bash
set -e

SCRIPT_PATH="$0"
while [ -L "$SCRIPT_PATH" ]; do
    SCRIPT_DIR="$(cd -P "$(dirname "$SCRIPT_PATH")" >/dev/null 2>&1 && pwd)"
    SCRIPT_PATH="$(readlink "$SCRIPT_PATH")"
    if [[ "$SCRIPT_PATH" != /* ]]; then
        SCRIPT_PATH="$SCRIPT_DIR/$SCRIPT_PATH"
    fi
done

SCRIPT_DIR="$(cd -P "$(dirname "$SCRIPT_PATH")" >/dev/null 2>&1 && pwd)"
VENV_DIR="$SCRIPT_DIR/.venv"

# Detect Homebrew prefix regardless of Intel vs Apple Silicon
BREW_PREFIX="$(brew --prefix 2>/dev/null || echo "")"

# Find any suitable Python 3
PYTHON=""
for candidate in python3.13 python3.12 python3.11 python3.10 python3.14 python3; do
    if [ -n "$BREW_PREFIX" ] && [ -x "$BREW_PREFIX/bin/$candidate" ]; then
        PYTHON="$BREW_PREFIX/bin/$candidate"
        break
    elif command -v "$candidate" >/dev/null 2>&1; then
        PYTHON="$candidate"
        break
    fi
done

if [ -z "$PYTHON" ]; then
    echo "[setup] ERROR: No Python 3 found. Install one via: brew install python@3.12"
    exit 1
fi

# Recreate venv if missing or broken
if [ ! -f "$VENV_DIR/bin/python" ]; then
    echo "[setup] Creating virtual environment with $PYTHON..."
    rm -rf "$VENV_DIR"
    "$PYTHON" -m venv "$VENV_DIR"
fi

echo "[setup] Installing/updating requirements..."
"$VENV_DIR/bin/python" -m pip install --upgrade pip --quiet
"$VENV_DIR/bin/python" -m pip install -r "$SCRIPT_DIR/requirements.txt" --quiet

"$VENV_DIR/bin/python" "$SCRIPT_DIR/aws.py"
