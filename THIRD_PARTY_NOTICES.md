# 第三方内容

Seedee 的代码按 [GPL-3.0-only](LICENSE) 授权，`WholeSecondCorrection.swift` 例外，按 [MPL-2.0](LICENSES/MPL-2.0.txt) 授权。下面这些内容不属于 Seedee，各自按原来的许可证提供。

| 内容 | 位置 | 版权 | 许可证 | 许可证全文 |
| --- | --- | --- | --- | --- |
| [mediaremote-adapter](https://github.com/ungive/mediaremote-adapter)，提交 `9e9dcbe`，未修改 | `Vendor/mediaremote-adapter` | Copyright (c) 2025, Jonas van den Berg and contributors | BSD-3-Clause | `Vendor/mediaremote-adapter/LICENSE` |
| [Geist](https://github.com/vercel/geist-font) 字体 1.10.0 | `App/Fonts` | Copyright 2026 The Geist Project Authors | SIL OFL 1.1 | `App/Fonts/Geist-OFL.txt` |
| [OpenCC](https://github.com/BYVoid/OpenCC) 1.4.2 的四个词典，未修改 | `App/OpenCC` | OpenCC 作者 | Apache-2.0 | `App/OpenCC/LICENSE.txt` |
| [Yams](https://github.com/jpsim/Yams) 6.4.1 | 构建时下载 | 见 Yams 的 LICENSE | MIT | 打包时复制进应用 |
| [Sparkle](https://github.com/sparkle-project/Sparkle) 2.11.1，未修改 | 构建时下载，打包进应用 | 见 Sparkle 的 LICENSE | MIT，附带的第三方代码另有许可证 | 打包时复制进应用 |

## 参考并改写的代码

播放进度的处理参考了 Lyrimuse 和 MxIris MusicPlayer 的源码，2026-12-24 为 Seedee 改写。检查更新和发布脚本参考了 KeepScreen 的源码，2026-12-26 为 Seedee 改写。

| 项目 | 许可证 | 参考的部分 | 在 Seedee 里的位置 |
| --- | --- | --- | --- |
| [Lyrimuse](https://github.com/Yudaotor/lyrimuse)，提交 `aec5407`，作者 Yudaotor、Sowevo、wutongyuonce、yongchaowang17-ui | GPL-3.0（[全文](LICENSE)） | Spotify 进度校准、重复上报的识别、各播放器的怪癖 | `SpotifyApp.swift`、`LyricsController.swift`、`PlaybackClock.swift`、`PlayerQuirks.swift` |
| [MxIris MusicPlayer](https://github.com/MxIris-LyricsX-Project/MusicPlayer)，提交 `f00a7c2` | MPL-2.0（[全文](LICENSES/MPL-2.0.txt)） | 整秒进度的校正，以及对应的测试样本 | `WholeSecondCorrection.swift`、`PlaybackTrackerTests.swift` |
| [KeepScreen](https://github.com/wenhaoqiasd/KeepScreen)，提交 `4a591fd`，Copyright (c) 2026 wenhaoqiasd | MIT（[全文](LICENSES/KeepScreen-MIT.txt)） | 用 Sparkle 检查更新，查到后只改菜单项；打包并生成签名清单 | `Updates.swift`、`scripts/release.sh` |

## 音效

`design/sounds/selected` 里的音效剪自 Freesound 上的录音，全部是 [CC0 1.0](https://creativecommons.org/publicdomain/zero/1.0/)，不要求署名。感谢这些作者：

| 用在 | 录音 | 作者 |
| --- | --- | --- |
| 按键按下 | [477706](https://freesound.org/s/477706/)、[477689](https://freesound.org/s/477689/)、[477690](https://freesound.org/s/477690/) | Joao_Janz |
| 按键松开 | [477613](https://freesound.org/s/477613/) | Joao_Janz |
| 旋钮 | [877034](https://freesound.org/s/877034/) | cb9382 |
| 碟片 | [337177](https://freesound.org/s/337177/) | Anthousai |
| 拨动开关 | [624638](https://freesound.org/s/624638/) | OneKellyOrdered |
| 主界面开合 | [376059](https://freesound.org/s/376059/) | stecman |

## 联网服务

- [AMLL TTML DB](https://github.com/amll-dev/amll-ttml-db)：歌词库，CC0-1.0。
- [LRCLIB](https://lrclib.net)：歌词接口。
- 网易云音乐、QQ 音乐：网页的接口，没有授权第三方使用。Seedee 与它们没有关系，名称和商标属于各自的公司。
- iTunes 搜索接口：专辑封面，以及译名对应的原来的歌名和歌手，由 Apple 提供。

歌词文字的版权属于各自的权利人。

## 致谢

经典样式的默认颜色和间距比例参考了 [LyricsX](https://github.com/ddddxxx/LyricsX)（MPL-2.0）。
