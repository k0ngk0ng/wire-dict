set -euo pipefail
cd "$(dirname "$0")/.."
account="$HOME"
export ROOT="$PWD"
export DEVELOPER_DIR=/Library/Developer/CommandLineTools
export SDKROOT="$DEVELOPER_DIR/SDKs/MacOSX.sdk"
export PATH="$DEVELOPER_DIR/usr/bin:/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin"
export HOME="$ROOT/.build/home" TMPDIR="$ROOT/.build/tmp/" CFFIXED_USER_HOME="$ROOT/.build/home" XDG_CACHE_HOME="$ROOT/.build/cache" CLANG_MODULE_CACHE_PATH="$ROOT/.build/modules" SWIFT_MODULECACHE_PATH="$ROOT/.build/modules" SWIFT_DRIVER_MODULE_CACHE_PATH="$ROOT/.build/modules"
export PYTHONDONTWRITEBYTECODE=1
mkdir -p "$HOME" "$TMPDIR" "$CLANG_MODULE_CACHE_PATH" "$XDG_CACHE_HOME"
swiftc -O -whole-module-optimization -sdk "$SDKROOT" -swift-version 5 -target arm64-apple-macos26.0 -module-cache-path "$CLANG_MODULE_CACHE_PATH" -import-objc-header Sources/Bridge.h -I /opt/homebrew/opt/lzo/include Sources/{Block,Archive,Index}.swift Tests/LibraryCheck.swift /opt/homebrew/opt/lzo/lib/liblzo2.a -lz -lsqlite3 -o .build/LibraryCheck
mkdir -p Results
if [[ "${1:-}" == --existing ]]; then
    HOME="$account" CFFIXED_USER_HOME="$account" .build/LibraryCheck --existing | tee Results/library.log
else
    run="$PWD/.build/scale-$$"
    trap 'python3 -B Tools/cleanup.py "scale-$$"' EXIT
    mkdir -p "$run"
    python3 -B Tests/scale.py "$run/Corpus"
    .build/LibraryCheck "$run" | tee Results/scale.log
fi
