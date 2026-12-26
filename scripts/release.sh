#!/bin/zsh
# 打包一个版本，存成 GitHub 草稿，不会公开。用法：scripts/release.sh 0.2.0
# 只能在公开仓库的 main 上运行。钥匙串里要有更新私钥，还要装有 uv。
# DMG 给人下载，ZIP 给应用内更新。
set -euo pipefail
cd "${0:A:h}/.."
fail() { print -u2 -- "$1"; exit 1 }
field() { plutil -extract $1 raw App/Info.plist }

repo=bravohenry/seedee
version=$(field CFBundleShortVersionString)
build=$(field CFBundleVersion)
account=$(field CFBundleIdentifier)
notes=ReleaseNotes/$version.md
# 只发布公开仓库 main 上的代码，别处的提交一律不打包。
public=$(git ls-remote "https://github.com/$repo.git" refs/heads/main | cut -f1)
[[ -n $public && $(git rev-parse HEAD) == $public ]] || fail "当前提交不是 GitHub 上 $repo 的 main，不能发布"
[[ ${1:-} == $version ]] || fail "版本号要和 App/Info.plist 里的 $version 一致"
command -v uvx > /dev/null || fail "打 DMG 要用 uv，先运行 brew install uv"
[[ -f $notes ]] || fail "缺少 $notes"
[[ -z $(git status --porcelain) ]] || fail "还有没提交的改动"
git fetch --quiet --tags "https://github.com/$repo.git"
last=$(git tag --list 'v[0-9]*' --sort=-version:refname | sed -n 1p)
if [[ -n $last ]]; then
    previous=$(git show "${last}:App/Info.plist" | plutil -extract CFBundleVersion raw -)
    (( build > previous )) || fail "CFBundleVersion 要大于 $last 的 $previous"
fi

# 只有这里打的包带更新地址，自己构建的版本不检查更新。
UPDATE_FEED="https://github.com/$repo/releases/latest/download/appcast.xml" scripts/build-app.sh
bin=.build/artifacts/sparkle/Sparkle/bin
[[ $($bin/generate_keys --account "$account" -p) == $(field SUPublicEDKey) ]] || fail "钥匙串里的更新私钥和 SUPublicEDKey 对不上"

out=build/release/$version
name=Seedee-$version-arm64
rm -rf "$out"
mkdir -p "$out"
ditto -c -k --norsrc --noextattr --keepParent build/Seedee.app "$out/$name.zip"
cp "$notes" "$out/$name.md"
$bin/generate_appcast --account "$account" --maximum-deltas 0 --embed-release-notes \
    --download-url-prefix "https://github.com/$repo/releases/download/v$version/" \
    --full-release-notes-url "https://github.com/$repo/releases" "$out"
rm "$out/$name.md"
# 私钥对不上时，generate_appcast 只警告，照样写出没有签名的清单。
grep -q "sparkle:edSignature=" "$out/appcast.xml" || fail "清单里没有安装包的签名"

# 放在生成清单之后，清单里才只有 ZIP。
scripts/build-dmg.sh "$out/$name.dmg"

gh release create "v$version" --repo "$repo" --draft --target "$(git rev-parse HEAD)" \
    --title "Seedee $version" --notes-file "$notes" "$out/$name.dmg" "$out/$name.zip" "$out/appcast.xml"
print "草稿已建好。得到同意后再公开：gh release edit v$version --repo $repo --draft=false --latest"
