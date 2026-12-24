# TweetEnabler

iOS 9 の Twitter for iPhone 7.29.1 を、もう一度使えるようにするTweakです。

TweetEnabler はアプリの通信を横取りし、現行のGraphQL APIや生きているREST APIに載せ替えます。

[English](README.en.md)

> **注意:** 本リポジトリのコードおよびドキュメントの作成には AI を使用しています。

## 保証動作環境

- 脱獄済み iOS 9（armv7 / arm64。iPod touch 5G / iOS 9.3.5 で確認）
- Twitter for iPhone 7.29.1（他バージョンは未検証）

## 新規ログイン

Web 版の Cookie（`auth_token`）でログインできます。

1. PC か別端末のブラウザで `https://x.com` にログインする
2. 開発者ツール（Application の Cookies から `https://x.com`）で `auth_token` の値（40 文字の英数字）をコピーする
3. iPod / iPhone の Twitter 7.29.1 でログイン画面を開く
4. ユーザー名欄に適当な文字（自分の `@ユーザー名` `cookie` でも可）を入れ、パスワード欄に `auth_token` を貼ってログインを押す

## 使える機能

iPod touch 5G / iOS 9.3.5で確認した範囲です。

- ログインと複数アカウントの追加
- ホームタイムライン（おすすめ、最新どちらもOK）
- 通知タブ
- ツイート投稿（テキスト、画像付き、引用ツイート）
- 長文ツイートの全文表示
- ツイートの削除
- いいねと取り消し
- ツイート詳細と会話一覧
- プロフィール表示
- プロフィールの各タブ（ツイート、ツイートと返信、メディア、いいね）
- ブックマークの一覧表示
- DM
- `pic.x.com` を `pic.twitter.com` に書き換えて画像を表示する修正
- 共有メニューへの項目追加（投稿者のプロフィール URL コピー）

## 制限がある機能

X 側の仕様やボット対策により、通らない操作があります。

リツイート（`CreateRetweet`）は X 側で確率的に HTTP 404 が返るため、失敗したときは 1〜2 回押し直す必要があります。
(ほとんど使えないと思っていただいてOK)

引用ツイートは基本できます。

検索もX側がほぼ404で弾くため、404になったときはアカウント候補だけ出すようにしています。キーワードやハッシュタグのツイート検索は空になります。

リプライ（返信）の送信は、自動アクセス判定で X に止められます。

## ビルド方法

Theos と iOS 9 ターゲット対応の SDK（`iPhoneOS10.3.sdk` など、`TARGET := iphone:clang:10.3:9.0`）が必要です。標準で `armv7` / `arm64` のユニバーサルバイナリを生成し、`packages/` 配下に `.deb` パッケージ（`TweetEnabler.dylib` と `TweetEnabler.plist`）を出力します。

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

従来の MIT ライセンスおよび著作権表示は [licenses/MIT-previous.txt](licenses/MIT-previous.txt) に保存しています。第三者のコードや素材に個別のライセンスがある場合は、その条件も引き続き適用されます。
