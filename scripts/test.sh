#!/bin/sh
# Run the unit tests on a simulator. Pass a destination to override, e.g.
#   scripts/test.sh "platform=iOS Simulator,name=iPhone 17"
set -e
cd "$(dirname "$0")/.."
DEST="${1:-platform=iOS Simulator,name=iPad Air 11-inch (M4)}"
xcodebuild test -project Atlas.xcodeproj -scheme Atlas -destination "$DEST" -quiet
