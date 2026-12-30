# Kikoeta

[简体中文](README.md) | [繁體中文](README.zh-Hant.md) | [English](README.en.md) | [日本語](README.ja.md) | [Русский](README.ru.md)

ASMR 音声向けのローカル再生クライアント。**asmr.one**、**DLsite Play**、**kikoeru-express** ベースの自前サーバーに対応し、Windows と Android で作品の閲覧・再生、同期歌詞、文字起こし・翻訳の連携、端末間のデータ管理を提供します。

[![GitHub release](https://img.shields.io/github/v/release/chenflxs/kikoeta?display_name=tag&label=Latest%20release)](https://github.com/chenflxs/kikoeta/releases) [![License](https://img.shields.io/github/license/chenflxs/kikoeta)](LICENSE) [![Flutter](https://img.shields.io/badge/Flutter-Material%203-02569B?logo=flutter)](https://flutter.dev/) [![Rust](https://img.shields.io/badge/Rust-Core-000000?logo=rust)](https://www.rust-lang.org/) [![ダウンロード数](https://img.shields.io/github/downloads/chenflxs/kikoeta/total?label=%E3%83%80%E3%82%A6%E3%83%B3%E3%83%AD%E3%83%BC%E3%83%89%E6%95%B0)](https://github.com/chenflxs/kikoeta/releases)

> [!WARNING]
> 本プロジェクトは、学習と個人でのリスニングを目的とした非公式の個人プロジェクトです。サーバーの API や提供状況は予告なく変更される場合があります。各サービスの利用規則を守ってご利用ください。

[ダウンロード](#ダウンロード) · [機能](#機能) · [文字起こしと翻訳](#文字起こしと翻訳) · [リモート歌詞ライブラリ](#リモート歌詞ライブラリ) · [開発](#開発)

## 主な特徴

音声クライアントを選ぶとき、Kikoeta は次のような場面を中心に設計しています。

- **DLsite Play に直接対応**：正規の DLsite Play アカウントでログインし、購入済み作品の閲覧・検索・再生、お気に入りとリストの管理ができます。先にすべてダウンロードして自前のライブラリを構築する必要はありません。
- **字幕なし音声の文字起こし・翻訳とリモート歌詞の循環**：既存字幕の翻訳に加え、外部の [kikoeta-transl](https://github.com/chenflxs/kikoeta-transl) サービスに接続し、作品詳細ページから字幕なし音声を送信して文字起こし・翻訳し、自動で取り込めます（効果音なしトラックの優先マッチングに対応。文字起こしページには KT 簡易コンソールを内蔵し、設定をリモートで調整可能）。すぐ使える公開リモート歌詞ライブラリや自前構築の [kikoeta-LLS](https://github.com/chenflxs/kikoeta-LLS)、クライアント内蔵の LAN 歌詞ライブラリ配信と組み合わせれば、複数端末が必要に応じて歌詞を取得でき、スマートフォンに大きな歌詞パックを保存する必要はありません。
- **ASMR の聴感に合わせた再生コントロール**：10 バンドイコライザー、2 段階のラウドネスブースト、爆音防止リミッター、A-B リピート、チャンネル反転とモノラル統合、歌詞全文検索と空行スキップ、カスタム早送り・巻き戻しステップ（5s–60s）、スリープタイマー終了前のフェードアウト、Android のオーディオフォーカス無視、弱いネットワークでの自動再接続・再生継続。
- **軽量で端末間同期**：Flutter + Rust コアを採用し、古い端末やポータブルプレーヤーでもリソース使用量を低く抑えます。お気に入り、プレイリスト、ブラックリスト、履歴、設定はローカルバックアップの書き出しに対応し、WebDAV 同期ではユーザーデータに加えて任意で歌詞ライブラリの増分同期も行えます。

## スクリーンショット

### デスクトップ

| ホーム | プレーヤー |
| --- | --- |
| ![検索、絞り込み、作品一覧を表示するデスクトップのホーム画面](docs/image/首页-横屏.png) | ![通常の横向きプレーヤー](docs/image/播放器-普通横屏.png) |
| **作品詳細** | **プレーヤー（ダークモード）** |
| ![再生再開ボタンとトラックツリーを表示する作品詳細画面](docs/image/作品详情.png) | ![ダークモードの横向きプレーヤー](docs/image/播放器-暗色模式.png) |

### Android

<table>
  <tr>
    <th width="33%">ホーム</th>
    <th width="33%">プレーヤーのジャケット表示</th>
    <th width="33%">プレーヤーの歌詞表示</th>
  </tr>
  <tr>
    <td><img src="docs/image/首页-竖屏.png" alt="Android のホーム画面と作品一覧" width="100%"></td>
    <td><img src="docs/image/播放器-封面页-竖屏.png" alt="Android プレーヤーのジャケット画面" width="100%"></td>
    <td><img src="docs/image/播放器-字幕页-竖屏.png" alt="Android プレーヤーの歌詞画面" width="100%"></td>
  </tr>
</table>

#### 横向きプレーヤー（スマートフォン／ウルトラワイド画面のみ）

<img src="docs/image/播放器-宽屏横屏.png" alt="再生コントロールと同期歌詞を同時に表示する横向きプレーヤー" width="100%">

<details>
<summary>その他の画面：設定と再生ツール</summary>

<table>
  <tr>
    <th width="50%">ログインと自前サーバー</th>
    <th width="50%">HTTP プロキシ</th>
  </tr>
  <tr>
    <td><img src="docs/image/登录页.png" alt="アカウントのログインと自前サーバーの設定" width="100%"></td>
    <td><img src="docs/image/网络代理.png" alt="HTTP プロキシの設定" width="100%"></td>
  </tr>
  <tr>
    <th>10 バンドイコライザー</th>
    <th>スリープタイマー</th>
  </tr>
  <tr>
    <td><img src="docs/image/均衡器.png" alt="10 バンドイコライザーの設定" width="100%"></td>
    <td><img src="docs/image/定时关闭.png" alt="スリープタイマーの設定" width="100%"></td>
  </tr>
  <tr>
    <th>オーディオツール（チャンネル／リミッター／A-B リピート）</th>
    <th>歌詞全文検索</th>
  </tr>
  <tr>
    <td><img src="docs/image/音频工具.png" alt="オーディオツールの設定" width="100%"></td>
    <td><img src="docs/image/歌词搜索.png" alt="プレーヤーの歌詞全文検索" width="100%"></td>
  </tr>
</table>

<p align="center">
  <img src="docs/image/歌词快捷设置.png" alt="歌詞のクイック設定" width="600"><br>
  歌詞のクイック設定
</p>

</details>

## 機能

### 聴きたい作品を探す

- **複数サーバーの切り替え**：asmr.one、DLsite Play、自前の `kikoeru-express` サーバーに対応。アカウントログイン（自前サーバーはユーザー名・パスワード任意）と HTTP プロキシに対応します。
- **閲覧と絞り込み**：タイトル、タグ、サークル、声優での検索と `$` 高度検索の候補表示（デスクトップのキーボード操作に最適化）。人気・おすすめ・ランダム順、年齢区分、字幕フィルター、類似作品の発見に対応します。
- **ノイズを減らす**：SFW モード、ブラックリスト、検索履歴に対応。RJ 番号をコピーするとそのまま検索できます。
- **お気に入りとコミュニティ**：作品の評価とコメントへのフラグ、お気に入りのキーワード検索と年齢区分フィルター、1 つの作品を複数のプレイリストへまとめて追加（既存のリストを表示）。asmr.one にログインすると、グレーのタグの追加やタグへの賛成・反対投票もできます。

### リスニングのための機能

- **トラックとオフライン再生**：トラックツリーの音声形式優先、再生キュー、ドラッグでの並べ替え、レジューム対応ダウンロード、ダウンロード済み作品の一括 ZIP 書き出し、作品ごとの再生位置記憶（ローカル保存および自前サーバーとの同期に対応）。画像・テキスト（ワンクリック翻訳と原文切替に対応）・動画などの添付ファイルはプレビューまたは外部アプリで開けます。
- **オーディオ調整**：再生モード、音量、爆音防止リミッター（最大音量を制限しブーストを無効化）、A-B リピート、再生速度（設定で項目を表示可能）、チャンネル反転・統合、2 段階のラウドネスブースト、10 バンドイコライザー、カスタム早送り・巻き戻しステップ（5s–60s）、弱いネットワークでの自動再接続。
- **ミニプレーヤーと同期歌詞**：歌詞のあるトラックを再生すると、ミニプレーヤーに現在の歌詞とトラック名をリアルタイム表示し、一時停止時はトラック名と作品名に戻ります。歌詞はオンライン自動マッチング、ローカル／オンラインの手動選択、全文検索ジャンプ、空行スキップ、タイミングオフセット、簡体字・繁体字変換に対応。スマートフォンを横向きにすると再生コントロールと歌詞を同時に表示できます。
- **スリープタイマー**：カウントダウン、時刻指定、現在のトラックの再生終了後に停止（終了前 0–60 秒のフェードアウトに対応。デスクトップ版は終了、モバイル版は再生停止）。

### ローカルデータとプラットフォーム体験

- **ローカル保存と WebDAV 同期**：お気に入り、再生・検索履歴、プレイリスト、ブラックリスト、翻訳キャッシュ、再生位置をローカルに保存。お気に入り、プレイリスト、ブラックリスト、履歴、設定、リモート歌詞ライブラリ設定はポータブルバックアップとして書き出しや WebDAV での端末間同期ができ（ダウンロード済み音声、ローカル歌詞ファイル、サイト認証情報はポータブルバックアップに含まれません）、WebDAV には複数端末で歌詞ファイルを増分同期する任意の「歌詞ライブラリを同期」スイッチも備えています。
- **複数エンジン翻訳と自動フォールバック**：作品タイトル、トラック名、自前ソースのプレイリスト名、既存歌詞を翻訳できます。Google、Microsoft、DeepL、Index-Translate、OpenAI 互換サービスに対応。Google または Microsoft で失敗や行の欠落が発生した場合、自動的に別エンジンで再試行します。
- **Windows デスクトップ体験**：ロックと**クリック透過**に対応し、文字サイズ・不透明度・配色を調整でき、システムフォントに追従するデスクトップ歌詞（1 行モードでは長い文を横スクロール、ウィンドウ位置を記憶）。既定では `Ctrl+Alt+K` で表示・非表示を切り替え（ショートカット変更可）。システムトレイ操作と右クリックによる長押し操作に対応します。
- **Android 体験**：ドラッグ・ロック・**タッチ透過**に対応したフローティング歌詞、ロック画面と通知のメディア操作（Jetpack Media3）、オーディオフォーカス管理（オーディオフォーカスを無視して他アプリとミックス可能）、イヤホン抜去時の一時停止、再生中の画面常時点灯、任意の外部ダウンロードフォルダー（`Documents/kikoeta`）、バッテリー最適化の案内、実行ログの書き出し。

## 対応プラットフォーム

| プラットフォーム | 状況 | 配布形式 |
| :--- | :--- | :--- |
| Windows x64 | 対応 | インストーラー（`.exe`） |
| Android arm64-v8a | 対応 | APK |
| Linux | 対応予定（PR 歓迎） | - |
| macOS | 対応予定（PR 歓迎） | - |
| iOS | 対応予定なし（PR 歓迎） | [kikoeru-app](https://number17.online/docs/kikoeru-app) または [KikoFlu](https://github.com/pa-jesusf/KikoFlu) をご検討ください |

## はじめに

### ダウンロード

[GitHub Releases](https://github.com/chenflxs/kikoeta/releases) から、お使いのプラットフォーム向けの最新版をダウンロードしてください。

- **Windows**：`windows-x64-setup.exe` を実行してインストールします。
- **Android**：`arm64-v8a` の APK をダウンロードしてインストールします。

### DLsite Play を使う

ログイン画面で「DLsite Play でログイン」を選びます。ホーム画面のサーバー名を押し、「DLsite Play」を選んで「適用」を押すこともできます。ログイン後は購入済み作品の閲覧・検索・再生や、お気に入りとリストの管理ができます。Cookie でログインする手順は [DLsite Play ログインガイド](docs/dlsite%20play%E7%99%BB%E5%BD%95%E6%8C%87%E5%BC%95.md)（簡体字中国語）を参照してください。

### 既存の歌詞を翻訳する

「設定 → 言語と翻訳」で翻訳エンジン、翻訳元の言語（任意）、翻訳先の言語を選びます。「カスタム言語」では、選んだエンジンが対応する `fr` や `pt-BR` などの言語コードを入力できます。

再生中に「歌詞設定 → 歌詞を翻訳」を開くと、現在のトラックの歌詞を分割して翻訳し、進捗を表示します。完了した訳文は、元のタイムスタンプ・トラックのサブフォルダー・元の歌詞ファイルを保ったまま、歌詞ライブラリ内の `RJ番号-翻訳先言語/`（例：`RJ123-zh-CN/`）に LRC として保存されます。歌詞ライブラリでは **TL** で訳文を絞り込めます。

### 文字起こしと翻訳

文字起こしと翻訳には、独立した [kikoeta-transl](https://github.com/chenflxs/kikoeta-transl) サービスが必要です（別途ダウンロード・配置・起動してください）。Kikoeta はタスクの送信、進捗の表示、生成された LRC のローカル歌詞ライブラリへの自動保存を行います。

1. Windows で `kikoeta-transl` を起動し、**その他 → 文字起こしと翻訳** で「ローカル接続」を選びます（既定：`127.0.0.1:2370`）。リモートサービスの `IP／ドメイン:ポート` を入力することもできます。Android ではネットワーク接続を選び、LAN／ネットワークから到達できることを確認してください。
2. 文字起こしページには **KT 簡易コンソール** が内蔵されています。接続後は `kikoeta-transl` のよく使う設定をクライアント内で調整でき、サービス側に戻る必要はありません。
3. 作品詳細画面で処理する音声を選択し（全選択／反転／スライド選択）、右上の **その他 → 文字起こしと翻訳** から接続をテストしてキューに追加します。何も選択しない場合は、[文字起こし用メディアの選択ルール](docs/听写媒体匹配规则.md)に従って Kikoeta がトラックを選びます（効果音なし版を優先）。
4. タスク完了後、歌詞選択画面から自動インポートされた歌詞を利用できます。歌詞の書き戻しに対応する自前サーバーでは、元のトラックの隣に歌詞を保存でき、書き戻しに失敗しても文字起こしをやり直さずに個別に再試行できます。

### リモート歌詞ライブラリ

#### 公開リモート歌詞ライブラリ（すぐ使える）

自前でサーバーを構築しなくても、オンライン公開インスタンス `https://lls.elaina.us.kg` にそのまま接続できます。

1. **クライアント接続**：**歌詞ライブラリ → インポート → リモートライブラリ** で `https://lls.elaina.us.kg` を入力すると作品インデックスを同期し、再生時に必要な歌詞を取得します。クライアントはインストール識別子を自動送信し、Web 側の `/settings` で発行した 16 桁のアカウントクォータトークンを任意で入力してアカウント単位で日次クォータ集計・残量表示を行うこともできます。
2. **Web 検索と年齢区分**：ブラウザーで `https://lls.elaina.us.kg` を開くと作品番号やファイル名で検索しファイル一覧を確認できます。未ログイン時は全年齢作品のみ表示され、`/login` で GitHub ログインすると既定で R15 が解放されます。`chenflxs/kikoeta` に Star を付けて `/settings` で「再確認（重新检测 Star）」を実行すると全区分を閲覧でき、アカウントクォータトークンの発行・更新も行えます（更新は 7 日間に 1 回まで）。**注意**：アカウントクォータトークンはクライアントの日次クォータ集計専用であり年齢区分の解除には使われないため、クライアントからの直接接続では現在全年齢作品のみ返されます。
3. **クォータと注意事項**：クライアント識別子またはアカウントトークンごとに 1 日 100 リクエストまで（UTC+8 00:00 リセット；作品インデックスは回数に計上されず、同一作品は 1 日最大 10 回まで計上、残量が不足する場合でもその作品の歌詞は完全に取得できます）。公開インスタンスはベストエフォートで提供されており、メンテナンスや高負荷時には一時的に制限または停止する場合があり、長期稼働や全作品の網羅は保証されません。安定した無制限・自己管理・全区分のクライアント同期が必要な場合は下の自前構築をご利用ください。

#### 自前リモート歌詞ライブラリと LAN 配信

歌詞を PC やサーバーで一括管理したい場合は、独立した [kikoeta-LLS](https://github.com/chenflxs/kikoeta-LLS) リモート歌詞ライブラリを配置します（Web 管理、歌詞ファイル／ZIP のインポート、`kikoeta-transl` からの自動アップロード受信に対応）。管理・読み取り・アップロードはすべて **`2377` ポート**を使用します。

1. `kikoeta-LLS` を起動し、ブラウザーで `http://server-address:2377` を開いて歌詞を管理します。インストールと配置の手順は同プロジェクトの [README](https://github.com/chenflxs/kikoeta-LLS#readme) を参照してください。
2. Kikoeta の **歌詞ライブラリ → インポート → リモートライブラリ** で `http://server-address:2377` を入力し（同じ PC では `127.0.0.1`、スマートフォンからは PC の LAN 内 IP）、必要に応じてアクセストークンを設定します（制限付きライブラリでは日次クォータの表示にも対応）。インポート後はまず作品インデックスを同期し、再生時のマッチングに応じて歌詞をダウンロードします。
3. `kikoeta-transl` から自動アップロードするには、Transl の「出力」ページで `http://server-address:2377` とアップロード用の認証情報を設定します。

旧管理アドレス `2376` と旧アップロードアドレス `2378` は引き続き `2377` に転送されます。独立したサービスを配置しない場合は、「設定 → 歌詞とデスクトップ歌詞」で Kikoeta 内蔵の**歌詞ライブラリ配信**（`2377` ポート）を有効にし、LAN 内の他の端末から利用できます。API の詳細は [ネットワークインターフェース](docs/%E7%BD%91%E7%BB%9C%E6%8E%A5%E5%8F%A3.md)（簡体字中国語）を参照してください。

## 開発

### ソースから実行

必要な環境：Flutter stable、Rust stable。Android のビルドには Android SDK、Windows のビルドには Flutter が指定する Visual Studio の「C++ によるデスクトップ開発」ツールチェーンも必要です。

```bash
cd app
flutter pub get

# Windows
flutter run -d windows

# Android（端末の接続またはエミュレーターの起動後）
flutter run
```

### リリースビルド

```bash
cd app

# Windows x64
flutter build windows --release

# Android arm64-v8a（Dart の難読化とシンボルファイルを含む）
flutter build apk --release --split-per-abi \
  --target-platform android-arm64 \
  --obfuscate --split-debug-info=build/symbols
```

### 技術構成

| コンポーネント | 技術 |
| :--- | :--- |
| UI | Flutter + Material 3 |
| コアロジック | Rust + `flutter_rust_bridge` v2 |
| 音声再生 | `media_kit`（libmpv ベース） |
| ローカルストレージ | SQLite（`rusqlite`） |
| Android のメディア操作 | Jetpack Media3 フォアグラウンドサービス |

**Rust を使う理由**：Rust のための Rust ではありません。現実的な理由は二つあります。一つはコアロジックを一度書けば Windows と Android で共有でき、それぞれ別に保守しなくて済むこと。もう一つは、3.5mm ジャック付きの古いスマートフォンやポータブルプレーヤーを主力のリスニング環境にしている人が多く、そうした非力な端末でも Rust なら低レイヤーの解析や保存の負荷を十分小さく抑えられることです。

### プロジェクト構成

```text
kikoeta/
├── app/                # Flutter アプリと Rust コア
│   ├── lib/            # Dart ソースコード
│   │   ├── ui/         # ビジネスロジック非依存の UI・操作基盤（テーマ、モーション、操作、プリミティブ）
│   │   ├── models/     # データモデル
│   │   ├── state/      # グローバル状態の分割拡張
│   │   ├── pages/      # 画面（大規模な画面はサブディレクトリに part 分割）
│   │   ├── services/   # 業務・プラットフォームサービス（大規模サービスはサブディレクトリに part 分割）
│   │   ├── widgets/    # 共通ビジネスウィジェット
│   │   ├── sheets/     # ボトムシート
│   │   └── l10n/       # 多言語リソースとタグ訳名
│   ├── rust/           # API、翻訳、テキスト処理、プロキシ、SQLite ストレージ
│   ├── android/        # Android ネイティブのメディア操作とフローティング歌詞
│   └── windows/        # Windows デスクトップシェル
├── docs/               # ドキュメントとスクリーンショット
└── README*.md          # 各言語のプロジェクト説明
```

ソースの各ファイルについては [ファイル機能一覧](docs/文件功能索引.md)（簡体字中国語）を参照してください。

## 開発予定

- [x] `kikoeta-transl` による文字起こし・翻訳キュー、スマートメディアマッチング、KT 簡易コンソール
- [x] 独立したリモート歌詞ライブラリ（`kikoeta-LLS`、単一ポート 2377）とクライアントの歌詞ライブラリ配信
- [x] ローカルデータのバックアップと WebDAV クラウド同期
- [x] 作品のダウンロードとレジューム転送
- [x] DLsite Play ログインと購入済み作品の再生
- [ ] 自前サーバー（`kikoeru-express`）への翻訳歌詞書き戻しの正式対応
- [ ] Linux・macOS クライアント

## 謝辞

- [Kikoeru](https://github.com/kikoeru-project) の設計と実装を参考にしています。
- ASMR 音声作品のオンライン再生とダウンロードを長年提供している [asmr.one](https://asmr.one) に感謝します。
- 自前のストリーミング環境向けにオープンなバックエンドを提供する [kikoeru-express](https://github.com/Number178/kikoeru-express) と、そのメンテナーの皆様に感謝します。

## その他

本プロジェクトは現在 `0.x.x` の活発な反復・改善段階にあります。iOS / macOS / Linux の全プラットフォーム対応が必要な場合や、成熟した安定版のすぐ使える体験を重視する場合は、コミュニティプロジェクトの [KikoFlu](https://github.com/pa-jesusf/KikoFlu) もご検討ください。

## Star History

<a href="https://www.star-history.com/?repos=chenflxs%2Fkikoeta&type=date&legend=top-left">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://api.star-history.com/chart?repos=chenflxs/kikoeta&type=date&theme=dark&legend=top-left&sealed_token=Xw9j97CVF4YrO7P_wRPptYeOdEvRh5X2FREFOLlWYl9UA42VMg33bjIef_WQl19FdXgvKk-BKkEZt6THPvd4MgH38rVpyLU01qdcU5ltJJrvUz9WywjvqHKJNEPu-DBJ15jjrVs_GxEZvI3snPF055YyqAD5g9aqsAEA_7rpiqv_6ZyeUiCEVEZ1crRC" />
    <source media="(prefers-color-scheme: light)" srcset="https://api.star-history.com/chart?repos=chenflxs/kikoeta&type=date&legend=top-left&sealed_token=Xw9j97CVF4YrO7P_wRPptYeOdEvRh5X2FREFOLlWYl9UA42VMg33bjIef_WQl19FdXgvKk-BKkEZt6THPvd4MgH38rVpyLU01qdcU5ltJJrvUz9WywjvqHKJNEPu-DBJ15jjrVs_GxEZvI3snPF055YyqAD5g9aqsAEA_7rpiqv_6ZyeUiCEVEZ1crRC" />
    <img alt="Star History Chart" src="https://api.star-history.com/chart?repos=chenflxs/kikoeta&type=date&legend=top-left&sealed_token=Xw9j97CVF4YrO7P_wRPptYeOdEvRh5X2FREFOLlWYl9UA42VMg33bjIef_WQl19FdXgvKk-BKkEZt6THPvd4MgH38rVpyLU01qdcU5ltJJrvUz9WywjvqHKJNEPu-DBJ15jjrVs_GxEZvI3snPF055YyqAD5g9aqsAEA_7rpiqv_6ZyeUiCEVEZ1crRC" />
  </picture>
</a>

## ライセンス

[GPL-3.0](LICENSE) © 2026 chenflxs
