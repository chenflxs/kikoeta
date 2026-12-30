# Kikoeta

[简体中文](README.md) | [繁體中文](README.zh-Hant.md) | [English](README.en.md) | [日本語](README.ja.md) | [Русский](README.ru.md)

專為 ASMR 音聲設計的本機聆聽用戶端，支援 **asmr.one**、**DLsite Play** 與基於 **kikoeru-express** 的自架站點，在 Windows 和 Android 上提供瀏覽、播放、同步歌詞、聽寫翻譯聯動與跨裝置資料管理。

[![GitHub release](https://img.shields.io/github/v/release/chenflxs/kikoeta?display_name=tag&label=%E6%9C%80%E6%96%B0%E7%89%88%E6%9C%AC)](https://github.com/chenflxs/kikoeta/releases) [![License](https://img.shields.io/github/license/chenflxs/kikoeta)](LICENSE) [![Flutter](https://img.shields.io/badge/Flutter-Material%203-02569B?logo=flutter)](https://flutter.dev/) [![Rust](https://img.shields.io/badge/Rust-Core-000000?logo=rust)](https://www.rust-lang.org/) [![下載量](https://img.shields.io/github/downloads/chenflxs/kikoeta/total?label=%E4%B8%8B%E8%BC%89%E9%87%8F)](https://github.com/chenflxs/kikoeta/releases)

> [!WARNING]
> 本專案為非官方個人專案，僅供學習與個人聆聽使用。伺服器 API 及其可用性可能隨時變動，請遵守相關服務的使用規則。

[下載使用](#下載使用) · [功能](#功能) · [聽寫翻譯](#使用聽寫翻譯) · [遠端歌詞庫](#使用遠端歌詞庫) · [開發說明](#開發說明)

## 核心特色

如果你正在挑選音聲用戶端，Kikoeta 主要圍繞以下幾個場景設計：

- **支援 DLsite Play 直連**：可直接登入正版 DLsite Play 帳號瀏覽、搜尋和播放已購作品，並管理收藏與清單，不需要先手動下載再自架媒體庫。
- **生肉聽寫翻譯 + 遠端歌詞庫閉環**：除翻譯既有字幕外，還可連接外部 [kikoeta-transl](https://github.com/chenflxs/kikoeta-transl) 服務，從詳細頁一鍵提交無字幕音訊進行聽寫與翻譯並自動入庫（支援優先匹配無效果音音軌，並在聽寫翻譯頁內建 KT 簡易控制台遠端調整設定）；配合開箱即用的公益遠端歌詞庫、自架 [kikoeta-LLS](https://github.com/chenflxs/kikoeta-LLS) 或用戶端自帶的區域網路歌詞庫廣播，多裝置按需拉取歌詞，無需在手機本機存放大型歌詞包。
- **面向音聲聽感的播放控制**：內建 10 段等化器、兩級響度增強、防炸耳保護、A-B 循環、聲道翻轉與單聲道合併、歌詞全文搜尋與跳過空行、自訂快進／快退步長（5s–60s）、定時關閉結束前漸弱、Android 忽略音訊焦點以及弱網斷線自動重連續播。
- **輕量與跨端同步**：採用 Flutter + Rust 核心，在老舊裝置與可攜式播放器上保持較低資源佔用；收藏、歌單、黑名單、歷史與偏好支援本機備份匯出，WebDAV 雲端同步支援使用者資料及可選的歌詞庫增量同步。

## 介面預覽

### 桌面版

| 首頁 | 播放器 |
| --- | --- |
| ![桌面版首頁，顯示搜尋、篩選與作品列表](docs/image/首页-横屏.png) | ![一般橫向播放器](docs/image/播放器-普通横屏.png) |
| **作品詳細資訊** | **播放器（深色模式）** |
| ![作品詳細頁，顯示繼續播放入口與曲目樹](docs/image/作品详情.png) | ![深色模式橫向播放器](docs/image/播放器-暗色模式.png) |

### Android

<table>
  <tr>
    <th width="33%">首頁</th>
    <th width="33%">播放器封面</th>
    <th width="33%">播放器歌詞</th>
  </tr>
  <tr>
    <td><img src="docs/image/首页-竖屏.png" alt="Android 首頁作品列表" width="100%"></td>
    <td><img src="docs/image/播放器-封面页-竖屏.png" alt="Android 播放器封面頁" width="100%"></td>
    <td><img src="docs/image/播放器-字幕页-竖屏.png" alt="Android 播放器歌詞頁" width="100%"></td>
  </tr>
</table>

#### 橫向播放器（僅手機／超寬螢幕）

<img src="docs/image/播放器-宽屏横屏.png" alt="手機橫向播放器，同時顯示播放控制與同步歌詞" width="100%">

<details>
<summary>更多截圖：設定與播放工具</summary>

<table>
  <tr>
    <th width="50%">帳號登入與自架站點</th>
    <th width="50%">HTTP 網路代理</th>
  </tr>
  <tr>
    <td><img src="docs/image/登录页.png" alt="帳號登入與自架站點設定" width="100%"></td>
    <td><img src="docs/image/网络代理.png" alt="HTTP 網路代理設定" width="100%"></td>
  </tr>
  <tr>
    <th>10 段等化器</th>
    <th>睡眠計時器</th>
  </tr>
  <tr>
    <td><img src="docs/image/均衡器.png" alt="10 段等化器設定" width="100%"></td>
    <td><img src="docs/image/定时关闭.png" alt="睡眠計時器設定" width="100%"></td>
  </tr>
  <tr>
    <th>音訊工具（聲道／防炸耳／A-B 循環）</th>
    <th>歌詞全文搜尋</th>
  </tr>
  <tr>
    <td><img src="docs/image/音频工具.png" alt="音訊工具設定" width="100%"></td>
    <td><img src="docs/image/歌词搜索.png" alt="播放器歌詞全文搜尋" width="100%"></td>
  </tr>
</table>

<p align="center">
  <img src="docs/image/歌词快捷设置.png" alt="歌詞快捷設定" width="600"><br>
  歌詞快捷設定
</p>

</details>

## 功能

### 找到想聽的作品

- **多伺服器切換**：支援 asmr.one、DLsite Play 與自架 `kikoeru-express` 站點，支援帳號登入（自架站帳密可選）與 HTTP 網路代理。
- **瀏覽與篩選**：支援標題、標籤、社團、聲優搜尋與 `$` 進階搜尋聯想（適配桌面鍵盤操作），支援熱門、推薦、隨機排序、年齡分級、字幕篩選及相似作品發現。
- **減少干擾**：支援 SFW 模式、黑名單篩選、搜尋歷史，以及複製 RJ 編號後直接發起搜尋。
- **收藏與社群互動**：支援作品評分與標記評論、收藏頁關鍵字搜尋與年齡分級篩選、一次將作品加入多個播放清單（並標識已存在清單）；登入 asmr.one 後支援新增灰色標籤及按讚／倒讚。

### 圍繞聆聽設計

- **曲目與離線播放**：曲目樹支援音訊類型偏好、播放佇列、拖曳排序、斷點續傳下載、已下載作品批次打包匯出（ZIP）與依作品記錄續播進度（本機記錄並支援自架站服務端同步），並支援圖片、文字（含一鍵翻譯與原文切換）、影片等附件預覽或外部開啟。
- **音訊調校**：提供播放模式、音量、防炸耳保護（限制最大音量並關閉響度增強）、A-B 循環、倍速播放（可在設定中開啟入口）、聲道翻轉／合併、兩級響度增強、10 段等化器、自訂快進／快退步長（5s–60s）與弱網斷線自動重連。
- **迷你播放器與同步歌詞**：播放帶歌詞曲目時，迷你播放器即時顯示目前歌詞與曲目名稱，暫停時切回曲目名稱與作品名稱；歌詞支援線上自動匹配、手動選擇本機／線上歌詞、全文搜尋跳轉、跳過空行、時間偏移與簡繁轉換，手機橫向可同時檢視播放控制與歌詞。
- **睡眠計時器**：支援倒數、指定時間與目前曲目播放完畢後停止（支援設定 0–60 秒結束前音量漸弱，桌面版到時結束程式，行動版停止播放）。

### 本機資料與平台體驗

- **本機儲存與 WebDAV 同步**：本機儲存收藏、播放／搜尋歷史、歌單、黑名單、翻譯快取與播放進度；收藏、歌單、黑名單、歷史、偏好與遠端歌詞庫設定支援匯出可攜式備份及 WebDAV 跨裝置同步（下載音訊、本機歌詞檔案與站點憑證不包含在可攜式備份內），WebDAV 另提供可選的「同步歌詞庫」開關用於多裝置增量同步歌詞檔案。
- **多引擎翻譯與自動兜底**：作品標題、曲目名稱、自架源播放清單與既有歌詞均可翻譯，支援 Google、Microsoft、DeepL、Index-Translate 和 OpenAI 相容服務；使用 Google 或 Microsoft 遇到失敗或漏行時自動切換引擎重試。
- **Windows 桌面體驗**：提供可鎖定與**點擊穿透**、可調字級／透明度／配色並跟隨系統字型的桌面歌詞（單行模式支援長句橫向捲動，自動記憶視窗位置），預設使用 `Ctrl+Alt+K` 開關桌面歌詞（可自訂快速鍵）；支援系統匣控制與滑鼠右鍵觸發長按操作。
- **Android 行動體驗**：提供可拖曳、鎖定與**觸控穿透**的懸浮歌詞、鎖定畫面與通知列媒體控制（Jetpack Media3）、音訊焦點管理（支援忽略音訊焦點與其他應用程式混音）、耳機拔出暫停、播放時螢幕恆亮、可選外接下載目錄（`Documents/kikoeta`）、電池最佳化引導與執行日誌匯出。

## 支援平台

| 平台 | 狀態 | 發佈檔案 |
| :--- | :--- | :--- |
| Windows x64 | 支援 | 安裝程式（`.exe`） |
| Android arm64-v8a | 支援 | APK |
| Linux | 規劃中（歡迎 PR） | - |
| macOS | 規劃中（歡迎 PR） | - |
| iOS | 暫無計畫（歡迎 PR） | 建議使用 [kikoeru-app](https://number17.online/docs/kikoeru-app) 或 [KikoFlu](https://github.com/pa-jesusf/KikoFlu) |

## 快速開始

### 下載使用

前往 [GitHub Releases](https://github.com/chenflxs/kikoeta/releases) 下載對應平台的最新版本：

- **Windows**：執行 `windows-x64-setup.exe` 完成安裝。
- **Android**：下載並安裝 `arm64-v8a` APK。

### 使用 DLsite Play

在登入頁面選擇「使用 DLsite Play 登入」，也可以在首頁點選目前的伺服器名稱，切換至「DLsite Play」並套用。登入後即可瀏覽、搜尋、播放帳號內的已購作品，並管理收藏與清單。使用 Cookie 登入的詳細步驟請見 [DLsite Play 登入指引](docs/dlsite%20play%E7%99%BB%E5%BD%95%E6%8C%87%E5%BC%95.md)（簡體中文）。

### 翻譯現有歌詞

在「設定 → 語言與翻譯」中選擇翻譯引擎、來源語言（可選）和目標語言，也支援透過「自訂語言」輸入所選引擎支援的語言代碼（如 `fr`、`pt-BR` 等）。

播放時開啟「歌詞設定 → 翻譯歌詞」，目前曲目歌詞將分批翻譯並顯示進度。完成後譯文以 LRC 格式儲存到歌詞庫的 `RJ編號-目標語言/` 目錄（例如 `RJ123-zh-CN/`），保留原時間軸、曲目子目錄與原歌詞檔案，在歌詞庫中可透過 **TL** 標記篩選譯文。

### 使用聽寫翻譯

聽寫翻譯依賴獨立的 [kikoeta-transl](https://github.com/chenflxs/kikoeta-transl) 服務（需另行下載、部署並啟動），Kikoeta 負責提交任務、顯示進度，並將產生的 LRC 自動寫入本機歌詞庫：

1. 在 Windows 上啟動 `kikoeta-transl` 後，在「更多 → 聽寫翻譯」中選擇「本機連線」（預設 `127.0.0.1:2370`），或填入遠端服務的 `IP／網域:連接埠`；Android 端請選擇網路連線並確保區域網路／網路可達。
2. 聽寫翻譯頁內建 **KT 簡易控制台**，連線後可直接在用戶端內調整 `kikoeta-transl` 的常用設定，無需反覆切回服務端修改。
3. 在作品詳細頁勾選要處理的音訊（支援全選／反選／滑動選取），點擊右上角「更多 → 聽寫翻譯」，測試連線後即可加入佇列；不勾選時將按[智慧媒體匹配規則](docs/听写媒体匹配规则.md)自動選曲（優先匹配無效果音版本）。
4. 任務完成後回到歌詞選擇器即可使用自動匯入的歌詞；對接支援歌詞寫回的自架站時可將歌詞存回原曲目旁，寫回失敗可單獨重試而無需重新聽寫。

### 使用遠端歌詞庫

#### 公益遠端歌詞庫（開箱即用）

無需自行部署，可直接接入線上公益實例 `https://lls.elaina.us.kg`：

1. **用戶端接入**：在「歌詞庫 → 匯入 → 遠端庫」中直接填入 `https://lls.elaina.us.kg` 同步作品索引，播放匹配時按需下載歌詞；用戶端會自動附帶安裝識別碼，也可選填在公益站 `/settings` 產生的 16 位帳號額度權杖，用於依帳號歸集配額並顯示每日剩餘額度。
2. **網頁檢索與分級**：瀏覽器造訪 `https://lls.elaina.us.kg` 可依作品號或檔名檢索並查看檔案清單；未登入僅見全年齡內容，在 `/login` 使用 GitHub 登入後預設解鎖 R15，Star `chenflxs/kikoeta` 後在 `/settings` 點擊「重新檢測 Star」可解鎖完整分級瀏覽，並可取得或重新整理帳號額度權杖（7 日內限重新整理 1 次）。**注意**：帳號額度權杖僅用於用戶端每日配額歸集，不用於解鎖分級，用戶端直連公益站目前僅傳回全年齡作品。
3. **配額與說明**：每個用戶端識別碼或帳號權杖每日 100 次唯讀請求（UTC+8 00:00 重設；作品索引不計次數，同一作品每天最多計 10 次，剩餘額度不足時仍會保證完整拉取該作品的歌詞）。公益站僅作盡力而為的公開分享，維護或高負載期間可能暫時限流或停用，不保證長期可用性與完整曲庫覆蓋；如需穩定、無限額、自管理或全分級用戶端同步，請使用下方的自架服務。

#### 自架遠端歌詞庫與區域網路廣播

如需在電腦或伺服器上集中管理歌詞，可部署獨立的 [kikoeta-LLS](https://github.com/chenflxs/kikoeta-LLS) 遠端歌詞庫（支援網頁管理、歌詞檔案／ZIP 匯入，以及接收 `kikoeta-transl` 自動上傳）。管理、讀取與上傳均統一透過 **`2377` 連接埠**提供服務：

1. 啟動 `kikoeta-LLS` 後，在瀏覽器存取 `http://伺服器位址:2377` 管理歌詞；安裝與部署方法請見它的 [README](https://github.com/chenflxs/kikoeta-LLS#readme)。
2. 在 Kikoeta 的「歌詞庫 → 匯入 → 遠端庫」中填入 `http://伺服器位址:2377`（本機填 `127.0.0.1`，手機填電腦區域網路 IP），可按需填入存取權杖（連線限流或受保護的遠端庫時可顯示每日配額）；匯入後先同步作品索引，播放匹配時再按需下載歌詞。
3. 如需 `kikoeta-transl` 自動上傳，在 Transl 的「輸出」頁設定 `http://伺服器位址:2377` 與上傳憑證即可。

舊版管理位址 `2376` 與上傳位址 `2378` 仍會轉發到 `2377`。如果不部署獨立服務，也可直接在「設定 → 歌詞與桌面歌詞」中開啟 Kikoeta 自帶的**歌詞庫廣播**（`2377` 連接埠）供區域網路內其他裝置連線。介面細節請見 [網路介面](docs/%E7%BD%91%E7%BB%9C%E6%8E%A5%E5%8F%A3.md)（簡體中文）。

## 開發說明

### 從原始碼執行

環境需求：Flutter stable、Rust stable；建置 Android 需 Android SDK，建置 Windows 需 Visual Studio C++ 桌面開發工具鏈。

```bash
cd app
flutter pub get

# Windows
flutter run -d windows

# Android（連接裝置或啟動模擬器後）
flutter run
```

### 建置發佈版

```bash
cd app

# Windows x64
flutter build windows --release

# Android arm64-v8a（含 Dart 混淆與符號檔案）
flutter build apk --release --split-per-abi \
  --target-platform android-arm64 \
  --obfuscate --split-debug-info=build/symbols
```

### 技術架構

| 模組 | 方案 |
| :--- | :--- |
| UI | Flutter + Material 3 |
| 核心邏輯 | Rust + `flutter_rust_bridge` v2 |
| 音訊播放 | `media_kit`（基於 libmpv） |
| 本機儲存 | SQLite（`rusqlite`） |
| Android 媒體控制 | Jetpack Media3 前景服務 |

**為什麼用 Rust**：倒不是為了 Rust 而 Rust，主要出於兩個現實需求：一是核心邏輯寫一份給雙端共用，省得 Windows 和 Android 各維護一套；二是不少人的主力聽音聲裝置還是帶 3.5mm 孔的老手機或可攜式播放器，規格不高，Rust 做底層解析和儲存開銷夠小，老機器也跑得動。

### 專案結構

```text
kikoeta/
├── app/                # Flutter 應用程式與 Rust 核心
│   ├── lib/            # Dart 原始碼
│   │   ├── ui/         # 零業務依賴的 UI 與互動底座（主題、動效、互動、原語）
│   │   ├── models/     # 資料模型
│   │   ├── state/      # 全域狀態拆分擴充
│   │   ├── pages/      # 介面頁面（大頁面依子目錄拆分 part）
│   │   ├── services/   # 業務與平台服務（大服務依子目錄拆分 part）
│   │   ├── widgets/    # 業務共用元件
│   │   ├── sheets/     # 業務彈層
│   │   └── l10n/       # 多語言資源與標籤譯名
│   ├── rust/           # API、翻譯、文字處理、代理與 SQLite 儲存
│   ├── android/        # Android 原生媒體控制與懸浮歌詞
│   └── windows/        # Windows 桌面外殼
├── docs/               # 文件與介面截圖
└── README*.md          # 各語言版本的專案說明
```

詳細原始碼位置請見 [檔案功能索引](docs/文件功能索引.md)（簡體中文）。

## 開發計畫

- [x] 基於 `kikoeta-transl` 的聽寫翻譯佇列、智慧媒體匹配與 KT 簡易控制台
- [x] 獨立遠端歌詞庫（`kikoeta-LLS`，單一連接埠 2377）與用戶端歌詞庫廣播
- [x] 本機資料備份與 WebDAV 雲端同步
- [x] 作品下載與斷點續傳
- [x] DLsite Play 登入與已購作品收聽
- [ ] 自架站（`kikoeru-express`）翻譯歌詞寫回正式上線
- [ ] Linux 與 macOS 用戶端

## 致謝

- 參考了 [Kikoeru](https://github.com/kikoeru-project) 的設計與實作。
- 感謝 [asmr.one](https://asmr.one) 長期提供音聲作品的線上聆聽與下載服務。
- 感謝 [kikoeru-express](https://github.com/Number178/kikoeru-express) 及社群維護者，為自架串流媒體生態提供開放後端。

## 其他

本專案目前處於 `0.x.x` 活躍迭代與打磨階段。如果你需要 iOS / macOS / Linux 全平台支援，或更看重成熟穩定的開箱即用體驗，也可以了解社群專案 [KikoFlu](https://github.com/pa-jesusf/KikoFlu)。

## Star History

<a href="https://www.star-history.com/?repos=chenflxs%2Fkikoeta&type=date&legend=top-left">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://api.star-history.com/chart?repos=chenflxs/kikoeta&type=date&theme=dark&legend=top-left&sealed_token=Xw9j97CVF4YrO7P_wRPptYeOdEvRh5X2FREFOLlWYl9UA42VMg33bjIef_WQl19FdXgvKk-BKkEZt6THPvd4MgH38rVpyLU01qdcU5ltJJrvUz9WywjvqHKJNEPu-DBJ15jjrVs_GxEZvI3snPF055YyqAD5g9aqsAEA_7rpiqv_6ZyeUiCEVEZ1crRC" />
    <source media="(prefers-color-scheme: light)" srcset="https://api.star-history.com/chart?repos=chenflxs/kikoeta&type=date&legend=top-left&sealed_token=Xw9j97CVF4YrO7P_wRPptYeOdEvRh5X2FREFOLlWYl9UA42VMg33bjIef_WQl19FdXgvKk-BKkEZt6THPvd4MgH38rVpyLU01qdcU5ltJJrvUz9WywjvqHKJNEPu-DBJ15jjrVs_GxEZvI3snPF055YyqAD5g9aqsAEA_7rpiqv_6ZyeUiCEVEZ1crRC" />
    <img alt="Star History Chart" src="https://api.star-history.com/chart?repos=chenflxs/kikoeta&type=date&legend=top-left&sealed_token=Xw9j97CVF4YrO7P_wRPptYeOdEvRh5X2FREFOLlWYl9UA42VMg33bjIef_WQl19FdXgvKk-BKkEZt6THPvd4MgH38rVpyLU01qdcU5ltJJrvUz9WywjvqHKJNEPu-DBJ15jjrVs_GxEZvI3snPF055YyqAD5g9aqsAEA_7rpiqv_6ZyeUiCEVEZ1crRC" />
  </picture>
</a>

## 授權

[GPL-3.0](LICENSE) © 2026 chenflxs
