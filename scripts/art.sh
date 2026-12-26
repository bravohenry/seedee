#!/bin/zsh
# 重画应用图标 App/Seedee.icns 和 DMG 窗口的背景 scripts/art/dmg.tiff。只在改了图时才需要跑。
# 用法：scripts/art.sh <思源黑体 NotoSansSC.ttf>。背景会随 DMG 公开，中文不能用苹方。
set -euo pipefail
cd "${0:A:h}/.."
chinese=${1:?缺少 NotoSansSC.ttf 的路径}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# 图是用面板的零件画的，所以借一份应用的源码，换掉入口来编译。
cp -R Package.swift Package.resolved Sources Tests "$work/"
art=$work/Sources/Seedee
rm "$art"/{SeedeeApp,StatusMenu,Updates}.swift
cat scripts/art/{IconArt,DMGArt}.swift >> "$art/PanelArt.swift"
cp scripts/art/main.swift "$art/"
sed -i '' 's/(isTraditional ? "PingFangTC-" : "PingFangSC-") + (light ? "Light" : "Regular")/light ? "NotoSansSC-Light" : "NotoSansSC-Regular"/' "$art/PanelArt.swift"
grep -q NotoSansSC-Light "$art/PanelArt.swift"
swift build -c release --package-path "$work" --product Seedee

app=$work/Art.app
mkdir -p "$app/Contents/MacOS" "$work/out/Seedee.iconset"
cp "$(swift build -c release --package-path "$work" --show-bin-path)/Seedee" "$app/Contents/MacOS/"
cp -R App "$app/Contents/Resources"
mv "$app/Contents/Resources/Info.plist" "$app/Contents/"
cp "$chinese" "$app/Contents/Resources/Fonts/Chinese.ttf"
DYLD_FRAMEWORK_PATH=$work/.build/release "$app/Contents/MacOS/Seedee" "$work/out" -AppleLanguages "(en-US)"

iconutil -c icns "$work/out/Seedee.iconset" -o App/Seedee.icns
tiffutil -cathidpicheck "$work/out/dmg@1x.png" "$work/out/dmg@2x.png" -out scripts/art/dmg.tiff
