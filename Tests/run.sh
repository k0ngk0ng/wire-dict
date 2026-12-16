set -euo pipefail
cd "$(dirname "$0")/.."
export PYTHONDONTWRITEBYTECODE=1
run="$PWD/.build/ui-$$"
mkdir -p "$run" Results
trap 'python3 -B Tools/cleanup.py "ui-$$"' EXIT
python3 -B Tests/fixtures.py "$run/sample"
(cd "$run" && find sample -type f -exec shasum -a 256 {} + > before.sha256)
bash Tools/build.sh test
binary="$PWD/.build/WireDict Tests.app/Contents/MacOS/WireDict"
export WIREDICT_EXERCISE="$run"
"$binary" 2>&1 | tee "$run/import.log"
(cd "$run" && shasum -a 256 -c before.sha256 > source-check.log)
mv "$run/sample" "$run/disconnected"
"$binary" --offline 2>&1 | tee "$run/offline.log"
for name in reading dark popup library hotkeys; do test -s "$run/$name.png"; done
grep -q 'COMPLETE' "$run/import.log"
grep -q 'COMPLETE' "$run/offline.log"
cp "$run/"*.png "$run/source-check.log" "$run/before.sha256" Results/
grep -E '^(PASS|COMPLETE)' "$run/import.log" > Results/import.log
grep -E '^(PASS|COMPLETE)' "$run/offline.log" > Results/offline.log
echo "测试结果已保存到 Results"
