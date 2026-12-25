# Seedee

Seedee，Mac 桌面歌词。识别系统正在播放的歌，找到带时间轴的歌词，按准确的节奏悬浮在桌面上。

Desktop lyrics for Mac. Seedee recognizes the song that's playing, finds time-synced lyrics, and shows them on your desktop word by word. The interface is available in English, Simplified Chinese, and Traditional Chinese.

需要 macOS 15 或更新版本。建议用正式版 Xcode 构建。也在只有 Command Line Tools 27.0 beta 的机器上构建过，但要另外补库路径，并改用 26.5 SDK。

```sh
scripts/build-app.sh          # 生成 build/Seedee.app
open build/Seedee.app         # 菜单栏出现气泡图标：左键打开主界面，右键打开菜单
swift test                    # 歌词引擎的测试
```

## 功能

- 主界面：转动碟片找播放位置，播放、暂停、换歌，换歌词样式，调这首歌的偏移；有操作音效，可在设置里关掉。播放器没有给封面时联网找一张
- 桌面歌词三种模式：经典（双行或单行，横排或竖排，可以去掉底板）、列表（整首歌词，点一句跳到那里）、跑马灯（一行黑屏，长句横移）；逐字变色，换句时一行一行滑走；唱过的字和光晕跟随专辑封面的颜色；经典和列表的底板是染上封面颜色的液态玻璃（macOS 26 以前是半透明底色）；日文注音；可换字体、字号和颜色；暂停、鼠标经过时自动隐藏
- 菜单栏歌词；可滚动的歌词窗口，点一句跳到那里
- 自动找歌词，并从几家里选最合适的一份；不对就换一份，也可以手动搜索，或让某首歌、某张专辑不显示
- 点字对齐：听到哪个字就点哪个字，自动算出这首歌的偏移
- 单曲和全局偏移、简繁转换、隐藏制作信息、全局快捷键
- 读写 LRC 和 LyricsX 的 LRCX，读 TTML；把文件拖进歌词窗口即可导入
- Apple Music：写入歌词，读取同一文件夹里的同名歌词
- 界面有英文、简体中文和繁体中文，跟随系统，也可以在“系统设置 › 通用 › 语言与地区 › 应用程序”里单独选

自己的歌词命名为 `歌名 - 歌手.lrc`、`.lrcx` 或 `.ttml`，放进设置里的歌词文件夹，优先于联网结果。LyricsX 存下的歌词可以直接用。

## 结构

| 模块 | 负责 |
| --- | --- |
| `LyricsCore` | 歌词模型、LRC / LRCX / TTML / Lyricsfile 解析、过滤、简繁转换、播放时钟、歌曲匹配。纯逻辑，不联网 |
| `LyricsSources` | 用户对每首歌的选择、本地文件、缓存、AMLL TTML DB、网易云音乐、LRCLIB、QQ 音乐；换回译名之前的歌名和歌手，给候选排先后；联网找封面 |
| `NowPlaying` | 读取系统"正在播放" |
| `LyricsOverlay` | 悬浮窗和显示模式 |
| `Seedee` | 菜单栏应用：主界面、菜单、设置、搜索和歌词窗口，把上面几块接起来 |

新增显示模式：在 `LyricsMode` 加一个 case，写一个 `LyricsStage` 实现。引擎和窗口不用改，菜单里会自动出现"显示模式"。

界面文字在代码里写简体中文，译文在 `App/<语言>.lproj`，漏译的会直接显示中文。加一种语言：复制 `App/en.lproj` 翻译好，再把语言代码写进 `App/Info.plist` 的 `CFBundleLocalizations`。

歌词字体是 [Geist](https://github.com/vercel/geist-font) 1.10.0（SIL OFL 1.1），放在 `App/Fonts`。它没有汉字和假名，中日文用系统字体显示。主界面的操作音效在 `design/sounds/selected`，打包时复制进应用；颗粒图在 `App/Panel`。简繁转换用 [OpenCC](https://github.com/BYVoid/OpenCC) 1.4.2 的词典（Apache-2.0），放在 `App/OpenCC`。

## 需要知道的限制

- macOS 15.4 起，普通应用读不到系统播放信息。这里借系统自带的 `/usr/bin/perl` 加载 `Vendor/mediaremote-adapter` 读取。这是私有接口，Apple 可能在某次更新中堵上，也因此不能上架 Mac App Store。
- macOS 26 起，歌词底板的透镜玻璃用了 `NSGlassEffectView` 没有公开的 `_variant`，还改了它内部 `glassBackground` 滤镜的模糊。Apple 可能在某次更新中改掉。系统不认 `_variant` 时，改用公开的玻璃样式，背后会变得模糊。
- 歌词文字的版权属于各自权利人。LRCLIB 允许应用接入它的接口，但不授予歌词本身的权利。
- 网易云音乐和 QQ 音乐用的是它们自家网页的接口，没有公开文档，也没有授权第三方使用，随时可能失效。失效时当作没有找到，不影响其他来源。Seedee 只读取歌词，不下载也不播放音乐，和这两家公司没有关系。不想用哪一家，从 `LyricsLibrary.sources` 的列表里删掉就行。
- Apple Music 会按商店地区把歌名和歌手译成英文，例如把田馥甄的《小幸运》写成 "A Little Happiness"、"Hebe Tien"。没把握时，应用用 Apple 公开的 iTunes 搜索接口换回原名再查，每分钟大约只能问 20 次。
- 没有歌手信息的多半是网页视频，不自动找歌词，可以手动搜索。

查看同步日志：`log stream --level debug --predicate 'subsystem == "Seedee"'`

## 许可证

代码按 [GPL-3.0-only](LICENSE) 授权，个别文件按 MPL-2.0，文件开头有说明。字体、词典、音效等第三方内容见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。
