#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
destination="${1:-dist}"
mkdir -p "$destination"
if [[ -e "$destination/UU 网络助手.app" ]]; then
  echo "目标已存在，请指定新的输出目录。" >&2
  exit 1
fi
build=$(mktemp -d)
trap 'rm -rf "$build"' EXIT
app="$build/UU 网络助手.app"
helpers="$app/Contents/Helpers"
monitor="$helpers/UU 网络监测.app/Contents"
mkdir -p "$app/Contents/MacOS" "$monitor/MacOS" "$app/Contents/Resources" "$build/Icon.iconset"
test -x Vendor/usque || bash vendor.sh
swift Icon.swift "$build/Icon.iconset"
iconutil -c icns "$build/Icon.iconset" -o "$app/Contents/Resources/Icon.icns"
cp Resources/usque-LICENSE.md LICENSE "$app/Contents/Resources/"
install -m 755 Vendor/usque "$helpers/usque"
for arch in arm64 x86_64; do
  target="$arch-apple-macosx13.0"
  swiftc -swift-version 5 -target "$target" -O Proxy.swift Settings.swift -o "$build/proxy-$arch"
  swiftc -swift-version 5 -target "$target" -O Watcher.swift Settings.swift Services.swift -o "$build/monitor-$arch"
  swiftc -swift-version 5 -target "$target" -O App.swift Settings.swift Repair.swift Services.swift Setup.swift -o "$build/app-$arch"
done
lipo -create "$build"/app-* -output "$app/Contents/MacOS/NetworkHelper"
lipo -create "$build"/monitor-* -output "$monitor/MacOS/Monitor"
lipo -create "$build"/proxy-* -output "$helpers/UUProxy"
python3 - "$app" "$monitor" <<'PY'
import plistlib, pathlib, sys
info=dict(CFBundleName="UU 网络助手",CFBundleDisplayName="UU 网络助手",CFBundleIdentifier="local.uu-network.settings",CFBundleExecutable="NetworkHelper",CFBundlePackageType="APPL",CFBundleVersion="4",CFBundleShortVersionString="1.3.0",CFBundleIconFile="Icon",CFBundleDevelopmentRegion="zh_CN",NSHighResolutionCapable=True,LSMinimumSystemVersion="13.0")
(pathlib.Path(sys.argv[1])/"Contents/Info.plist").write_bytes(plistlib.dumps(info))
usage="用于识别当前 Wi-Fi 名称，按你的网络列表自动切换 UU 远程连接。"
monitor=dict(CFBundleName="UU 网络监测",CFBundleIdentifier="local.uu-network.monitor",CFBundleExecutable="Monitor",CFBundlePackageType="APPL",CFBundleVersion="4",CFBundleShortVersionString="1.3.0",LSUIElement=True,NSLocationUsageDescription=usage,NSLocationWhenInUseUsageDescription=usage,LSMinimumSystemVersion="13.0")
(pathlib.Path(sys.argv[2])/"Info.plist").write_bytes(plistlib.dumps(monitor))
PY
for part in "$helpers/usque" "$helpers/UUProxy" "$helpers/UU 网络监测.app" "$app"; do
  codesign -s - --force "$part"
done
codesign --verify --deep --strict "$app"
mv "$app" "$destination/"
echo "$destination/UU 网络助手.app"
