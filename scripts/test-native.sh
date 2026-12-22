#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .gtree/swift-cache
export CLANG_MODULE_CACHE_PATH="$PWD/.gtree/swift-cache"
export SWIFT_MODULE_CACHE_PATH="$PWD/.gtree/swift-cache"
export SWIFTPM_MODULECACHE_OVERRIDE="$PWD/.gtree/swift-cache"

# Standalone Command Line Tools ship Swift Testing in a developer framework.
# Xcode supplies its own test framework search paths automatically.
developer_dir="$(xcode-select -p)"
testing_frameworks="$developer_dir/Library/Developer/Frameworks"
testing_flags=()
if [[ -d "$testing_frameworks/Testing.framework" ]]; then
  testing_flags=(-Xswiftc -F -Xswiftc "$testing_frameworks" -Xlinker -F -Xlinker "$testing_frameworks" -Xlinker -rpath -Xlinker "$testing_frameworks" -Xlinker -rpath -Xlinker "$developer_dir/Library/Developer/usr/lib" -Xswiftc -plugin-path -Xswiftc "$developer_dir/usr/lib/swift/host/plugins/testing")
fi
swift test --disable-xctest --disable-sandbox --cache-path "$PWD/.gtree/swiftpm/cache" --config-path "$PWD/.gtree/swiftpm/config" --security-path "$PWD/.gtree/swiftpm/security" "${testing_flags[@]}"
