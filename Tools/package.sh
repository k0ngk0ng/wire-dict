set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="/Library/Developer/CommandLineTools/usr/bin:/opt/homebrew/bin:/usr/bin:/bin"
mkdir -p Results .build
app="Release/WireDict.app"
binary="$app/Contents/MacOS/WireDict"
version="$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")"
archive="WireDict-$version-arm64.zip"
test "$(plutil -extract CFBundleDisplayName raw "$app/Contents/Info.plist")" = WireDict
test "$(lipo -archs "$binary")" = arm64
codesign --verify --deep --strict "$app"
otool -L "$binary" | tail -n +2 > Results/dependencies.log
if grep -Ev '^[[:space:]]+/(System/Library|usr/lib)/' Results/dependencies.log; then exit 1; fi
ditto -c -k --keepParent --norsrc "$app" "Release/$archive"
(cd Release && shasum -a 256 "$archive" > "$archive.sha256" && shasum -a 256 -c "$archive.sha256")
test ! -e .build/verify
mkdir .build/verify
trap 'python3 -B Tools/cleanup.py verify' EXIT
ditto -x -k "Release/$archive" .build/verify
codesign --verify --deep --strict .build/verify/WireDict.app
cmp "$binary" .build/verify/WireDict.app/Contents/MacOS/WireDict
source_name="WireDict-$version-source.zip"
mkdir -p .build/verify/wire-dict
for folder in Sources Resources Tests Tools .github/workflows; do
    mkdir -p ".build/verify/wire-dict/$folder"
    for file in "$folder"/*; do
        case "$file" in
            *.swift|*.c|*.h|*.sh|*.py|Tests/acceptance.md|*.icns|*.plist|*.yml)
                test ! -L "$file"
                cp "$file" ".build/verify/wire-dict/$folder/"
                ;;
        esac
    done
done
mkdir -p .build/verify/wire-dict/iOS .build/verify/wire-dict/WireDict.xcodeproj/xcshareddata/xcschemes
cp iOS/*.swift iOS/*.h iOS/*.plist iOS/*.xcprivacy .build/verify/wire-dict/iOS/
ditto --norsrc iOS/Assets.xcassets .build/verify/wire-dict/iOS/Assets.xcassets
cp WireDict.xcodeproj/project.pbxproj .build/verify/wire-dict/WireDict.xcodeproj/
cp WireDict.xcodeproj/xcshareddata/xcschemes/WireDict.xcscheme .build/verify/wire-dict/WireDict.xcodeproj/xcshareddata/xcschemes/
mkdir -p .build/verify/wire-dict/docs
cp docs/preview.png .build/verify/wire-dict/docs/
cp .gitignore .swift-format .clang-format README.md LICENSE.txt .build/verify/wire-dict/
cp "$app/Contents/Info.plist" .build/verify/wire-dict/Resources/Info.plist
ditto -c -k --keepParent --norsrc .build/verify/wire-dict "Release/$source_name"
(cd Release && shasum -a 256 "$source_name" > "$source_name.sha256" && shasum -a 256 -c "$source_name.sha256")
unzip -tq "Release/$source_name"
{
    file "$binary"
    codesign -dv --verbose=2 .build/verify/WireDict.app 2>&1 | grep -E '^(Identifier=|Format=|Signature=|TeamIdentifier=|CodeDirectory )'
    cat "Release/$archive.sha256" "Release/$source_name.sha256"
    printf '%s\n' 'Verified archive, executable, code signature and system libraries'
} | tee Results/package.log
