# TweetEnabler

Twitter for iPhone の 7.29.1（iOS 9 以降）、6.x（iOS 8 以降）、5.0.x（iOS 5〜8）、および Tweetbot 2.7.2（iOS 5〜8）を、現在の X（旧 Twitter）で再び使えるようにする Tweak です。

TweetEnabler はアプリの通信を横取りし、現行の GraphQL API や稼働中の REST API に載せ替えて応答を変換します。

[English](README.en.md)

> **注意:** 本リポジトリのコードおよびドキュメントの作成には AI を使用しています。

## 保証動作環境

| アプリ | iOS | モジュール | 確認した端末 |
| --- | --- | --- | --- |
| Twitter 7.29.1 | 脱獄済み iOS 9 以降（armv7 / arm64） | `TweetEnabler.dylib` | iPod touch 5G / iOS 9.3.5、iPhone 5s / iOS 10.3.3 |
| Twitter 6.x（6.13.6 で確認） | 脱獄済み iOS 8 以降（armv7 / arm64） | `TweetEnabler.dylib` | iPod touch 5G / iOS 9.3.5（iOS 8・arm64 実機は未確認） |
| Twitter 5.0.x（5.0.3 で確認） | 脱獄済み iOS 5〜8（armv7） | `TweetEnablerLegacy.dylib` | iPhone 5 / iOS 6.1.4、iPhone 4S / iOS 6.1.3 |
| Tweetbot 2.7.2 | 脱獄済み iOS 5〜8（armv7） | `TweetEnablerLegacy.dylib` | iPhone 5 / iOS 6.1.3、iPod touch 5G / iOS 6.1.3 |

1 つの `.deb` パッケージに両方のモジュールが入っており、端末の iOS バージョンに応じて対応する側だけが読み込まれます。Twitter 6.x 版は [Twitter 6.x 版](#twitter-6x-版)、5.0.3 版は [Twitter 5.0.3 版](#twitter-503-版)、Tweetbot 2.7.2 版は [Tweetbot 2.7.2 版](#tweetbot-272-版) を参照してください。

## 新規ログイン

Web 版の Cookie（`auth_token`）でログインできます（Twitter 7.29.1 / 6.x / 5.0.3 共通）。

1. PC か別端末のブラウザで `https://x.com` にログインする
2. 開発者ツール（Application の Cookies から `https://x.com`）で `auth_token` の値（40 文字の英数字）をコピーする
3. iPod / iPhone の Twitter アプリでログイン画面を開く
4. ユーザー名欄に適当な文字（自分の `@ユーザー名` や `cookie` でも可）を入れ、パスワード欄に `auth_token` を貼ってログインを押す

※ 5.0.3 版では iOS の「設定」にある Twitter アカウント連携は使用しません。Tweetbot 2.7.2 版では OAuth 画面に表示される入力欄に `auth_token` を入力します（詳細は [Tweetbot 2.7.2 版](#tweetbot-272-版)）。

## 使える機能（Twitter 7.29.1）

- ログインと複数アカウントの追加
- ホームタイムライン（おすすめ、最新どちらも OK）
- 通知タブ
- ツイート投稿（テキスト、画像付き、引用ツイート）、リプライ、リツイート（および取り消し）
- 長文ツイートの全文表示
- ツイートの削除
- いいねと取り消し
- ツイート詳細と会話一覧
- プロフィールの表示と編集（自己紹介、アイコン、ヘッダー画像）
- プロフィールの各タブ（ツイート、ツイートと返信、メディア、いいね）
- 検索（話題、最新、ユーザー、画像、動画）とトレンド
- リストの投稿とメンバーの表示・ページ送り
- ブックマークの一覧表示とページ送り
- DM
- アンケートの作成、表示、投票
- リンクカードの表示、翻訳
- `pic.x.com` を `pic.twitter.com` に書き換えて画像を表示する修正
- 共有メニューへの項目追加（投稿者のプロフィール URL コピー）

リプライ、リツイート、検索、リスト、アンケート、リンクカード、翻訳、プロフィール編集などの互換修正は、[@shima0625](https://github.com/shima0625) さんの [TweetEnabler+](https://github.com/shima0625/TweetEnabler-plus) から [PR #3](https://github.com/himais0giiiin/TweetEnabler/pull/3) で取り込んだものです（iPhone 5s / iOS 10.3.3 で確認）。

## 制限がある機能（Twitter 7.29.1）

- ニュースとライブ放送の検索タブは、リンク付きの投稿や放送 URL を含む投稿の検索で代用しています
- 写真と引用元の両方がある投稿では、7.29.1 側の仕様で写真を優先するため、引用元が表示されないことがあります
- 動画の再生回数は表示されません
- タイムラインの読み込みに時間がかかったり、スクロール中に引っかかったりすることがあります

## Twitter 6.x 版

`TweetEnabler.dylib` が iOS 8 以降（`armv7` / `arm64`）に対応し、Twitter 6.x の v1.1 通信（`NSURLConnection` / `NSURLSession`）および証明書ピンニング・SPDY を処理します。

### 使える機能（6.13.6 で確認）

- ログイン
- ホームタイムラインとページ送り
- 通知（アクティビティ）
- 検索
- プロフィールとメディアタブ
- ツイート詳細と会話一覧
- DM
- ツイート投稿、いいね、リツイート（取り消し含む）

### 制限

- iOS 8 実機および 64bit（arm64）端末での v6 動作は未確認です（ビルドとバイナリ構造のみ検証済み）。
- 7.29.1 専用の UI 補正フックは 6.x では無効になります。

## Twitter 5.0.3 版

[@shima0625](https://github.com/shima0625) さんによる [PR #3](https://github.com/himais0giiiin/TweetEnabler/pull/3) で追加された、iOS 5〜8 向けのモジュールです。`TweetEnablerLegacy.dylib` が 5.0.3 の使う Twitter API v1 の通信をアプリの中で直接処理します。中継サーバーは使いません。

### 必要なもの

iOS 5〜6 の標準の通信機能は TLS 1.2 を使えないので、TLS 1.2 を使えるようにする Tweak を別に入れてください。iPhone 5 では STBridge、iPhone 4S では TLSFix で確認しました。iOS 5・7・8 はビルドまでの検証です。

### 使える機能

- ログイン、ホーム、プロフィール（自分と他人）
- ツイート、リプライ、画像付きツイート
- リツイートしたユーザーの一覧
- 検索、話題別（ストーリー）、おすすめユーザー
- リスト
- DM の一覧と送信
- リンクカードの表示
- プッシュ通知の受信

### 制限

- 複数枚の画像があるツイートでは、1 枚目だけを表示します
- DM の新着は、アプリを開き直すと表示されます
- 話題別（ストーリー）はトレンドと画像検索から作っています
- 下書きは他の端末と同期されません

## Tweetbot 2.7.2 版

[@potechilike](https://github.com/potechilike) さんおよび Muse [AI] による [PR #5](https://github.com/himais0giiiin/TweetEnabler/pull/5) で `Legacy5`（`TweetEnablerLegacy.dylib`）に追加されました。

### 必要なもの

iOS 5〜6 では TLS 1.2 を有効にする Tweak（Secure Bridge 等）が別途必要です。

### ログイン

アカウント追加時の OAuth 画面（`/oauth/authorize`）に表示される入力欄へ `auth_token` を入力してログインします。

### 使える機能

- ホームタイムライン
- ツイート投稿、いいね、リツイート、リプライ、引用ツイート（`attachment_url` 対応）
- DM
- 検索
- リスト
- プロフィール
- 会話表示（祖先チェーン）

### 制限

- 会話表示は祖先チェーンのみです（Tweetbot 2.7.2 の仕様）。
- プッシュ通知とストリーミングは非対応です。

## ビルド方法

Theos と、`iPhoneOS11.4.sdk`（`TweetEnabler`、iOS 8.0 ターゲット）、`iPhoneOS9.3.sdk`（`Legacy5`、iOS 5.0 ターゲット；WSL 等で 9.3 SDK が使えない場合は `11.4:5.0` でもビルド可）が必要です。`packages/` 配下に `.deb` パッケージを出力します。中身は `armv7` / `arm64` の `TweetEnabler.dylib`、`armv7` の `TweetEnablerLegacy.dylib`、および `/Library/Application Support/TweetEnabler/` 配下のランタイム・ライセンスです。

```bash
export THEOS=~/theos
make clean package FINALPACKAGE=1
```

Windows の WSL（Ubuntu 等）でビルドする場合、`/mnt/c` 配下ではパーミッションが `0777` になり `dpkg-deb` がエラーになります。一度 Linux 側のディレクトリにコピーしてパーミッションを修正してからビルドしてください。

```bash
cp -r TweetEnabler ~/te-build
chmod -R u+rwX,go+rX,go-w ~/te-build
cd ~/te-build
THEOS=~/theos FINALPACKAGE=1 make clean package
```

ファイル構成や内部構造、テスト方法、エンドポイント対応表は [BUILDING.md](BUILDING.md) を参照してください。

## うまく動かない場合

X が GraphQL API の `queryId` や `features` を予告なく変えることがあります。突然特定の操作だけ動かなくなった場合は、Issue で報告してください。

## Special Thanks

- **[@potechilike](https://github.com/potechilike) & Muse [AI]** — [PR #5](https://github.com/himais0giiiin/TweetEnabler/pull/5) でのコントリビューション。`Legacy5`（`TweetEnablerLegacy.dylib`）に Tweetbot 2.7.2 対応（OAuth 画面での `auth_token` ログイン、ホーム・投稿・いいね・リツイート・リプライ・引用ツイート・DM・検索・リスト・プロフィール・会話表示、64bit ID 丸め補正など）を追加してくださいました。
- **[@shima0625](https://github.com/shima0625)** — [TweetEnabler+](https://github.com/shima0625/TweetEnabler-plus) の開発および [PR #3](https://github.com/himais0giiiin/TweetEnabler/pull/3) でのコントリビューション。Twitter 7.29.1 の互換性改善（リプライ、リツイート、検索、リスト、アンケート、リンクカード、翻訳、プロフィール編集、`x-client-transaction-id` 生成など）と、iOS 5〜8 向けの Twitter 5.0.x 対応（`Legacy5`）、実機向け回帰テスト基盤を提供してくださいました。
- **[@Preloading](https://github.com/Preloading)** — [TwitterAPIBridge](https://github.com/Preloading/TwitterAPIBridge)（5.0.x モジュールにおける Twitter API v1 エンドポイントおよびレスポンス形式の参考元）
- **[@vladkens](https://github.com/vladkens)** — [twscrape](https://github.com/vladkens/twscrape)（ブックマークのエントリ・カーソル解析の参考元）

その他の同梱・参考ライブラリとライセンス表記については [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) を参照してください。

## 免責

このソフトウェアは非公式であり、X Corp.（旧 Twitter）とは関係ありません。公式に用意されていない方法でアプリの通信を書き換えるため、利用は自己責任でお願いします。

## ライセンス

Copyright (c) 2026 himais0giiiin

2026年12月24日（日本時間）より、TweetEnabler のライセンスを MIT から [GNU General Public License v3.0（GPLv3）](LICENSE) に変更しました。

この変更を含む版および以降の GPLv3 版の利用・改変・再配布には GPLv3 が適用されます。変更前に MIT ライセンスで公開されたコミットやリリースは、2026年12月24日以降に利用する場合も引き続き MIT ライセンスで利用できます。

5.0.3 版は、GPLv3 の [TwitterAPIBridge](https://github.com/Preloading/TwitterAPIBridge) を参考に、API と応答の形を決めています。取り込んだ第三者のコードは [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) にまとめています。
