set -euo pipefail
cd "$(dirname "$0")/.."
export ROOT="$PWD"
export DEVELOPER_DIR=/Library/Developer/CommandLineTools
export SDKROOT="$DEVELOPER_DIR/SDKs/MacOSX.sdk"
export PATH="$DEVELOPER_DIR/usr/bin:/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin"
export HOME="$ROOT/.build/home" TMPDIR="$ROOT/.build/tmp/" CFFIXED_USER_HOME="$ROOT/.build/home" XDG_CACHE_HOME="$ROOT/.build/cache" CLANG_MODULE_CACHE_PATH="$ROOT/.build/modules" SWIFT_MODULECACHE_PATH="$ROOT/.build/modules" SWIFT_DRIVER_MODULE_CACHE_PATH="$ROOT/.build/modules"
export PYTHONDONTWRITEBYTECODE=1
mkdir -p "$HOME" "$TMPDIR" "$CLANG_MODULE_CACHE_PATH" "$XDG_CACHE_HOME"
app="$ROOT/Release/WireDict.app"
flags=(-O -whole-module-optimization)
if [[ "${1:-release}" == test ]]; then
    app="$ROOT/.build/WireDict Tests.app"
    flags=(-Onone -D EXERCISE Tests/Exercise.swift Tests/HotkeyExercise.swift Tests/SyncExercise.swift)
fi
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
libs=/opt/homebrew/opt
includes=(-I "$libs/lzo/include" -I "$libs/libogg/include" -I "$libs/speex/include" -I "$libs/libvorbis/include")
export MACOSX_DEPLOYMENT_TARGET=26.0
clang -Werror -Wall -arch arm64 -isysroot "$SDKROOT" -O2 "${includes[@]}" -c Sources/Audio.c -o .build/Audio.o
swiftc -swift-version 5 -parse-as-library -target arm64-apple-macos26.0 -sdk "$SDKROOT" -module-cache-path "$CLANG_MODULE_CACHE_PATH" -import-objc-header Sources/Bridge.h "${includes[@]}" -module-name WireDict "${flags[@]}" Sources/*.swift .build/Audio.o "$libs/lzo/lib/liblzo2.a" "$libs/speex/lib/libspeex.a" "$libs/libvorbis/lib/libvorbisfile.a" "$libs/libvorbis/lib/libvorbis.a" "$libs/libogg/lib/libogg.a" -lz -lsqlite3 -o "$app/Contents/MacOS/WireDict"
cp Resources/Info.plist "$app/Contents/"
if [[ -n "${WIREDICT_VERSION:-}" ]]; then
    [[ "$WIREDICT_VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
    plutil -replace CFBundleShortVersionString -string "$WIREDICT_VERSION" "$app/Contents/Info.plist"
    plutil -replace CFBundleVersion -string "$WIREDICT_VERSION" "$app/Contents/Info.plist"
fi
if [[ "${1:-release}" == test ]]; then
    /usr/bin/plutil -replace CFBundleIdentifier -string app.wiredict.mac.tests "$app/Contents/Info.plist"
fi
for name in lzo libogg speex libvorbis; do
    cp "$libs/$name/COPYING" "$app/Contents/Resources/$name.txt"
done
cp LICENSE.txt "$app/Contents/Resources/"
cp Resources/*.icns "$app/Contents/Resources/"
codesign -s - --force --timestamp=none "$app"
codesign --verify --deep --strict "$app"
lipo -archs "$app/Contents/MacOS/WireDict"
otool -L "$app/Contents/MacOS/WireDict" > .build/dependencies.txt
if grep -E '/opt/homebrew|/usr/local|@rpath' .build/dependencies.txt; then exit 1; fi
echo "$app"
