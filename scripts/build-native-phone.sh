#!/usr/bin/env bash
set -euo pipefail

case "${1:-simulator}" in
    simulator)
        sdk_platform=iPhoneSimulator
        phone_target="$(uname -m)-apple-ios17.0-simulator"
        output_folder=phone-simulator
        ;;
    device)
        sdk_platform=iPhoneOS
        phone_target=arm64-apple-ios17.0
        output_folder=phone-device-unsigned
        ;;
    *)
        echo "Usage: $0 [simulator|device]" >&2
        exit 2
        ;;
esac

repo_dir=$(cd "$(dirname "$0")/.." && pwd)
cd "$repo_dir"
developer_dir=${DEVELOPER_DIR:-$(xcode-select -p)}
compiler="$developer_dir/Toolchains/XcodeDefault.xctoolchain/usr/bin/swiftc"
sdk="$developer_dir/Platforms/$sdk_platform.platform/Developer/SDKs/$sdk_platform.sdk"
if [[ ! -x "$compiler" || ! -d "$sdk" ]]; then
    echo "Select a full Xcode installation with xcode-select or DEVELOPER_DIR." >&2
    exit 1
fi

app_bundle="$repo_dir/dist/native/$output_folder/TV Remote.app"
intermediate=$(mktemp -d "${TMPDIR:-/tmp}/tvremote-phone.XXXXXXXX")
trap 'rm -rf "$intermediate"' EXIT
mkdir -p "$app_bundle"

flags=(-sdk "$sdk" -target "$phone_target" -swift-version 6 -I "$intermediate" -L "$intermediate")
for module in TVRemoteCore TVRemoteNetworking TVRemotePhone; do
    "$compiler" "${flags[@]}" -emit-module -emit-library -static -module-name "$module" \
        -o "$intermediate/lib$module.a" "apps/native/Sources/$module/"*.swift
done
"$compiler" "${flags[@]}" -parse-as-library -module-name TVRemotePhoneApp \
    -lTVRemotePhone -lTVRemoteNetworking -lTVRemoteCore \
    -o "$app_bundle/TV Remote" apps/native/Sources/TVRemotePhoneApp/*.swift

python3 - "$app_bundle" "$sdk_platform" <<'PY'
import plistlib
import sys
from pathlib import Path

bundle, platform = sys.argv[1:]
with Path("apps/native/Config/Phone-Info.plist").open("rb") as stream:
    info = plistlib.load(stream)
info.update(
    CFBundleSupportedPlatforms=[platform],
    CFBundleExecutable="TV Remote",
    CFBundleIdentifier="local.yttvdesktop.tvremote.phone",
    CFBundleShortVersionString="0.1.0",
    CFBundleVersion="1",
    CFBundleInfoDictionaryVersion="6.0",
    MinimumOSVersion="17.0",
    UIDeviceFamily=[1, 2],
)
with (Path(bundle) / "Info.plist").open("wb") as stream:
    plistlib.dump(info, stream)
PY

if [[ "$sdk_platform" == iPhoneSimulator ]]; then
    codesign --force --sign - "$app_bundle"
    codesign --verify --strict "$app_bundle"
else
    codesign --remove-signature "$app_bundle/TV Remote"
fi
plutil -lint "$app_bundle/Info.plist"
echo "$app_bundle"
