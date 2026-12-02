#!/bin/bash
# 编使用引导 NovaGuide.app（源码 NovaGuide/，内容 nova-schema/guide/guide.json），放进 Nova 的 app：
#   scripts/build-guide.sh <Squirrel.app>
# 放在 <Squirrel.app>/Contents/Helpers/NovaGuide.app。架构跟主程序一样，最低 macOS 13，版本号跟 Nova 一样。
# 只做 ad-hoc 签名；有 Developer ID 证书时 build-nova.sh 再统一重签（由内到外）。
set -euo pipefail
cd "$(dirname "$0")/.."
APP="${1:?用法：scripts/build-guide.sh <Squirrel.app>}"
OUT="$APP/Contents/Helpers/NovaGuide.app"
VERSION=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$APP/Contents/Info.plist")
ARCHS=$(lipo -archs "$APP/Contents/MacOS/Squirrel")
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
SRC=(NovaGuide/GuideCore.swift NovaGuide/PracticeTextView.swift NovaGuide/GuideApp.swift)
BINS=()
for arch in $ARCHS; do
  swiftc -O -parse-as-library -swift-version 5 -target "${arch}-apple-macos13.0" -o "$TMP/NovaGuide-${arch}" "${SRC[@]}"
  BINS+=("$TMP/NovaGuide-${arch}")
done
rm -rf "$OUT"
mkdir -p "$OUT/Contents/MacOS" "$OUT/Contents/Resources"
lipo -create "${BINS[@]}" -output "$OUT/Contents/MacOS/NovaGuide"
sed "s/@VERSION@/${VERSION}/g" NovaGuide/Info.plist > "$OUT/Contents/Info.plist"
cp nova-schema/guide/guide.json "$OUT/Contents/Resources/"
[ -f "$APP/Contents/Resources/Rime.icns" ] && cp "$APP/Contents/Resources/Rime.icns" "$OUT/Contents/Resources/"
plutil -lint "$OUT/Contents/Info.plist" > /dev/null
codesign --force --sign - "$OUT"
echo "已放入使用引导：${OUT}（${ARCHS}，${VERSION}）"
