#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/Gtree.app/Contents/MacOS build/Gtree.app/Contents/Resources .gtree/swift-cache
export CLANG_MODULE_CACHE_PATH="$PWD/.gtree/swift-cache"
export SWIFT_MODULE_CACHE_PATH="$PWD/.gtree/swift-cache"
export SWIFTPM_MODULECACHE_OVERRIDE="$PWD/.gtree/swift-cache"
swift build --disable-sandbox --cache-path "$PWD/.gtree/swiftpm/cache" --config-path "$PWD/.gtree/swiftpm/config" --security-path "$PWD/.gtree/swiftpm/security" -c release --product Gtree
bin_path="$(swift build --disable-sandbox --cache-path "$PWD/.gtree/swiftpm/cache" --config-path "$PWD/.gtree/swiftpm/config" --security-path "$PWD/.gtree/swiftpm/security" -c release --show-bin-path)"
cp "$bin_path/Gtree" build/Gtree.app/Contents/MacOS/Gtree
cp Packaging/Info.plist build/Gtree.app/Contents/Info.plist
cp Resources/AppIcon.icns Resources/AppIcon.png build/Gtree.app/Contents/Resources/
ditto "$bin_path/Gtree_Gtree.bundle" build/Gtree.app/Contents/Resources/Gtree_Gtree.bundle
ditto "$bin_path/SwiftTerm_SwiftTerm.bundle" build/Gtree.app/Contents/Resources/SwiftTerm_SwiftTerm.bundle
ditto Resources/ThirdParty build/Gtree.app/Contents/Resources/ThirdParty
signing_identity="${GTREE_SIGNING_IDENTITY:--}"
codesign --force --sign "$signing_identity" build/Gtree.app
codesign --verify --strict build/Gtree.app
echo "Built $PWD/build/Gtree.app"
