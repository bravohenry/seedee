#!/bin/zsh
# 构建 build/Seedee.app。用法：scripts/build-app.sh [debug|release]，默认 release。
# 默认用本机临时签名；发布时设置 SIGN_IDENTITY="Developer ID Application: …"。
set -euo pipefail
cd "${0:A:h}/.."

config=${1:-release}
identity=${SIGN_IDENTITY:--}
app=build/Seedee.app
adapter=Vendor/mediaremote-adapter
framework=$app/Contents/Frameworks/MediaRemoteAdapter.framework

# SwiftPM 会把最低系统版本当成 SDK 版本写进程序，系统就按旧应用对待它，不给新外观。
sdk=$(xcrun --show-sdk-version)
swift build -c "$config" --product Seedee \
    -Xlinker -platform_version -Xlinker macos -Xlinker 15.0 -Xlinker "$sdk" \
    -Xlinker -rpath -Xlinker @executable_path/../Frameworks
binary=$(swift build -c "$config" --show-bin-path)/Seedee

rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$framework/Versions/A/Resources"
cp "$binary" "$app/Contents/MacOS/"
cp App/Info.plist "$app/Contents/"
# 只有 release.sh 会给出更新地址。没有它，应用不检查更新，菜单里也没有这一项。
[[ -z ${UPDATE_FEED:-} ]] || plutil -insert SUFeedURL -string "$UPDATE_FEED" "$app/Contents/Info.plist"
cp -R App/Seedee.icns App/Fonts App/OpenCC App/Panel App/*.lproj "$app/Contents/Resources/"
mkdir "$app/Contents/Resources/Sounds"
cp design/sounds/selected/*.wav "$app/Contents/Resources/Sounds/"
cp "$adapter/bin/mediaremote-adapter.pl" "$app/Contents/Resources/"
cp "$adapter/LICENSE" "$app/Contents/Resources/mediaremote-adapter-LICENSE.txt"
cp .build/checkouts/Yams/LICENSE "$app/Contents/Resources/Yams-LICENSE.txt"
cp LICENSE THIRD_PARTY_NOTICES.md "$app/Contents/Resources/"
cp -R LICENSES "$app/Contents/Resources/"
sparkle=$app/Contents/Frameworks/Sparkle.framework
ditto .build/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework "$sparkle"
cp .build/artifacts/sparkle/Sparkle/LICENSE "$app/Contents/Resources/Sparkle-LICENSE.txt"

# 只由 /usr/bin/perl 加载，不链接进应用。perl 以 arm64e 运行时也能加载 arm64 库。
clang -dynamiclib -fobjc-arc -fvisibility=default -O2 -w -arch arm64 -arch x86_64 -mmacosx-version-min=15.0 \
    -I "$adapter/include" -I "$adapter/src" "$adapter"/src/{adapter,private,utility}/*.m \
    -framework Foundation -framework AppKit -framework UniformTypeIdentifiers \
    -install_name @rpath/MediaRemoteAdapter.framework/Versions/A/MediaRemoteAdapter \
    -o "$framework/Versions/A/MediaRemoteAdapter"
ln -s A "$framework/Versions/Current"
ln -s Versions/Current/MediaRemoteAdapter "$framework/MediaRemoteAdapter"
ln -s Versions/Current/Resources "$framework/Resources"
plutil -create xml1 "$framework/Versions/A/Resources/Info.plist"
plutil -insert CFBundleIdentifier -string com.vandenbe.MediaRemoteAdapter "$framework/Versions/A/Resources/Info.plist"
plutil -insert CFBundleExecutable -string MediaRemoteAdapter "$framework/Versions/A/Resources/Info.plist"
plutil -insert CFBundlePackageType -string FMWK "$framework/Versions/A/Resources/Info.plist"

# 临时签名没有团队编号。开着强化运行时，系统会拒绝加载 Sparkle，应用一打开就退出。
hardened=()
[[ $identity == - ]] || hardened=(--options runtime --timestamp)
sign() { codesign --force $hardened --sign "$identity" "$@" }
# 从里到外逐个签，不用 --deep：它会丢掉 Downloader.xpc 自己的权限。
sign "$sparkle/Versions/B/XPCServices/Installer.xpc"
sign --preserve-metadata=entitlements "$sparkle/Versions/B/XPCServices/Downloader.xpc"
sign "$sparkle/Versions/B/Autoupdate"
sign "$sparkle/Versions/B/Updater.app"
sign "$sparkle"
sign "$framework"
sign --entitlements App/Seedee.entitlements "$app"
codesign --verify --deep --strict "$app"
echo "已生成 $app"
