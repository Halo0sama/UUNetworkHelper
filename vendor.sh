#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p Vendor
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
for arch in arm64 amd64; do
  case "$arch" in
    arm64) digest=762e2dc875669566207a3c776a53dc6bb50770da25f90e1ab69fbc53e91f8da1 ;;
    amd64) digest=1eb41e34bf4cd0b81e06222ef844cea75eb56229a62fe29c07cf8e7bd253357d ;;
  esac
  curl -q -fsSL --proto '=https' --proto-redir '=https' --max-time 120 --retry 2 \
    "https://github.com/Diniboy1123/usque/releases/download/v4.2.1/usque_4.2.1_darwin_${arch}.zip" -o "$stage/$arch.zip"
  printf '%s  %s\n' "$digest" "$stage/$arch.zip" | shasum -a 256 -c -
  unzip -q "$stage/$arch.zip" -d "$stage/$arch"
done
lipo -create "$stage/arm64/usque" "$stage/amd64/usque" -output "$stage/usque"
install -m 755 "$stage/usque" Vendor/usque
archs=" $(lipo -archs Vendor/usque) "
[[ "$archs" == *" arm64 "* && "$archs" == *" x86_64 "* ]]
