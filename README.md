# TweetEnabler

Twitter for iPhone の 7.29.1（iOS 9 以降）と 5.0.x（iOS 5〜8）を、もう一度使えるようにするTweakです。

TweetEnabler はアプリの通信を横取りし、現行のGraphQL APIや生きているREST APIに載せ替えます。

[English](README.en.md)

> **注意:** 本リポジトリのコードおよびドキュメントの作成には AI を使用しています。

## 保証動作環境

| Twitter | iOS | 確認した端末 |
| --- | --- | --- |
| 7.29.1 | 脱獄済み iOS 9 以降（armv7 / arm64） | iPod touch 5G / iOS 9.3.5、iPhone 5s / iOS 10.3.3 |
| 5.0.3 | 脱獄済み iOS 5〜8（armv7） | iPhone 5 / iOS 6.1.4、iPhone 4S / iOS 6.1.3 |

1つの `.deb` に両方が入っていて、起動した Twitter に合うほうだけが動きます。5.0.3 版については [Twitter 5.0.3 版](#twitter-503-版) を見てください。

## 新規ログイン

Web 版の Cookie（`auth_token`）でログインできます。

1. PC か別端末のブラウザで `https://x.com` にログインする
2. 開発者ツール（Application の Cookies から `https://x.com`）で `auth_token` の値（40 文字の英数字）をコピーする
3. iPod / iPhone の Twitter 7.29.1 でログイン画面を開く
4. ユーザー名欄に適当な文字（自分の `@ユーザー名` `cookie` でも可）を入れ、パスワード欄に `auth_token` を貼ってログインを押す

## 使える機能

- ログインと複数アカウントの追加
- ホームタイムライン（おすすめ、最新どちらもOK）
- 通知タブ
- ツイート投稿（テキスト、画像付き、引用ツイート）、リプライ、リツイート
- 長文ツイートの全文表示
- ツイートの削除
- いいねと取り消し
- ツイート詳細と会話一覧
- プロフィールの表示と編集（自己紹介、アイコン、ヘッダー画像）
- プロフィールの各タブ（ツイート、ツイートと返信、メディア、いいね）
- 検索（話題、最新、ユーザー、画像、動画）とトレンド
- リストの投稿とメンバーの表示
- ブックマークの一覧表示とページ送り
- DM
- アンケートの作成、表示、投票
- リンクカード、翻訳
- `pic.x.com` を `pic.twitter.com` に書き換えて画像を表示する修正
- 共有メニューへの項目追加（投稿者のプロフィール URL コピー）

リプライ、リツイート、検索、リスト、アンケート、カード、翻訳は [TweetEnabler+](https://github.com/shima0625/TweetEnabler-plus) から取り込んだ修正で、iPhone 5s / iOS 10.3.3 で確認したものです。

## 制限がある機能

- ニュースとライブ放送の検索タブは、リンク付きの投稿や放送URLを含む投稿の検索で代用しています
- 写真と引用元の両方がある投稿では、7.29.1 が写真を優先するため、引用元が表示されないことがあります
- 動画の再生回数は表示されません
- タイムラインの読み込みに時間がかかったり、スクロール中に引っかかったりすることがあります

## Twitter 5.0.3 版

`TweetEnablerLegacy.dylib` が、5.0.3 の使う Twitter API v1 の通信をアプリの中で処理します。中継サーバーは使いません。

### 必要なもの

iOS 5〜6 の標準の通信機能は TLS 1.2 を使えないので、TLS 1.2 を使えるようにする Tweak を別に入れてください。iPhone 5 では STBridge、iPhone 4S では TLSFix で確認しました。iOS 5・7・8 はビルドまでの検証です。

### ログイン

5.0.3 のログイン画面で、ユーザー名に適当な文字、パスワードに `auth_token` を入れます。iOS の設定にある Twitter アカウントは使いません。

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

- 複数枚の画像があるツイートでは、1枚目だけを表示します
- DM の新着は、アプリを開き直すと表示されます
- 話題別（ストーリー）はトレンドと画像検索から作っています
- 下書きは他の端末と同期されません

## ビルド方法

Theos と、`iPhoneOS10.3.sdk`（7.29.1 版）、`iPhoneOS9.3.sdk`（5.0.3 版）が必要です。`packages/` 配下に `.deb` パッケージを出力します。中身は `armv7` / `arm64` の `TweetEnabler.dylib` と、`armv7` の `TweetEnablerLegacy.dylib` です。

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

ファイル構成や内部構造、エンドポイント対応表は [BUILDING.md](BUILDING.md) を参照してください。

## うまく動かない場合

XがGraphQL APIのqueryIdやfeaturesを予告なく変えることがあります。突然特定の操作だけ動かなくなった場合は、Issueで報告してください。

## 免責

このソフトウェアは非公式であり、X Corp.（旧 Twitter）とは関係ありません。公式に用意されていない方法でアプリの通信を書き換えるため、利用は自己責任でお願いします。

## ライセンス

Copyright (c) 2026 himais0giiiin

2026年12月24日（日本時間）より、TweetEnabler のライセンスを MIT から [GNU General Public License v3.0（GPLv3）](LICENSE) に変更しました。

この変更を含む版および以降の GPLv3 版の利用・改変・再配布には GPLv3 が適用されます。変更前に MIT ライセンスで公開されたコミットやリリースは、2026年12月24日以降に利用する場合も引き続き MIT ライセンスで利用できます。

5.0.3 版は、GPLv3 の [TwitterAPIBridge](https://github.com/Preloading/TwitterAPIBridge) を参考に、API と応答の形を決めています。取り込んだ第三者のコードは [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) にまとめています。
