# Kikoeta

[简体中文](README.md) | [繁體中文](README.zh-Hant.md) | [English](README.en.md) | [日本語](README.ja.md) | [Русский](README.ru.md)

面向 ASMR 音声的本地收听客户端，支持 **asmr.one**、**DLsite Play** 与基于 **kikoeru-express** 的自建站点，在 Windows 和 Android 上提供浏览、播放、同步歌词、听写翻译联动与跨设备资料管理。

[![GitHub release](https://img.shields.io/github/v/release/chenflxs/kikoeta?display_name=tag&label=%E6%9C%80%E6%96%B0%E7%89%88%E6%9C%AC)](https://github.com/chenflxs/kikoeta/releases) [![License](https://img.shields.io/github/license/chenflxs/kikoeta)](LICENSE) [![Flutter](https://img.shields.io/badge/Flutter-Material%203-02569B?logo=flutter)](https://flutter.dev/) [![Rust](https://img.shields.io/badge/Rust-Core-000000?logo=rust)](https://www.rust-lang.org/) [![下载量](https://img.shields.io/github/downloads/chenflxs/kikoeta/total?label=%E4%B8%8B%E8%BD%BD%E9%87%8F)](https://github.com/chenflxs/kikoeta/releases)

> [!WARNING]
> 本项目为非官方个人项目，仅供学习与本地收听使用。服务端接口及其可用性可能随时变动，请遵守相关服务的使用规则。

[下载使用](#下载使用) · [功能](#功能) · [听写翻译](#使用听写翻译) · [远程歌词库](#使用远程歌词库) · [开发说明](#开发说明)

## 核心特点

如果你正在挑选音声客户端，Kikoeta 主要围绕下面几个场景设计：

- **支持 DLsite Play 直连**：可直接登录正版 DLsite Play 账号浏览、搜索和播放已购作品，并管理收藏与列表，不需要先手动下载再自建媒体库。
- **生肉听写翻译 + 远程歌词库闭环**：除翻译已有字幕外，还可连接外部 [kikoeta-transl](https://github.com/chenflxs/kikoeta-transl) 服务，从详情页一键提交无字幕音频进行听写与翻译并自动入库（支持优先匹配无效果音音轨，并在听写翻译页内置 KT 简易控制台远程调整配置）；配合开箱即用的公益远程歌词库、自建 [kikoeta-LLS](https://github.com/chenflxs/kikoeta-LLS) 或客户端自带的局域网歌词库广播，多设备按需拉取歌词，无需在手机本地存放大体积歌词包。
- **面向音声听感的播放控制**：内置 10 段均衡器、两级响度增强、防炸耳保护、A-B 循环、声道翻转与单声道合并、歌词全文搜索与跳过空行、自定义快进/快退步长（5s–60s）、定时关闭结束前渐弱、Android 忽略音频焦点以及弱网断线自动重连续播。
- **轻量与跨端同步**：采用 Flutter + Rust 核心，在老旧设备与便携播放器上保持较低资源占用；收藏、歌单、黑名单、历史与偏好支持本地备份导出，WebDAV 云同步支持用户数据及可选的歌词库增量同步。

## 界面预览

### 桌面端

| 首页 | 播放器 |
| --- | --- |
| ![桌面端首页，展示搜索、筛选与作品流](docs/image/首页-横屏.png) | ![普通横屏播放器](docs/image/播放器-普通横屏.png) |
| **作品详情** | **播放器（暗色模式）** |
| ![作品详情页，展示继续播放入口与曲目树](docs/image/作品详情.png) | ![暗色模式横屏播放器](docs/image/播放器-暗色模式.png) |

### Android

<table>
  <tr>
    <th width="33%">首页</th>
    <th width="33%">播放器封面</th>
    <th width="33%">播放器歌词</th>
  </tr>
  <tr>
    <td><img src="docs/image/首页-竖屏.png" alt="Android 首页作品流" width="100%"></td>
    <td><img src="docs/image/播放器-封面页-竖屏.png" alt="Android 播放器封面页" width="100%"></td>
    <td><img src="docs/image/播放器-字幕页-竖屏.png" alt="Android 播放器歌词页" width="100%"></td>
  </tr>
</table>

#### 横屏播放器（仅手机/超宽屏）

<img src="docs/image/播放器-宽屏横屏.png" alt="手机横屏播放器，同时展示播放控制与同步歌词" width="100%">

<details>
<summary>更多截图：设置与播放工具</summary>

<table>
  <tr>
    <th width="50%">账号登录与自建站点</th>
    <th width="50%">HTTP 网络代理</th>
  </tr>
  <tr>
    <td><img src="docs/image/登录页.png" alt="账号登录与自建站点设置" width="100%"></td>
    <td><img src="docs/image/网络代理.png" alt="HTTP 网络代理设置" width="100%"></td>
  </tr>
  <tr>
    <th>10 段均衡器</th>
    <th>定时关闭</th>
  </tr>
  <tr>
    <td><img src="docs/image/均衡器.png" alt="10 段均衡器设置" width="100%"></td>
    <td><img src="docs/image/定时关闭.png" alt="定时关闭设置" width="100%"></td>
  </tr>
  <tr>
    <th>音频工具（声道 / 防炸耳 / A-B 循环）</th>
    <th>歌词全文搜索</th>
  </tr>
  <tr>
    <td><img src="docs/image/音频工具.png" alt="音频工具设置" width="100%"></td>
    <td><img src="docs/image/歌词搜索.png" alt="播放器歌词全文搜索" width="100%"></td>
  </tr>
</table>

<p align="center">
  <img src="docs/image/歌词快捷设置.png" alt="歌词快捷设置" width="600"><br>
  歌词快捷设置
</p>

</details>

## 功能

### 找到想听的作品

- **多服务端切换**：支持 asmr.one、DLsite Play 与自建 `kikoeru-express` 站点，支持账号登录（自建站账密可选）与 HTTP 网络代理。
- **浏览与筛选**：支持标题、标签、社团、声优搜索与 `$` 高级搜索联想（适配桌面键盘操作），支持热门、推荐、随机排序、年龄分级、字幕筛选及相似作品发现。
- **减少干扰**：支持 SFW 模式、黑名单过滤、搜索历史，以及复制 RJ 号后直接发起搜索。
- **收藏与社区交互**：支持作品打分与标记评论、收藏页关键词搜索与年龄分级筛选、一次性将作品加入多个播放列表（并标识已存在列表）；登录 asmr.one 后支持添加灰色标签及点赞/点踩。

### 围绕聆听设计

- **曲目与离线播放**：曲目树支持音频类型偏好、播放队列、拖动排序、断点续传下载、已下载作品批量打包导出（ZIP）与按作品记录续播进度（本机记录并支持自建站服务端同步），并支持图片、文本（含一键翻译与原文切换）、视频等附件预览或外部打开。
- **音频调校**：提供播放模式、音量、防炸耳保护（限制最大音量并关闭响度增强）、A-B 循环、倍速播放（可在设置中开启入口）、声道翻转/合并、两级响度增强、10 段均衡器、自定义快进/快退步长（5s–60s）与弱网断线自动重连。
- **迷你播放器与同步歌词**：播放带歌词曲目时，迷你播放器实时显示当前歌词与曲目名，暂停时切回曲目名与作品名；歌词支持在线自动匹配、手动选择本地/在线歌词、全文搜索跳转、跳过空行、时间偏移与简繁转换，手机横屏可同时查看播放控制与歌词。
- **定时关闭**：支持倒计时、指定时间与当前曲目播放完毕后停止（支持设置 0–60 秒结束前音量渐弱，桌面端到时退出，移动端停止播放）。

### 本地资料与平台体验

- **本地存储与 WebDAV 同步**：本地保存收藏、播放/搜索历史、歌单、黑名单、翻译缓存与播放进度；收藏、歌单、黑名单、历史、偏好与远程歌词库配置支持导出便携备份及 WebDAV 跨设备同步（下载音频、本地歌词文件与站点凭据不包含在便携备份内），WebDAV 另提供可选的「同步歌词库」开关用于多设备增量同步歌词文件。
- **多引擎翻译与自动兜底**：作品标题、曲目名、自建源播放列表与已有歌词均可翻译，支持 Google、Microsoft、DeepL、Index-Translate 和 OpenAI 兼容服务；使用 Google 或 Microsoft 遇到失败或漏行时自动切换引擎重试。
- **Windows 桌面体验**：提供可锁定与**点击穿透**、可调字号/透明度/配色并跟随系统字体的桌面歌词（单行模式支持长句横向滚动，自动记忆窗口位置），默认使用 `Ctrl+Alt+K` 开关桌面歌词（可自定义快捷键）；支持系统托盘控制与鼠标右键触发长按操作。
- **Android 移动体验**：提供可拖动、锁定与**触控穿透**的悬浮歌词、锁屏与通知栏媒体控制（Jetpack Media3）、音频焦点管理（支持忽略音频焦点与其他应用混音）、耳机拔出暂停、播放时屏幕常亮、可选外置下载目录（`Documents/kikoeta`）、电池优化引导与运行日志导出。

## 支持平台

| 平台 | 状态 | 发布产物 |
| :--- | :--- | :--- |
| Windows x64 | 支持 | 安装程序（`.exe`） |
| Android arm64-v8a | 支持 | APK |
| Linux | 计划中（欢迎 PR） | - |
| macOS | 计划中（欢迎 PR） | - |
| iOS | 无计划（欢迎 PR） | 推荐使用 [kikoeru-app](https://number17.online/docs/kikoeru-app) 或 [KikoFlu](https://github.com/pa-jesusf/KikoFlu) |

## 快速开始

### 下载使用

前往 [GitHub Releases](https://github.com/chenflxs/kikoeta/releases) 下载对应平台的最新版本：

- **Windows**：运行 `windows-x64-setup.exe` 完成安装。
- **Android**：下载并安装 `arm64-v8a` APK。

### 使用 DLsite Play

在登录页选择「使用 DLsite Play 登录」，或在首页点击当前服务器名称切换至「DLsite Play」并应用。登录后即可浏览、搜索、播放账号内的已购作品，并管理收藏与列表。使用 Cookie 登录的详细步骤请查看 [DLsite Play 登录指引](docs/dlsite%20play%E7%99%BB%E5%BD%95%E6%8C%87%E5%BC%95.md)。

### 翻译已有歌词

在「设置 → 语言与翻译」中选择翻译引擎、源语言（可选）和目标语言，也支持通过「自定义语言」输入所选引擎支持的语言代码（如 `fr`、`pt-BR` 等）。

播放时打开「歌词设置 → 翻译歌词」，当前曲目歌词将分批翻译并显示进度。完成后译文以 LRC 格式保存到歌词库的 `RJ号-目标语言/` 目录（例如 `RJ123-zh-CN/`），保留原时间轴、曲目子目录与原歌词文件，在歌词库中可通过 `TL` 标记筛选译文。

### 使用听写翻译

听写翻译依赖独立的 [kikoeta-transl](https://github.com/chenflxs/kikoeta-transl) 服务（需单独下载、部署并启动），Kikoeta 负责提交任务、展示进度，并将生成的 LRC 自动写入本地歌词库：

1. 在 Windows 上启动 `kikoeta-transl` 后，在「更多 → 听写翻译」中选择「本地连接」（默认 `127.0.0.1:2370`），或填写远程服务的 `IP/域名:端口`；Android 端请选择网络连接并确保局域网/网络可达。
2. 听写翻译页内置 **KT 简易控制台**，连接后可直接在客户端内调整 `kikoeta-transl` 的常用配置，无需反复切回服务端修改。
3. 在作品详情页勾选要处理的音频（支持全选/反选/滑动选中），点击右上角「更多 → 听写翻译」，测试连接后即可加入队列；不勾选时将按[智能媒体匹配规则](docs/听写媒体匹配规则.md)自动选曲（优先匹配无效果音版本）。
4. 任务完成后回到歌词选择器即可使用自动导入的歌词；对接支持歌词写回的自建站时可将歌词存回原曲目旁，写回失败可单独重试而无需重新听写。

### 使用远程歌词库

#### 公益远程歌词库（开箱即用）

无需自行部署，可直接接入线上公益实例 `https://lls.elaina.us.kg`：

1. **客户端接入**：在「歌词库 → 导入 → 远程库」中直接填入 `https://lls.elaina.us.kg` 同步作品索引，播放匹配时按需下载歌词；客户端会自动附带安装标识，也可选填在公益站 `/settings` 生成的 16 位账号额度令牌，用于按账号归集配额并展示每日剩余额度。
2. **网页检索与分级**：浏览器访问 `https://lls.elaina.us.kg` 可按作品号或文件名检索并查看文件清单；未登录仅见全年龄内容，在 `/login` 使用 GitHub 登录后默认解锁 R15，Star `chenflxs/kikoeta` 后在 `/settings` 点击「重新检测 Star」可解锁完整分级浏览，并可获取或刷新账号额度令牌（7 日内限刷新 1 次）。**注意**：账号额度令牌仅用于客户端每日配额归集，不用于解锁分级，客户端直连公益站当前仅返回全年龄作品。
3. **配额与说明**：每个客户端标识或账号令牌每日 100 次只读请求（UTC+8 00:00 重置；作品索引不计次数，同一作品每天最多计 10 次，剩余额度不足时仍会保证完整拉取该作品的歌词）。公益站仅作尽力而为的公开分享，维护或高负载期间可能临时限流或暂停，不保证长期可用性与完整曲库覆盖；如需稳定、无限额、自管理或全分级客户端同步，请使用下方的自建服务。

#### 自建远程歌词库与局域网广播

如需在电脑或服务器上集中管理歌词，可部署独立的 [kikoeta-LLS](https://github.com/chenflxs/kikoeta-LLS) 远程歌词库（支持网页管理、歌词文件/ZIP 导入，以及接收 `kikoeta-transl` 自动上传）。管理、读取与上传均统一通过 **`2377` 端口**提供服务：

1. 启动 `kikoeta-LLS` 后，在浏览器访问 `http://服务器地址:2377` 管理歌词；安装与部署方法见它的 [README](https://github.com/chenflxs/kikoeta-LLS#readme)。
2. 在 Kikoeta 的「歌词库 → 导入 → 远程库」中填写 `http://服务器地址:2377`（本机填 `127.0.0.1`，手机填电脑局域网 IP），可按需填入访问令牌（连接限流或受保护的远程库时可展示每日配额）；导入后先同步作品索引，播放匹配时再按需下载歌词。
3. 如需 `kikoeta-transl` 自动上传，在 Transl 的「输出」页配置 `http://服务器地址:2377` 与上传凭据即可。

旧版管理地址 `2376` 与上传地址 `2378` 仍会转发到 `2377`。如果不部署独立服务，也可直接在「设置 → 歌词与桌面歌词」中开启 Kikoeta 自带的**歌词库广播**（`2377` 端口）供局域网内其他设备连接。接口细节见 [网络接口](docs/%E7%BD%91%E7%BB%9C%E6%8E%A5%E5%8F%A3.md)。

## 开发说明

### 从源码运行

环境要求：Flutter stable、Rust stable；构建 Android 需 Android SDK，构建 Windows 需 Visual Studio C++ 桌面开发工具链。

```bash
cd app
flutter pub get

# Windows
flutter run -d windows

# Android（连接设备或启动模拟器后）
flutter run
```

### 构建发布版

```bash
cd app

# Windows x64
flutter build windows --release

# Android arm64-v8a（含 Dart 混淆与符号文件）
flutter build apk --release --split-per-abi \
  --target-platform android-arm64 \
  --obfuscate --split-debug-info=build/symbols
```

### 技术栈

| 模块 | 方案 |
| :--- | :--- |
| UI | Flutter + Material 3 |
| 核心逻辑 | Rust + `flutter_rust_bridge` v2 |
| 音频播放 | `media_kit`（基于 libmpv） |
| 本地存储 | SQLite（`rusqlite`） |
| Android 媒体控制 | Jetpack Media3 前台服务 |

**为什么用 Rust**：倒不是为了 Rust 而 Rust，主要是两个现实需求：一是核心逻辑写一份给双端共用，省得 Windows 和 Android 各维护一套；二是不少人的主力听音声设备还是带 3.5mm 孔的老手机或便携播放器，配置不高，Rust 做底层解析和存储开销够小，老机器也能跑得动。

### 项目结构

```text
kikoeta/
├── app/                # Flutter 应用与 Rust 核心
│   ├── lib/            # Dart 源码
│   │   ├── ui/         # 零业务依赖的 UI 与交互底座（主题、动效、交互、原语）
│   │   ├── models/     # 数据模型
│   │   ├── state/      # 全局状态拆分扩展
│   │   ├── pages/      # 界面页面（大页面按子目录拆分 part）
│   │   ├── services/   # 业务与平台服务（大服务按子目录拆分 part）
│   │   ├── widgets/    # 业务公共组件
│   │   ├── sheets/     # 业务弹层
│   │   └── l10n/       # 多语言资源与标签译名
│   ├── rust/           # API、翻译、文本处理、代理与 SQLite 存储
│   ├── android/        # Android 原生媒体控制与悬浮歌词
│   └── windows/        # Windows 桌面壳
├── docs/               # 文档与界面截图
└── README*.md          # 各语言版本说明
```

详细源码定位请见 [文件功能索引](docs/文件功能索引.md)。

## 开发计划

- [x] 基于 `kikoeta-transl` 的听写翻译队列、智能媒体匹配与 KT 简易控制台
- [x] 独立远程歌词库（`kikoeta-LLS`，单端口 2377）与客户端歌词库广播
- [x] 本地数据备份与 WebDAV 云同步
- [x] 作品下载与断点续传
- [x] DLsite Play 登录与已购作品收听
- [ ] 自建站（`kikoeru-express`）翻译歌词写回正式上线
- [ ] Linux 与 macOS 客户端

## 致谢

- 参考了 [Kikoeru](https://github.com/kikoeru-project) 的设计与实现。
- 感谢 [asmr.one](https://asmr.one) 长期提供音声作品的在线收听与下载服务。
- 感谢 [kikoeru-express](https://github.com/Number178/kikoeru-express) 及社区维护者为自建流媒体生态提供开放后端。

## 其他

本项目目前处于 `0.x.x` 活跃迭代与打磨阶段。如果你需要 iOS / macOS / Linux 全平台支持，或更看重成熟稳定的开箱即用体验，也可以了解社区项目 [KikoFlu](https://github.com/pa-jesusf/KikoFlu)。

## Star History

<a href="https://www.star-history.com/?repos=chenflxs%2Fkikoeta&type=date&legend=top-left">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://api.star-history.com/chart?repos=chenflxs/kikoeta&type=date&theme=dark&legend=top-left&sealed_token=Xw9j97CVF4YrO7P_wRPptYeOdEvRh5X2FREFOLlWYl9UA42VMg33bjIef_WQl19FdXgvKk-BKkEZt6THPvd4MgH38rVpyLU01qdcU5ltJJrvUz9WywjvqHKJNEPu-DBJ15jjrVs_GxEZvI3snPF055YyqAD5g9aqsAEA_7rpiqv_6ZyeUiCEVEZ1crRC" />
    <source media="(prefers-color-scheme: light)" srcset="https://api.star-history.com/chart?repos=chenflxs/kikoeta&type=date&legend=top-left&sealed_token=Xw9j97CVF4YrO7P_wRPptYeOdEvRh5X2FREFOLlWYl9UA42VMg33bjIef_WQl19FdXgvKk-BKkEZt6THPvd4MgH38rVpyLU01qdcU5ltJJrvUz9WywjvqHKJNEPu-DBJ15jjrVs_GxEZvI3snPF055YyqAD5g9aqsAEA_7rpiqv_6ZyeUiCEVEZ1crRC" />
    <img alt="Star History Chart" src="https://api.star-history.com/chart?repos=chenflxs/kikoeta&type=date&legend=top-left&sealed_token=Xw9j97CVF4YrO7P_wRPptYeOdEvRh5X2FREFOLlWYl9UA42VMg33bjIef_WQl19FdXgvKk-BKkEZt6THPvd4MgH38rVpyLU01qdcU5ltJJrvUz9WywjvqHKJNEPu-DBJ15jjrVs_GxEZvI3snPF055YyqAD5g9aqsAEA_7rpiqv_6ZyeUiCEVEZ1crRC" />
  </picture>
</a>

## 许可

[GPL-3.0](LICENSE) © 2026 chenflxs
