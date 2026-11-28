#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
[[ $# == 1 ]] || { echo 'Usage: bash make-app-icon.sh NEW_OUTPUT_DIRECTORY' >&2; exit 64; }
mkdir "$1" || { echo '拒绝覆盖已有图标构建目录。' >&2; exit 1; }
icon_build_dir=$(cd "$1" && pwd)
source_icon='assets/app-icon-1001v1.png'
test -f "$source_icon"
iconset="$icon_build_dir/AppIcon.iconset"
mkdir "$iconset"
for size in 16 32 128 256 512; do
    /usr/bin/sips -z "$size" "$size" "$source_icon" --out "$iconset/icon_${size}x${size}.png" >/dev/null
    retina_size=$((size * 2))
    /usr/bin/sips -z "$retina_size" "$retina_size" "$source_icon" --out "$iconset/icon_${size}x${size}@2x.png" >/dev/null
done
/usr/bin/iconutil --convert icns "$iconset" --output "$icon_build_dir/AppIcon.icns"

# Also compile a native Asset Catalog (Assets.car) so macOS System Settings
# (Screen Recording / Login Items) and IconServices always render AppIcon.
xcassets="$icon_build_dir/Assets.xcassets"
appiconset="$xcassets/AppIcon.appiconset"
mkdir -p "$appiconset"
cp "$iconset"/*.png "$appiconset/"
cat > "$xcassets/Contents.json" <<'JSON'
{
  "info" : {
    "author" : "xcode",
    "version" : 1
  }
}
JSON
cat > "$appiconset/Contents.json" <<'JSON'
{
  "images" : [
    { "filename" : "icon_16x16.png", "idiom" : "mac", "scale" : "1x", "size" : "16x16" },
    { "filename" : "icon_16x16@2x.png", "idiom" : "mac", "scale" : "2x", "size" : "16x16" },
    { "filename" : "icon_32x32.png", "idiom" : "mac", "scale" : "1x", "size" : "32x32" },
    { "filename" : "icon_32x32@2x.png", "idiom" : "mac", "scale" : "2x", "size" : "32x32" },
    { "filename" : "icon_128x128.png", "idiom" : "mac", "scale" : "1x", "size" : "128x128" },
    { "filename" : "icon_128x128@2x.png", "idiom" : "mac", "scale" : "2x", "size" : "128x128" },
    { "filename" : "icon_256x256.png", "idiom" : "mac", "scale" : "1x", "size" : "256x256" },
    { "filename" : "icon_256x256@2x.png", "idiom" : "mac", "scale" : "2x", "size" : "256x256" },
    { "filename" : "icon_512x512.png", "idiom" : "mac", "scale" : "1x", "size" : "512x512" },
    { "filename" : "icon_512x512@2x.png", "idiom" : "mac", "scale" : "2x", "size" : "512x512" }
  ],
  "info" : {
    "author" : "xcode",
    "version" : 1
  }
}
JSON
actool_out="$icon_build_dir/compiled"
mkdir -p "$actool_out"
/usr/bin/xcrun actool "$xcassets" \
    --compile "$actool_out" \
    --platform macosx \
    --minimum-deployment-target 14.4 \
    --app-icon AppIcon \
    --output-partial-info-plist "$icon_build_dir/asset-info.plist" >/dev/null
test -f "$actool_out/Assets.car"
cp "$actool_out/Assets.car" "$icon_build_dir/Assets.car"
# Keep iconutil's full 10-slot AppIcon.icns (up to 1024x1024) alongside actool's Assets.car.
echo "$icon_build_dir/AppIcon.icns"
