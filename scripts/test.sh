#!/bin/bash
# Runs the unit tests with Swift Testing from the Command Line Tools (no Xcode needed).
# The plugin path is given by hand: without it, incremental builds lose the @Test macro.
set -euo pipefail
cd "$(dirname "$0")/.."
swift test -Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing "$@"
