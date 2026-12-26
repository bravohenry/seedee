<picture>
  <source media="(prefers-reduced-motion: reduce) and (prefers-color-scheme: dark)" srcset="docs/images/hero-still-zh-dark.webp">
  <source media="(prefers-reduced-motion: reduce)" srcset="docs/images/hero-still-zh-light.webp">
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/hero-zh-dark.webp">
  <img src="docs/images/hero-zh-light.webp" width="100%" alt="Seedee 的主界面是一台 CD 播放器，红色数码管亮着 SEEdEE；旁边的桌面歌词逐字亮起：一个更好的桌面歌词，附赠桌面 CD 播放器。">
</picture>

# Seedee

**一个更好的 Mac 桌面歌词。** 附赠桌面 CD 播放器。

[官网](https://seedee.z1han.com) · [English](README.md) · 简体中文

放一首歌，Seedee 就知道在放什么，找到带时间轴的歌词，悬浮在桌面上。歌词有逐字时间时，唱到哪个字，哪个字就亮，颜色取自专辑封面。

**[下载 Seedee](https://github.com/bravohenry/seedee/releases/latest)**，需要 Apple 芯片的 Mac 和 macOS 15 或更新版本。第一次打开要[多做一步](#安装)。

[安装](#安装) · [播放器](#播放器) · [限制](#限制) · [参与开发](#参与开发)

## 四种歌词样式

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/modes-zh-dark.webp">
  <img src="docs/images/modes-zh-light.webp" width="100%" alt="四种歌词样式。经典：染色玻璃底板上的两行歌词。描边：同样两行，没有底板。列表：可以滚动的整首歌词。跑马灯：黑色屏幕上的一行。">
</picture>

- **经典**：液态玻璃底板染上封面的颜色，显示两行或一行，横排竖排都行。
- **描边**：去掉底板，只留下字。
- **列表**：整首歌词一起滚动，点一句就跳到那里。
- **跑马灯**：一块黑屏，一行字从中走过。

字体、字号和颜色都能换，可以显示翻译，给日文汉字注音。暂停或鼠标经过时，歌词可以自动隐藏。也可以把歌词放进菜单栏，或者单独开一个歌词窗口。

## CD 播放器

<table>
  <tr>
    <td width="33%"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/disc-zh-dark.webp"><img src="docs/images/disc-zh-light.webp" alt="碟片特写，碟面印着专辑封面"></picture></td>
    <td width="33%"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/display-zh-dark.webp"><img src="docs/images/display-zh-light.webp" alt="红色数码管特写，显示时间 01:27、第 012 句"></picture></td>
    <td width="33%"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/knobs-zh-dark.webp"><img src="docs/images/knobs-zh-light.webp" alt="偏移旋钮、音量旋钮和蓝色暂停键特写"></picture></td>
  </tr>
  <tr>
    <td valign="top"><b>转碟片，找位置。</b>碟面印着专辑封面，转一圈是 12 秒。</td>
    <td valign="top"><b>看数码管，知道唱到哪。</b>左边走时间，右边数第几句。</td>
    <td valign="top"><b>拧旋钮，对准歌词。</b>偏移旋钮每一格是 0.05 秒。</td>
  </tr>
</table>

播放、暂停、换歌、随机、循环、调音量，都在这块面板上。它跟着系统切换深浅色，按键有声音，不想听可以关掉。

## 歌词不对的时候

- **换一份**：换成下一份匹配的歌词，也可以自己搜索。
- **点字对齐**：听到哪个字就点哪个字，Seedee 会算出这首歌的偏移。
- **用自己的歌词**：命名为 `歌名 - 歌手.lrc`、`.lrcx` 或 `.ttml`，放进歌词文件夹，会优先于联网结果。LyricsX 存下的歌词可以直接用。

还可以简繁转换，隐藏作词作曲等制作信息，把歌词导出为 LRCX，或写入 Apple Music 里的歌曲。界面有英文、简体中文和繁体中文。

## 安装

### 下载

需要 Apple 芯片的 Mac，macOS 15 或更新版本。

1. 从[最新版本](https://github.com/bravohenry/seedee/releases/latest)下载 `.dmg`，打开，把 Seedee 拖进“应用程序”。
2. 打开 Seedee。系统会提示无法验证它，点“完成”，不要点“移到废纸篓”。
3. 打开“系统设置 › 隐私与安全性”，往下找到 Seedee，点“仍要打开”，在弹窗里再点一次“仍要打开”，然后输入密码。

Seedee 没有 Apple 开发者签名，所以系统会拦下第一次打开。这几步只需要做一次。

菜单栏会出现 Seedee 的图标，一个细线方框，上面一条横条，右下一个圆点。左键打开 CD 播放器，右键打开菜单。有新版本时，这个菜单里会出现“下载 …”。

### 自己构建

需要 macOS 15 或更新版本，以及 Xcode 26 或更新版本。玻璃底板要用 macOS 26 的 SDK。

```sh
git clone https://github.com/bravohenry/seedee.git
cd seedee
scripts/build-app.sh
open build/Seedee.app
```

想留着用，就把 `build/Seedee.app` 移到“应用程序”文件夹。自己构建的版本不检查更新。

到目前为止，只用 Command Line Tools 27.0 beta 加 macOS 26.5 SDK 构建过，也只在 Apple 芯片上的 macOS 15 和 27 里运行过。如果在你的机器上跑不起来，请[提一个 issue](https://github.com/bravohenry/seedee/issues)。

## 播放器

Seedee 读取系统的“正在播放”，把播放信息上报给系统的应用，它都会跟着走。

| 播放器 | 支持状态 |
| --- | --- |
| Apple Music | 已实测 |
| Chrome | 只用本机的测试网页测过，新歌开头的歌词大约慢半秒 |
| Spotify、网易云音乐、QQ 音乐、酷狗音乐、酷我音乐、汽水音乐、foobar2000、Pear Desktop、IINA | 按各自的特点做了适配，还没有实测 |

网页视频多半没有歌手信息，Seedee 不会自动找歌词，可以手动搜索。

## 限制

- **读取播放信息用的是私有接口。** macOS 15.4 起，普通应用读不到系统的播放信息。Seedee 借系统自带的 `/usr/bin/perl` 加载 [mediaremote-adapter](https://github.com/ungive/mediaremote-adapter) 来读。Apple 可能在某次更新中堵上，也因此不能上架 Mac App Store。
- **玻璃底板用了没有公开的设置。** 在 macOS 26 及以后，Seedee 设置了 `NSGlassEffectView` 没有公开的 `_variant`，还改了它内部 `glassBackground` 滤镜的模糊。系统不认 `_variant` 时，改用公开的玻璃样式，背后会更模糊。macOS 26 以前是一块半透明的底色。
- **网易云音乐和 QQ 音乐没有授权。** 用的是它们自家网页的接口，没有公开文档，随时可能失效，失效后会改用其他来源。Seedee 只读歌词，不下载也不播放音乐，和这两家公司没有关系。不想用哪一家，从 `LyricsLibrary.sources` 里删掉就行。
- **歌词的版权属于各自的权利人。** [LRCLIB](https://lrclib.net) 允许应用接入它的接口，但不授予歌词本身的权利。
- **Apple Music 会翻译一些歌名。** 商店地区不同，田馥甄的《小幸运》可能写成 "A Little Happiness" 和 "Hebe Tien"。没把握时，Seedee 会用 Apple 公开的 iTunes 搜索接口换回原名，每分钟大约只能问 20 次。

## 参与开发

| 模块 | 负责 |
| --- | --- |
| `LyricsCore` | 歌词模型，LRC / LRCX / TTML / Lyricsfile 解析，过滤，简繁转换，播放时钟，歌曲匹配。纯逻辑，不联网 |
| `LyricsSources` | 你对每首歌的选择、本地文件、缓存、AMLL TTML DB、网易云音乐、LRCLIB、QQ 音乐。换回原来的歌名，给候选排先后，联网找封面 |
| `NowPlaying` | 读取系统“正在播放” |
| `LyricsOverlay` | 悬浮窗和显示模式 |
| `Seedee` | 菜单栏应用：CD 播放器、菜单、设置、搜索和歌词窗口 |

```sh
swift test                                                         # 歌词引擎的测试
log stream --level debug --predicate 'subsystem == "Seedee"'       # 同步日志
```

**加一种显示模式**：在 `LyricsMode` 加一个 case，写一个 `LyricsStage`。引擎和窗口不用改，菜单里会自动出现。

**加一种语言**：界面文字在代码里写简体中文，译文在 `App/<语言>.lproj`。复制 `App/en.lproj` 翻译好，再把语言代码写进 `App/Info.plist` 的 `CFBundleLocalizations`。漏译的会显示中文。

## 许可证

代码按 [GPL-3.0-only](LICENSE) 授权，有一个文件按 MPL-2.0，文件开头有说明。字体、词典、音效等第三方内容见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。
