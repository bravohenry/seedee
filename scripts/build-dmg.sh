#!/bin/zsh
# 把 build/Seedee.app 装进带安装窗口的 DMG。用法：scripts/build-dmg.sh <输出.dmg>。要有 uv。
set -euo pipefail
cd "${0:A:h}/.."
out=${1:?缺少输出路径}

rm -f "$out"
uvx --quiet dmgbuild@2.0.0 -s scripts/dmg-settings.py -D app=build/Seedee.app -D background=scripts/art/dmg.tiff Seedee "$out"

# 签名要完好，而且装的就是 build 里的那一份。
volume=$(mktemp -d)
hdiutil attach -quiet -nobrowse -readonly -mountpoint "$volume" "$out"
trap 'hdiutil detach -quiet "$volume"' EXIT
codesign --verify --deep --strict "$volume/Seedee.app"
for file in MacOS/Seedee _CodeSignature/CodeResources; do
    cmp "build/Seedee.app/Contents/$file" "$volume/Seedee.app/Contents/$file"
done
echo "已生成 $out"
