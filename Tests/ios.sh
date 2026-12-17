set -euo pipefail
cd "$(dirname "$0")/.."
bundle=app.wiredict.ios
build=.build/ios/Exercise
mkdir -p Results/iOS
bash Tools/ios.sh exercise
device=""
cleanup() {
    if [[ -n "$device" ]]; then
        xcrun simctl shutdown "$device" >/dev/null 2>&1 || true
        xcrun simctl delete "$device"
        device=""
    fi
}
trap cleanup EXIT
runtime=$(xcrun simctl list runtimes --json | python3 -B -c 'import json,sys
rows=[r for r in json.load(sys.stdin)["runtimes"] if r["isAvailable"] and ".iOS-" in r["identifier"] and int(r["version"].split(".")[0])>=17]
print(max(rows,key=lambda r:tuple(map(int,r["version"].split("."))))["identifier"])')
run_case() {
    local phase="$1"
    local terminal="$2"
    local screen
    xcrun simctl launch "$device" "$bundle" --wire-exercise "$phase"
    for _ in {1..180}; do
        if [[ -f "$docs/exercise.log" ]]; then
            cp "$docs/exercise.log" "$results/exercise.log"
            if grep -q '^FAIL' "$docs/exercise.log"; then
                cat "$docs/exercise.log"
                xcrun simctl io "$device" screenshot "$results/failure.png"
                return 1
            fi
            if grep -q "^$terminal$" "$docs/exercise.log"; then return 0; fi
            screen=$(awk '/^SCREEN /{name=$2}END{print name}' "$docs/exercise.log")
            if [[ "$screen" =~ ^[a-z]+$ && ! -e "$docs/$screen.ok" ]]; then
                xcrun simctl io "$device" screenshot "$results/$screen.png"
                touch "$docs/$screen.ok"
            fi
        fi
        sleep 1
    done
    xcrun simctl io "$device" screenshot "$results/timeout.png"
    return 1
}
for family in iPhone iPad; do
    results="Results/iOS/$family"
    mkdir -p "$results"
    type=$(xcrun simctl list devices available --json | python3 -B -c 'import json,sys
devices=json.load(sys.stdin)["devices"][sys.argv[1]]
print(next(d["deviceTypeIdentifier"] for d in devices if d["name"].startswith(sys.argv[2])))' "$runtime" "$family")
    device=$(xcrun simctl create "WireDict-$family-$$" "$type" "$runtime")
    xcrun simctl boot "$device"
    xcrun simctl bootstatus "$device" -b
    xcrun simctl ui "$device" appearance light
    xcrun simctl install "$device" "$build/WireDict.app"
    docs="$(xcrun simctl get_app_container "$device" "$bundle" data)/Documents"
    mkdir -p "$docs"
    python3 -B Tests/fixtures.py "$docs/Provider"
    mkdir "$docs/Provider/Oxford"
    mv "$docs/Provider"/Harbor* "$docs/Provider/Oxford/"
    run_case --import IMPORT_COMPLETE
    xcrun simctl terminate "$device" "$bundle"
    mv "$docs/Provider" "$docs/Disconnected"
    xcrun simctl ui "$device" appearance dark
    run_case --offline OFFLINE_COMPLETE
    cat "$results/exercise.log"
    for shot in welcome library search reading offline; do test -s "$results/$shot.png"; done
    cleanup
done
