#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ $# -gt 1 || (${1:-} != "" && ${1:-} != "--install") ]]; then
    echo "Usage: $0 [--install]" >&2
    exit 2
fi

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

if [[ ${1:-} == "--install" ]]; then
    install_directory="/Applications"
    destination="$install_directory/Gtree.app"
    source_bundle="$PWD/build/Gtree.app"
    bundle_id="dev.gtree.workspace"
    if [[ -e "$destination" || -L "$destination" ]]; then
        if [[ -L "$destination" || ! -d "$destination" ]] ||
            [[ "$(plutil -extract CFBundleIdentifier raw -o - "$destination/Contents/Info.plist" 2>/dev/null || true)" != "$bundle_id" ]]; then
            echo "Refusing to replace an unrelated application at $destination." >&2
            exit 1
        fi
    fi

    # Stage and verify the complete bundle on the destination volume before
    # replacing the installed app. Keep the previous copy until verification.
    lock="$install_directory/.gtree-install.lock"
    if ! mkdir "$lock"; then
        echo "Cannot acquire the Gtree installation lock." >&2
        exit 1
    fi
    staging=""
    installed=false
    cleanup_installation() {
        if [[ -n "$staging" ]]; then
            if [[ "$installed" == false && -d "$staging/Previous.app" ]]; then
                if [[ -e "$destination" ]] || ! mv "$staging/Previous.app" "$destination"; then
                    echo "Previous Gtree app preserved at $staging/Previous.app." >&2
                    rmdir "$lock"
                    return
                fi
            fi
            rm -rf -- "$staging"
        fi
        rmdir "$lock"
    }
    trap cleanup_installation EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM
    staging="$(mktemp -d "$install_directory/.gtree-install.XXXXXX")"
    ditto "$source_bundle" "$staging/Gtree.app"
    codesign --verify --strict "$staging/Gtree.app"
    if [[ -d "$destination" ]]; then
        mv "$destination" "$staging/Previous.app"
    fi
    mv "$staging/Gtree.app" "$destination"
    if ! codesign --verify --strict "$destination"; then
        mv "$destination" "$staging/Failed.app"
        exit 1
    fi
    installed=true

    registry="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
    "$registry" -u "$source_bundle" >/dev/null 2>&1 || true
    "$registry" -f "$destination"
    mdimport "$destination" || true
    echo "Installed $destination. Quit and reopen Gtree to use the updated bundle."
fi
