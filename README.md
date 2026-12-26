<picture>
  <source media="(prefers-reduced-motion: reduce) and (prefers-color-scheme: dark)" srcset="docs/images/hero-still-en-dark.webp">
  <source media="(prefers-reduced-motion: reduce)" srcset="docs/images/hero-still-en-light.webp">
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/hero-en-dark.webp">
  <img src="docs/images/hero-en-light.webp" width="100%" alt="The Seedee panel, a CD player with a red LED display that reads SEEdEE, next to desktop lyrics that light up word by word: A better desktop lyric, with a desktop CD player.">
</picture>

# Seedee

**A better desktop lyric for your Mac.** Comes with a desktop CD player.

[Website](https://seedee.z1han.com) · English · [简体中文](README.zh-CN.md)

Play a song. Seedee sees what's playing, finds time-synced lyrics, and floats them on your desktop. When the lyrics have word timing, each word lights up as it's sung, in a color taken from the album cover.

**[Download Seedee](https://github.com/bravohenry/seedee/releases/latest)** for Apple silicon Macs with macOS 15 or later. The first launch takes [one extra step](#install).

[Install](#install) · [Players](#players) · [Limits](#limits) · [Build on it](#build-on-it)

## Lyrics, four ways

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/modes-en-dark.webp">
  <img src="docs/images/modes-en-light.webp" width="100%" alt="Four lyric styles side by side. Classic: two lines on tinted glass. Outline: the same two lines with no background. List: the whole song in a scrolling panel. Ticker: one line on a black display.">
</picture>

- **Classic** shows two lines, or one, on Liquid Glass tinted by the cover. Set it horizontally or vertically.
- **Outline** drops the glass and leaves only the words.
- **List** scrolls the whole song. Click a line to jump there.
- **Ticker** runs a single line across a black display.

Change the font, size, and colors. Turn on translations, or furigana above kanji. Lyrics can hide when you pause or when the pointer passes over them. They also fit in the menu bar, or in a window of their own.

## The CD player

<table>
  <tr>
    <td width="33%"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/disc-en-dark.webp"><img src="docs/images/disc-en-light.webp" alt="Close-up of the disc, printed with album art"></picture></td>
    <td width="33%"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/display-en-dark.webp"><img src="docs/images/display-en-light.webp" alt="Close-up of the red LED display showing time 01:27, line 012"></picture></td>
    <td width="33%"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/knobs-en-dark.webp"><img src="docs/images/knobs-en-light.webp" alt="Close-up of the offset and volume knobs and the blue pause key"></picture></td>
  </tr>
  <tr>
    <td valign="top"><b>Turn the disc to seek.</b> The album cover is printed on it. One turn is 12 seconds.</td>
    <td valign="top"><b>Read the time.</b> The display counts the seconds and the line being sung.</td>
    <td valign="top"><b>Nudge the lyrics.</b> Each click of the offset knob moves them by 0.05 seconds.</td>
  </tr>
</table>

Play, pause, skip, shuffle, repeat, and set the volume. The panel follows light and dark mode, and the keys click. You can turn the clicks off.

## When the lyrics are wrong

- **Try Another Version** switches to the next match. You can also search by hand.
- **Tap to sync**: click a word the moment you hear it, and Seedee works out the offset for that song.
- **Use your own**: name a file `Title - Artist.lrc`, `.lrcx`, or `.ttml` and put it in the lyrics folder. It is used before anything online. Lyrics saved by LyricsX work as they are.

Seedee can also convert between Simplified and Traditional Chinese, hide songwriting credits, export lyrics as LRCX, and save lyrics to songs in Apple Music. The interface is in English, Simplified Chinese, and Traditional Chinese.

## Install

### Download

You need a Mac with Apple silicon and macOS 15 or later.

1. Get the `.dmg` from the [latest release](https://github.com/bravohenry/seedee/releases/latest), open it, and drag Seedee into Applications.
2. Open Seedee. macOS says it can't verify the app. Click **Done**, not **Move to Trash**.
3. Go to System Settings › Privacy & Security and scroll down to Seedee. Click **Open Anyway**, click **Open Anyway** again in the dialog, then enter your password.

macOS blocks the first launch because Seedee isn't signed with an Apple developer account. You only do this once.

Look for the Seedee icon in the menu bar: a small outlined square with a bar at the top and a dot at the lower right. Click it for the CD player, or right-click it for the menu. When a new version is out, "Download …" appears in that menu.

### Build it yourself

You need macOS 15 or later and Xcode 26 or later. The glass needs the macOS 26 SDK.

```sh
git clone https://github.com/bravohenry/seedee.git
cd seedee
scripts/build-app.sh
open build/Seedee.app
```

To keep Seedee, move `build/Seedee.app` to your Applications folder. A version you build yourself doesn't check for updates.

So far the app has been built only with Command Line Tools 27.0 beta and the macOS 26.5 SDK, and run only on Apple silicon with macOS 15 and 27. If it fails on your setup, please [open an issue](https://github.com/bravohenry/seedee/issues).

## Players

Seedee reads the system's Now Playing information, so it follows any app that reports there.

| Player | Status |
| --- | --- |
| Apple Music | Tested |
| Chrome | Tested with a local test page only. Lyrics started about half a second late on a new song |
| Spotify, NetEase Cloud Music, QQ Music, Kugou, Kuwo, Soda Music, foobar2000, Pear Desktop, IINA | Has code for each player's quirks. Not tested yet |

Web videos often come without an artist. Seedee doesn't look up lyrics for those by itself, but you can search.

## Limits

- **It reads Now Playing through a private interface.** Since macOS 15.4, ordinary apps can't read it. Seedee loads [mediaremote-adapter](https://github.com/ungive/mediaremote-adapter) through the system's own `/usr/bin/perl`. Apple could close this in any update, and it rules out the Mac App Store.
- **The glass uses private settings.** On macOS 26 and later, Seedee sets the undocumented `_variant` of `NSGlassEffectView` and adjusts the blur inside its `glassBackground` filter. If `_variant` goes away, Seedee uses the public glass style, which blurs what's behind it more. Before macOS 26 the background is a plain translucent color.
- **NetEase Cloud Music and QQ Music haven't approved this.** Seedee uses the interfaces behind their web pages. They are undocumented and can stop working at any time, and then Seedee moves on to its other sources. It reads lyrics only, never music, and has no connection to either company. To leave one out, delete it from `LyricsLibrary.sources`.
- **Lyrics belong to their owners.** [LRCLIB](https://lrclib.net) lets apps use its service, but that doesn't grant rights to the lyrics.
- **Apple Music translates some titles.** Depending on your store region, 《小幸运》 by 田馥甄 can show up as "A Little Happiness" by Hebe Tien. When unsure, Seedee asks Apple's public iTunes Search API for the original name, which allows about 20 requests a minute.

## Build on it

| Module | What it does |
| --- | --- |
| `LyricsCore` | Lyrics model, LRC / LRCX / TTML / Lyricsfile parsing, filtering, Chinese conversion, playback clock, song matching. Pure logic, no network |
| `LyricsSources` | Your choice for each song, local files, cache, AMLL TTML DB, NetEase Cloud Music, LRCLIB, QQ Music. Restores original titles, ranks matches, finds covers |
| `NowPlaying` | Reads what the system is playing |
| `LyricsOverlay` | The floating window and its display modes |
| `Seedee` | The menu bar app: CD player, menu, settings, search, and lyrics window |

```sh
swift test                                                         # lyrics engine tests
log stream --level debug --predicate 'subsystem == "Seedee"'       # sync log
```

**Add a display mode.** Add a case to `LyricsMode` and write a `LyricsStage`. The engine and window stay the same, and the menu picks it up.

**Add a language.** Interface text is written in Simplified Chinese in the code, with translations in `App/<language>.lproj`. Copy `App/en.lproj`, translate it, and add the language code to `CFBundleLocalizations` in `App/Info.plist`. Anything untranslated shows in Chinese.

## License

[GPL-3.0-only](LICENSE), except for a file marked MPL-2.0 at the top. Fonts, dictionaries, sounds, and other third-party parts are listed in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
