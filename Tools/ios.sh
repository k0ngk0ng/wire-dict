set -euo pipefail
cd "$(dirname "$0")/.."
export ROOT="$PWD"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
export HOME="$ROOT/.build/home" CFFIXED_USER_HOME="$ROOT/.build/home" TMPDIR="$ROOT/.build/tmp/" XDG_CACHE_HOME="$ROOT/.build/cache"
export CLANG_MODULE_CACHE_PATH="$ROOT/.build/modules"
base="$ROOT/.build/ios"
mkdir -p "$base" "$HOME" "$TMPDIR" "$XDG_CACHE_HOME" "$CLANG_MODULE_CACHE_PATH" Results/iOS Release
build() {
    local variant="$1" sdk="$2" destination="$3"
    local options=(CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO)
    if [[ "$sdk" = iphonesimulator ]]; then
        options=(CODE_SIGNING_ALLOWED=YES CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY=-)
    fi
    if [[ "$variant" = Exercise ]]; then
        options+=(SWIFT_ACTIVE_COMPILATION_CONDITIONS=WIRE_IOS_TESTS)
    fi
    if [[ -n "${WIREDICT_VERSION:-}" ]]; then
        [[ "$WIREDICT_VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
        options+=(MARKETING_VERSION="$WIREDICT_VERSION")
    fi
    if ! xcodebuild -project WireDict.xcodeproj -scheme WireDict -configuration Release -sdk "$sdk" \
        -destination "$destination" -derivedDataPath "$base/${variant}Data" \
        -clonedSourcePackagesDirPath "$base/Packages" -skipPackageUpdates \
        CONFIGURATION_BUILD_DIR="$base/$variant" ARCHS=arm64 "${options[@]}" build > "$base/$variant.log" 2>&1; then
        tail -80 "$base/$variant.log"
        return 1
    fi
    local app="$base/$variant/WireDict.app"
    local archive
    local version
    version=$(plutil -extract CFBundleShortVersionString raw "$app/Info.plist")
    test "$(plutil -extract CFBundleIdentifier raw "$app/Info.plist")" = app.wiredict.ios
    test "$(xcrun lipo -archs "$app/WireDict")" = arm64
    test -s "$app/Assets.car"
    xcrun vtool -show-build "$app/WireDict" | tee "Results/iOS/$variant.log"
    if [[ "$sdk" = iphoneos ]]; then
        grep -Eq 'platform IOS$' "Results/iOS/$variant.log"
        archive="WireDict-$version-iOS-unsigned.ipa"
        ditto "$app" "$base/Payload/WireDict.app"
        ditto -c -k --keepParent --norsrc "$base/Payload" "$ROOT/Release/$archive"
    else
        grep -q "platform IOSSIMULATOR" "Results/iOS/$variant.log"
        codesign --force --sign - --timestamp=none "$app"
        codesign --verify --deep --strict "$app"
        if [[ "$variant" = Exercise ]]; then return 0; fi
        archive="WireDict-$version-iOS-simulator-arm64.zip"
        ditto -c -k --keepParent --norsrc "$app" "$ROOT/Release/$archive"
    fi
    (cd Release && unzip -tq "$archive" && shasum -a 256 "$archive" > "$archive.sha256" && shasum -a 256 -c "$archive.sha256")
}
case "${1:-all}" in
    all) build Device iphoneos 'generic/platform=iOS'; build Simulator iphonesimulator 'generic/platform=iOS Simulator' ;;
    device) build Device iphoneos 'generic/platform=iOS' ;;
    simulator) build Simulator iphonesimulator 'generic/platform=iOS Simulator' ;;
    exercise) build Exercise iphonesimulator 'generic/platform=iOS Simulator' ;;
    *) exit 2 ;;
esac
