set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="/Library/Developer/CommandLineTools/usr/bin:/opt/homebrew/bin:/usr/bin:/bin"
python3 -B Tools/lint.py
swift-format lint --strict Sources/*.swift Tests/*.swift iOS/*.swift
clang-format --dry-run -Werror Sources/*.c Sources/*.h iOS/*.h
shellcheck -s bash Tools/*.sh Tests/*.sh
plutil -lint Resources/Info.plist iOS/Info.plist iOS/PrivacyInfo.xcprivacy WireDict.xcodeproj/project.pbxproj
