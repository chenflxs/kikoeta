# Kikoeta

[简体中文](README.md) | [繁體中文](README.zh-Hant.md) | [English](README.en.md) | [日本語](README.ja.md) | [Русский](README.ru.md)

A local listening client for ASMR audio works, supporting **asmr.one**, **DLsite Play**, and self-hosted sites based on **kikoeru-express**. It brings browsing, playback, synchronized lyrics, transcription and translation integration, and cross-device data management to Windows and Android.

[![GitHub release](https://img.shields.io/github/v/release/chenflxs/kikoeta?display_name=tag&label=Latest%20release)](https://github.com/chenflxs/kikoeta/releases) [![License](https://img.shields.io/github/license/chenflxs/kikoeta)](LICENSE) [![Flutter](https://img.shields.io/badge/Flutter-Material%203-02569B?logo=flutter)](https://flutter.dev/) [![Rust](https://img.shields.io/badge/Rust-Core-000000?logo=rust)](https://www.rust-lang.org/) [![Downloads](https://img.shields.io/github/downloads/chenflxs/kikoeta/total?label=Downloads)](https://github.com/chenflxs/kikoeta/releases)

> [!WARNING]
> This is an unofficial personal project for learning and personal listening. Server APIs and their availability may change at any time. Please follow the rules of the services you use.

[Download](#download) · [Features](#features) · [Transcription and translation](#transcription-and-translation) · [Remote lyrics library](#remote-lyrics-library) · [Development](#development)

## Highlights

If you are choosing an ASMR client, Kikoeta is designed around these scenarios:

- **Direct DLsite Play support**: sign in with a licensed DLsite Play account to browse, search, and play purchased works, and manage favorites and lists — no need to download everything first and build a local library.
- **Transcription and translation for unsubtitled audio, plus a remote lyrics loop**: beyond translating existing subtitles, connect an external [kikoeta-transl](https://github.com/chenflxs/kikoeta-transl) service to submit unsubtitled audio for transcription and translation from the work page and import the result automatically (with priority matching for tracks without sound effects, and a simple KT console built into the transcription page for remote configuration); with the ready-to-use public remote lyrics library, self-hosted [kikoeta-LLS](https://github.com/chenflxs/kikoeta-LLS), or the client's built-in LAN lyrics library broadcast, multiple devices fetch lyrics on demand without storing large lyric packs on the phone.
- **Playback controls tuned for ASMR**: a 10-band equalizer, two levels of loudness boost, ear-blast limiter protection, A-B loop, channel swap and mono merge, full-text lyrics search and skipping blank lines, custom seek steps (5s–60s), sleep timer fade-out, an Android option to ignore audio focus, and automatic reconnect and resume on weak networks.
- **Lightweight and cross-device sync**: built on Flutter + a Rust core, keeping resource usage low on older devices and portable players; favorites, playlists, blacklists, history, and preferences support local backup export, and WebDAV sync supports both user data and optional incremental lyrics library sync.

## Screenshots

### Desktop

| Home | Player |
| --- | --- |
| ![Desktop home with search, filters, and works](docs/image/首页-横屏.png) | ![Standard landscape player](docs/image/播放器-普通横屏.png) |
| **Work details** | **Player (dark mode)** |
| ![Work details page showing resume entry and track tree](docs/image/作品详情.png) | ![Dark mode landscape player](docs/image/播放器-暗色模式.png) |

### Android

<table>
  <tr>
    <th width="33%">Home</th>
    <th width="33%">Player artwork</th>
    <th width="33%">Player lyrics</th>
  </tr>
  <tr>
    <td><img src="docs/image/首页-竖屏.png" alt="Android home showing works" width="100%"></td>
    <td><img src="docs/image/播放器-封面页-竖屏.png" alt="Android player artwork view" width="100%"></td>
    <td><img src="docs/image/播放器-字幕页-竖屏.png" alt="Android player lyrics view" width="100%"></td>
  </tr>
</table>

#### Landscape player (phones / ultrawide displays only)

<img src="docs/image/播放器-宽屏横屏.png" alt="Landscape player showing playback controls and synchronized lyrics together" width="100%">

<details>
<summary>More screenshots: settings and playback tools</summary>

<table>
  <tr>
    <th width="50%">Account login and self-hosted servers</th>
    <th width="50%">HTTP proxy</th>
  </tr>
  <tr>
    <td><img src="docs/image/登录页.png" alt="Account login and self-hosted server settings" width="100%"></td>
    <td><img src="docs/image/网络代理.png" alt="HTTP proxy settings" width="100%"></td>
  </tr>
  <tr>
    <th>10-band equalizer</th>
    <th>Sleep timer</th>
  </tr>
  <tr>
    <td><img src="docs/image/均衡器.png" alt="10-band equalizer settings" width="100%"></td>
    <td><img src="docs/image/定时关闭.png" alt="Sleep timer settings" width="100%"></td>
  </tr>
  <tr>
    <th>Audio tools (channels / limiter / A-B loop)</th>
    <th>Full-text lyrics search</th>
  </tr>
  <tr>
    <td><img src="docs/image/音频工具.png" alt="Audio tools settings" width="100%"></td>
    <td><img src="docs/image/歌词搜索.png" alt="Full-text lyrics search in player" width="100%"></td>
  </tr>
</table>

<p align="center">
  <img src="docs/image/歌词快捷设置.png" alt="Quick lyrics settings" width="600"><br>
  Quick lyrics settings
</p>

</details>

## Features

### Find something to listen to

- **Multiple servers**: asmr.one, DLsite Play, and self-hosted `kikoeru-express` sites, with account sign-in (credentials optional for self-hosted servers) and HTTP proxy support.
- **Browsing and filtering**: search by title, tag, circle, or voice actor, plus `$` advanced search suggestions (designed for desktop keyboards), popular, recommended, and random sorting, age ratings, subtitle filters, and similar-work discovery.
- **Less noise**: SFW mode, blacklist filtering, search history, and starting a search directly after copying an RJ ID.
- **Favorites and community**: rate works and flag comments, search favorites by keyword and filter by age rating, add a work to multiple playlists at once (with existing playlists marked); after signing in to asmr.one, add grey tags and vote tags up or down.

### Built for listening

- **Tracks and offline playback**: track trees with audio type preferences, playback queue, drag reordering, resumable downloads, batch ZIP export of downloaded works, and per-work playback resume (stored locally and synced with self-hosted servers), plus preview or external opening for images, text (with one-click translation and original toggle), video, and other attachments.
- **Audio tuning**: playback modes, volume, ear-blast limiter protection (caps max volume and disables boost), A-B loop, playback speed (the entry can be enabled in settings), channel swap/merge, two levels of loudness boost, a 10-band equalizer, custom seek steps (5s–60s), and automatic reconnect on weak networks.
- **Mini player and synchronized lyrics**: with a track that has lyrics, the mini player shows the current line and track title in real time, and switches back to the track and work titles when paused; lyrics support automatic online matching, manual selection of local or online lyrics, full-text lyrics search and jump, skipping blank lines, timing offset, and Simplified/Traditional Chinese conversion; phone landscape mode shows playback controls and lyrics together.
- **Sleep timer**: countdown, a specific time, or stop after the current track finishes, with optional pre-stop fade-out (0–60s; the desktop app exits when it fires, and the mobile app stops playback).

### Local data and platform experience

- **Local storage and WebDAV sync**: keep favorites, playback and search history, playlists, blacklists, translation caches, and playback progress locally; export favorites, playlists, blacklists, history, preferences, and remote lyrics library settings as a portable backup, or sync them across devices via WebDAV (downloaded audio, local lyric files, and site credentials are excluded from portable backups), while WebDAV also offers an optional **Sync lyrics library** toggle for incremental multi-device lyric file sync.
- **Multi-engine translation with automatic fallback**: translate work titles, track names, self-hosted playlist names, and existing lyrics with Google, Microsoft, DeepL, Index-Translate, and OpenAI-compatible services; when Google or Microsoft fails or misses lines, the app automatically retries with another engine.
- **Windows desktop experience**: desktop lyrics that can be locked and made **click-through**, with adjustable font size, opacity, and colors plus system font following (single-line mode scrolls long lines horizontally and remembers the window position); `Ctrl+Alt+K` toggles desktop lyrics by default (the shortcut is customizable); system tray controls and right-click-to-long-press are supported.
- **Android experience**: draggable, lockable, and **touch-through** floating lyrics, lock-screen and notification media controls (Jetpack Media3), audio focus management (including ignoring audio focus to mix with other apps), pause on headphone unplug, keep screen on during playback, optional external download folder (`Documents/kikoeta`), battery optimization guidance, and log export.

## Supported platforms

| Platform | Status | Release artifact |
| :--- | :--- | :--- |
| Windows x64 | Supported | Installer (`.exe`) |
| Android arm64-v8a | Supported | APK |
| Linux | Planned (PRs welcome) | - |
| macOS | Planned (PRs welcome) | - |
| iOS | Not planned (PRs welcome) | Consider [kikoeru-app](https://number17.online/docs/kikoeru-app) or [KikoFlu](https://github.com/pa-jesusf/KikoFlu) |

## Quick start

### Download

Get the latest version for your platform from [GitHub Releases](https://github.com/chenflxs/kikoeta/releases):

- **Windows**: run `windows-x64-setup.exe` to install.
- **Android**: download and install the `arm64-v8a` APK.

### DLsite Play

Choose **Sign in with DLsite Play** on the sign-in screen, or click the current server name on the home screen, switch to **DLsite Play**, and apply. Once signed in, you can browse, search, and play purchased works and manage favorites and lists. For Cookie sign-in steps, see the [DLsite Play sign-in guide](docs/dlsite%20play%E7%99%BB%E5%BD%95%E6%8C%87%E5%BC%95.md) (Simplified Chinese).

### Translate existing lyrics

Under **Settings → Language and translation**, choose a translation engine, source language (optional), and target language. You can also use **Custom language** to enter a code supported by the chosen engine (such as `fr` or `pt-BR`).

During playback, open **Lyrics settings → Translate lyrics**. The current track's lyrics are translated in batches with progress shown. Completed translations are saved as LRC under `RJ ID-target language/` in the lyrics library (for example `RJ123-zh-CN/`), keeping the original timing, track subfolders, and original lyrics file; filter translations with the **TL** mark in the lyrics library.

### Transcription and translation

Transcription and translation relies on the separate [kikoeta-transl](https://github.com/chenflxs/kikoeta-transl) service (download, deploy, and start it separately). Kikoeta submits tasks, shows progress, and writes the generated LRC into the local lyrics library automatically:

1. Start `kikoeta-transl` on Windows, then choose **Local connection** under **More → Transcription and translation** (default `127.0.0.1:2370`), or enter the `IP/domain:port` of a remote service. On Android, choose a network connection and make sure the LAN/network can reach it.
2. The transcription page includes a simple **KT console**; once connected, adjust common `kikoeta-transl` settings right in the client without switching back to the service.
3. On a work's detail page, select the audio to process (select all/invert/slide-select), then choose **More → Transcription and translation** in the upper-right corner, test the connection, and add the task to the queue; with nothing selected, Kikoeta picks tracks using the [transcription media matching rules](docs/听写媒体匹配规则.md) (preferring versions without sound effects).
4. When a task finishes, open the lyrics selector to use the automatically imported lyrics; on self-hosted sites that support lyrics writeback, save lyrics next to the original track, and retry a failed writeback separately without repeating transcription.

### Remote lyrics library

#### Public remote lyrics library (ready to use)

Connect directly to the hosted public instance `https://lls.elaina.us.kg` without deploying anything yourself:

1. **Client setup**: go to **Lyrics library → Import → Remote library** and enter `https://lls.elaina.us.kg` to sync the work index and download lyrics on demand; the client sends an installation ID automatically, and you can optionally enter a 16-character account quota token generated at `/settings` on the web app to group daily quota by account and display remaining daily quota.
2. **Web browsing & age rating**: open `https://lls.elaina.us.kg` in a browser to search by work ID or file name and inspect file lists; guests see general-audience works only, signing in with GitHub at `/login` unlocks R15 by default, and starring `chenflxs/kikoeta` then clicking **Re-check Star** in `/settings` unlocks full age-rating browsing as well as issuing/refreshing an account quota token (refreshable once every 7 days). **Note**: the account quota token is used solely for client daily quota accounting and does not unlock age ratings; direct client requests to the public instance currently return general-audience works only.
3. **Quota & availability**: 100 read requests per day per client ID or account token (resets at 00:00 UTC+8; index sync does not count against quota, each work is charged at most 10 times per day, and full lyrics for a work are still guaranteed to be fetched even when remaining quota is insufficient). The public instance is provided on a best-effort basis and may be rate-limited or paused temporarily during maintenance or high load, with no guarantee of long-term uptime or full catalog coverage; use the self-hosted options below for stable, unlimited, self-managed, or full-rating client sync.

#### Self-hosted remote lyrics library and LAN broadcast

To manage lyrics centrally on a computer or server, deploy the separate [kikoeta-LLS](https://github.com/chenflxs/kikoeta-LLS) remote lyrics library (web management, lyrics file / ZIP import, and receiving automatic uploads from `kikoeta-transl`). Management, reading, and upload all use port **`2377`**:

1. Start `kikoeta-LLS`, then open `http://server-address:2377` in a browser to manage lyrics; see its [README](https://github.com/chenflxs/kikoeta-LLS#readme) for installation and deployment.
2. In Kikoeta, go to **Lyrics library → Import → Remote library** and enter `http://server-address:2377` (use `127.0.0.1` on the same machine, or the computer's LAN IP from a phone), optionally adding an access token (daily quota usage is also shown when supported by rate-limited libraries); after importing, synchronize the work index first, and lyrics are downloaded on demand when matched during playback.
3. To let `kikoeta-transl` upload automatically, configure `http://server-address:2377` and upload credentials on Transl's **Output** page.

The legacy management address `2376` and upload address `2378` still forward to `2377`. If you prefer not to deploy a separate service, enable Kikoeta's built-in **lyrics library broadcast** (port `2377`) under **Settings → Lyrics and desktop lyrics** for other devices on the LAN. See [Network interfaces](docs/%E7%BD%91%E7%BB%9C%E6%8E%A5%E5%8F%A3.md) for API details (Simplified Chinese).

## Development

### Run from source

Requirements: Flutter stable and Rust stable. Android builds also require the Android SDK; Windows builds require the Visual Studio Desktop development with C++ toolchain specified by Flutter.

```bash
cd app
flutter pub get

# Windows
flutter run -d windows

# Android (connect a device or start an emulator first)
flutter run
```

### Release builds

```bash
cd app

# Windows x64
flutter build windows --release

# Android arm64-v8a (with Dart obfuscation and symbol files)
flutter build apk --release --split-per-abi \
  --target-platform android-arm64 \
  --obfuscate --split-debug-info=build/symbols
```

### Technology stack

| Component | Technology |
| :--- | :--- |
| UI | Flutter + Material 3 |
| Core logic | Rust + `flutter_rust_bridge` v2 |
| Audio playback | `media_kit` (based on libmpv) |
| Local storage | SQLite (`rusqlite`) |
| Android media controls | Jetpack Media3 foreground service |

**Why Rust**: Not for Rust's own sake. There are two practical reasons. First, one shared core for both platforms, so Windows and Android don't each maintain their own version. Second, many people still listen on old phones with a 3.5 mm jack or on portable players with modest specs, and Rust keeps low-level parsing and storage cheap enough to run on that hardware.

### Project structure

```text
kikoeta/
├── app/                # Flutter application and Rust core
│   ├── lib/            # Dart source code
│   │   ├── ui/         # Business-agnostic UI & interaction foundation (theme, motion, interaction, primitives)
│   │   ├── models/     # Data models
│   │   ├── state/      # Global state extensions
│   │   ├── pages/      # Pages (large pages split into part subdirectories)
│   │   ├── services/   # Business & platform services (large services split into part subdirectories)
│   │   ├── widgets/    # Shared business widgets
│   │   ├── sheets/     # Business bottom sheets
│   │   └── l10n/       # Localization resources and tag translations
│   ├── rust/           # APIs, translation, text processing, proxy, and SQLite storage
│   ├── android/        # Native Android media controls and floating lyrics
│   └── windows/        # Windows desktop shell
├── docs/               # Documentation and screenshots
└── README*.md          # Project READMEs in each language
```

See the [Source file index](docs/文件功能索引.md) (Chinese) for a detailed guide to the codebase.

## Roadmap

- [x] Transcription and translation queue, smart media matching, and the simple KT console based on `kikoeta-transl`
- [x] Standalone remote lyrics library (`kikoeta-LLS`, single port 2377) and client lyrics library broadcast
- [x] Local data backup and WebDAV cloud sync
- [x] Work downloads and resumable transfers
- [x] DLsite Play sign-in and listening to purchased works
- [ ] Official release of translation lyrics writeback for self-hosted `kikoeru-express` sites
- [ ] Linux and macOS clients

## Acknowledgments

- Inspired by the design and implementation of [Kikoeru](https://github.com/kikoeru-project).
- Thanks to [asmr.one](https://asmr.one) for providing online listening and downloads for ASMR works.
- Thanks to [kikoeru-express](https://github.com/Number178/kikoeru-express) and its maintainers for providing an open backend for self-hosted streaming.

## Other

The project is currently in an active `0.x.x` iteration and polish phase. If you need iOS / macOS / Linux support across the board, or prefer a mature, stable out-of-the-box experience, you may also want to look at the community project [KikoFlu](https://github.com/pa-jesusf/KikoFlu).

## Star History

<a href="https://www.star-history.com/?repos=chenflxs%2Fkikoeta&type=date&legend=top-left">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://api.star-history.com/chart?repos=chenflxs/kikoeta&type=date&theme=dark&legend=top-left&sealed_token=Xw9j97CVF4YrO7P_wRPptYeOdEvRh5X2FREFOLlWYl9UA42VMg33bjIef_WQl19FdXgvKk-BKkEZt6THPvd4MgH38rVpyLU01qdcU5ltJJrvUz9WywjvqHKJNEPu-DBJ15jjrVs_GxEZvI3snPF055YyqAD5g9aqsAEA_7rpiqv_6ZyeUiCEVEZ1crRC" />
    <source media="(prefers-color-scheme: light)" srcset="https://api.star-history.com/chart?repos=chenflxs/kikoeta&type=date&legend=top-left&sealed_token=Xw9j97CVF4YrO7P_wRPptYeOdEvRh5X2FREFOLlWYl9UA42VMg33bjIef_WQl19FdXgvKk-BKkEZt6THPvd4MgH38rVpyLU01qdcU5ltJJrvUz9WywjvqHKJNEPu-DBJ15jjrVs_GxEZvI3snPF055YyqAD5g9aqsAEA_7rpiqv_6ZyeUiCEVEZ1crRC" />
    <img alt="Star History Chart" src="https://api.star-history.com/chart?repos=chenflxs/kikoeta&type=date&legend=top-left&sealed_token=Xw9j97CVF4YrO7P_wRPptYeOdEvRh5X2FREFOLlWYl9UA42VMg33bjIef_WQl19FdXgvKk-BKkEZt6THPvd4MgH38rVpyLU01qdcU5ltJJrvUz9WywjvqHKJNEPu-DBJ15jjrVs_GxEZvI3snPF055YyqAD5g9aqsAEA_7rpiqv_6ZyeUiCEVEZ1crRC" />
  </picture>
</a>

## License

[GPL-3.0](LICENSE) © 2026 chenflxs
