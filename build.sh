#!/bin/bash
# ──────────────────────────────────────────────────────────────────────────────
# build.sh  —  DuyLocIosCheat Theos build script for Replit Linux environment
# Usage: bash build.sh          → compile + sign
#        bash build.sh package  → compile + sign + .deb
#        bash build.sh clean    → clean build artifacts
# ──────────────────────────────────────────────────────────────────────────────

set -e

export THEOS=/home/runner/theos
export PATH="/home/runner/.local/bin:$PATH"

TARGET="${1:-all}"

echo "=== DuyLocIosCheat Build Script ==="
echo "THEOS : $THEOS"
echo "TARGET: $TARGET"
echo ""

# Verify toolchain
for t in ios-clang ios-clang++ lipo fakeroot perl; do
    if ! command -v $t &>/dev/null; then
        echo "[ERR] Missing tool: $t — run setup first"
        exit 1
    fi
done

make $TARGET
