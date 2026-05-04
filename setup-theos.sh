#!/usr/bin/env bash
set -e

echo "=== Theos Environment Setup ==="
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
THEOS_DIR="$SCRIPT_DIR/theos"

# Step 1: Clone Theos if not already present
if [ ! -d "$THEOS_DIR/.git" ]; then
    echo "[1/3] Cloning Theos..."
    git clone --recursive https://github.com/theos/theos.git "$THEOS_DIR"
else
    echo "[1/3] Theos already cloned. Updating submodules..."
    cd "$THEOS_DIR"
    git submodule update --init --recursive
    cd "$SCRIPT_DIR"
fi

# Step 2: Create sdks directory
mkdir -p "$THEOS_DIR/sdks"

# Step 3: Download iOS 14.5 SDK
SDK_DIR="$THEOS_DIR/sdks/iPhoneOS14.5.sdk"
if [ -d "$SDK_DIR" ]; then
    echo "[2/3] iOS 14.5 SDK already exists, skipping download."
else
    echo "[2/3] Downloading iOS 14.5 SDK from theos/sdks releases..."
    SDK_URL="https://github.com/theos/sdks/releases/download/master-146e41f/iPhoneOS14.5.sdk.tar.xz"
    TMP_FILE="/tmp/iPhoneOS14.5.sdk.tar.xz"

    curl -L --fail --retry 3 --retry-delay 5 -o "$TMP_FILE" "$SDK_URL"
    echo "    Extracting SDK..."
    tar -xJf "$TMP_FILE" -C "$THEOS_DIR/sdks/"
    rm -f "$TMP_FILE"
    echo "    SDK extracted to $SDK_DIR"
fi

# Step 4: Create .git marker files required by Theos vendor check
echo "[3/3] Creating vendor .git markers..."
touch "$THEOS_DIR/vendor/include/.git"
touch "$THEOS_DIR/vendor/lib/.git"

echo "[4/4] Environment ready."

echo ""
echo "=== Setup Complete ==="
echo "THEOS=$THEOS_DIR"
echo ""
echo "To activate environment in your shell, run:"
echo "  source .bashrc-theos"
echo ""
echo "Then to build the tweak:"
echo "  make package"
echo ""

# List available SDKs
echo "Available SDKs:"
ls "$THEOS_DIR/sdks/" 2>/dev/null || echo "(none)"
