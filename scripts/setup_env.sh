#!/usr/bin/env bash
#
# Prepare a Linux/macOS build environment for the FFBE localization scripts.
# Creates .venv/, installs Python dependencies, and checks Java + bundled tools.
#
# Usage:
#   ./setup_env.sh            # create/update .venv and verify tools
#   PYTHON=python3.12 ./setup_env.sh
#
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
PYTHON_BIN="${PYTHON:-python3}"

info() { echo "[setup] $*"; }
warn() { echo "[setup][warn] $*" >&2; }
die()  { echo "[setup][error] $*" >&2; exit 1; }

command -v "$PYTHON_BIN" >/dev/null 2>&1 || die "Python not found: $PYTHON_BIN"
"$PYTHON_BIN" -c 'import sys; sys.exit(0 if sys.version_info >= (3, 10) else 1)' \
    || die "Python 3.10+ is required (current: $("$PYTHON_BIN" --version 2>&1))"
info "Python: $("$PYTHON_BIN" --version 2>&1)"

if [[ ! -d "$ROOT/.venv" ]]; then
    info "Creating virtual environment: $ROOT/.venv"
    "$PYTHON_BIN" -m venv "$ROOT/.venv"
fi

info "Installing Python requirements"
"$ROOT/.venv/bin/python" -m pip install --quiet --upgrade pip
"$ROOT/.venv/bin/python" -m pip install --quiet -r "$SCRIPT_DIR/requirements.txt"
"$ROOT/.venv/bin/python" -c 'import cryptography; print("[setup] cryptography", cryptography.__version__)'

missing=0
if command -v java >/dev/null 2>&1; then
    info "Java: $(java -version 2>&1 | head -n 1)"
else
    warn "java not found in PATH (required for apktool / uber-apk-signer)"; missing=1
fi
if command -v keytool >/dev/null 2>&1; then
    info "keytool: $(command -v keytool)"
else
    warn "keytool not found in PATH (required to generate the signing keystore)"; missing=1
fi

for tool in apktool.jar uber-apk-signer.jar; do
    if [[ -f "$SCRIPT_DIR/tools/$tool" ]]; then
        info "Found tools/$tool"
    else
        warn "Missing scripts/tools/$tool"; missing=1
    fi
done

avail_kb=$(df -Pk "$ROOT" | awk 'NR==2 {print $4}')
avail_gb=$((avail_kb / 1024 / 1024))
info "Free disk space at $ROOT: ${avail_gb} GB"
info "Reference sizes: data packs ~21.6 GB download / ~22.9 GB installed;"
info "                 full build also needs work/ and release_repack/ (allow >= 60 GB)."

if (( missing != 0 )); then
    die "Environment is incomplete. Install the missing tools and re-run."
fi

info "Environment ready. Run: ./build_all.sh"
