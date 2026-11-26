#!/bin/bash
set -euo pipefail

if [[ ${1-} != "" && ${1-} != --install ]]; then
    echo "Usage: $0 [--install]" >&2
    exit 2
fi

root=$(cd "$(dirname "$0")/.." && pwd)
developer=${DEVELOPER_DIR:-$(xcode-select -p)}
platform="$developer/Platforms/MacOSX.platform/Developer"
toolchain="$developer/Toolchains/XcodeDefault.xctoolchain/usr/bin"
if [[ ! -x "$toolchain/swift" || ! -d "$platform/SDKs/MacOSX.sdk" ]]; then
    echo 'Select the full Xcode installation or set DEVELOPER_DIR to its Contents/Developer directory.' >&2
    exit 1
fi

export DEVELOPER_DIR="$developer" SDKROOT="$platform/SDKs/MacOSX.sdk" SWIFT_EXEC="$toolchain/swiftc"
build=("$toolchain/swift" build --build-system native --package-path "$root/apps/native" --product TVRemoteMacApp)
"${build[@]}"
bin=$("${build[@]}" --show-bin-path)

bundle="$root/dist/native/mac/TV Remote.app"
mkdir -p "$bundle/Contents/MacOS"
install -m 755 "$bin/TVRemoteMacApp" "$bundle/Contents/MacOS/TV Remote"
install -m 644 "$root/apps/native/Config/Mac-Info.plist" "$bundle/Contents/Info.plist"
codesign --force --sign "${TV_REMOTE_MAC_SIGN_IDENTITY:--}" "$bundle"
codesign --verify --strict "$bundle"
plutil -lint "$bundle/Contents/Info.plist"

if [[ ${1-} == --install ]]; then
    mkdir -p "$HOME/Applications"
    destination="$HOME/Applications/TV Remote.app"
    if [[ -e "$destination" ]]; then
        identifier=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$destination/Contents/Info.plist")
        if [[ "$identifier" != local.yttvdesktop.tvremote.mac ]]; then
            echo "An unrelated application already uses $destination." >&2
            exit 1
        fi
    fi
    ditto "$bundle" "$destination"
    codesign --verify --strict "$destination"
    printf 'Installed %s\n' "$destination"
else
    printf 'Built %s\n' "$bundle"
fi
