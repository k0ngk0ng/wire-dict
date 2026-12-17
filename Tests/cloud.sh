set -euo pipefail
cd "$(dirname "$0")/.."
export ROOT="$PWD" DEVELOPER_DIR=/Library/Developer/CommandLineTools
export SDKROOT="$DEVELOPER_DIR/SDKs/MacOSX.sdk"
export PATH="$DEVELOPER_DIR/usr/bin:/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin"
export HOME="$ROOT/.build/home" TMPDIR="$ROOT/.build/tmp/" CFFIXED_USER_HOME="$ROOT/.build/home" CLANG_MODULE_CACHE_PATH="$ROOT/.build/modules"
mkdir -p "$HOME" "$TMPDIR" "$CLANG_MODULE_CACHE_PATH" Results
run="$PWD/.build/cloud-$$"
mkdir "$run"
trap 'python3 -B Tools/cleanup.py "cloud-$$"' EXIT
python3 -B Tests/fixtures.py "$run/Provider"
(cd "$run/Provider" && find . -type f -exec shasum -a 256 {} + > ../before.sha256)
swiftc -swift-version 5 -D PORTABLE_LZO -sdk "$SDKROOT" -module-cache-path "$CLANG_MODULE_CACHE_PATH" -import-objc-header iOS/Bridge.h Sources/{Block,Archive,Index}.swift iOS/LZO.swift Sources/FileImport.swift Tests/CloudExercise.swift -lz -lsqlite3 -o "$run/check"
"$run/check" "$run" | tee Results/cloud.log
(cd "$run/Offline" && shasum -a 256 -c ../before.sha256) >> Results/cloud.log
grep -q 'COMPLETE' Results/cloud.log
