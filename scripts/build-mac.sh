#!/usr/bin/env bash
# Builds the Mac app and opens it. No Apple developer account needed.
#
#   scripts/build-mac.sh           build, then open the app
#   scripts/build-mac.sh --watch   also pull new commits on this branch and rebuild, until Ctrl-C
#
# The full log goes to build/mac.log and a short summary to build/mac-summary.txt.
set -uo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
app=build/dd/Build/Products/Debug/SmartTube.app

if [[ -z "${DEVELOPER_DIR:-}" && "$(xcode-select -p 2>/dev/null)" != *.app/* ]]; then
  export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi

build() {
  echo "Building $(git rev-parse --short HEAD)..."
  if xcodebuild build -workspace SmartTube.xcworkspace -scheme SmartTube -configuration Debug \
    -destination "platform=macOS" -derivedDataPath build/dd >build/mac.log 2>&1; then
    result=succeeded
  else
    result=failed
  fi
  {
    echo "commit $(git rev-parse --short HEAD): build $result, $(date '+%H:%M:%S')"
    xcodebuild -version | tr '\n' ' '; echo
    grep -E "error:|warning: .*Views/Mac" build/mac.log | sort -u | head -80
  } >build/mac-summary.txt
  cat build/mac-summary.txt
  [[ $result == succeeded ]]
}

launch() {
  pkill -f "$PWD/$app/Contents/MacOS/" && sleep 1
  open "$app"
}

build && launch
status=$?
[[ "${1:-}" == --watch ]] || exit $status

echo "Watching for new commits. Press Ctrl-C to stop."
while sleep 10; do
  old=$(git rev-parse HEAD)
  git pull --ff-only --quiet || continue
  [[ "$(git rev-parse HEAD)" == "$old" ]] || { build && launch; }
done
