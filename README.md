# TweetEnabler

iOS 9 の Twitter for iPhone 7.29.1 でツイートやいいねを再び使えるようにする脱獄 tweak です。

Twitter が旧 API（v1.1）を廃止したため、7.29.1 は投稿もいいねもできなくなりました。
TweetEnabler はアプリの通信を横取りし、現行の GraphQL API に載せ替えます。
アプリ本体のバイナリは書き換えません。

[English](README.en.md)

## 動作環境

- 脱獄済み iOS 9（armv7 / arm64。iPod touch 5G / iOS 9.3.5 で確認）
- Twitter for iPhone 7.29.1（他バージョンは未検証）
- MobileSubstrate、PreferenceLoader
- Twitter にログイン済みであること

## インストール

1. deb を端末に転送し、Filza などからインストールする（`dpkg -i` でも可）
2. Twitter を完全終了してから起動し直す

Respring は必要ありません。また、インストール後の設定も不要です。
署名に使う認証情報は Twitter 自身のキーチェーンから実行時に取得するため、
複数アカウントでもそのまま動作します。

## 対応状況

対応しているもの

- ツイートの投稿（テキスト、画像）
- いいねと取り消し
- リツイートと取り消し
- ツイートの詳細表示
- プロフィールの表示とツイート一覧

対応していないもの

- リプライ（返信）
- 引用ツイート
- 280 字を超える長文ツイート

リプライについては、Twitter 側が返信に限って端末認証（App Attest）を要求します。
これは iOS 14 以降で追加された仕組みのため、iOS 9 の端末では生成できません。
リクエスト自体は正しく組み立てられていますが、サーバが code 37 で拒否します。
tweak 側で回避する方法はありません。

## 設定

設定アプリの TweetEnabler から変更できます。通常は初期値のままで構いません。

| 項目 | 内容 |
| --- | --- |
| 有効 | tweak のオン、オフ |
| queryId、features | Twitter 側の仕様変更に追従するための項目（後述） |
| 詳細ログ | 調査用。普段はオフのまま |
| keychain ダンプ | 開発用。秘密情報を平文で保存するため通常はオフ |
| Twitter を終了 | 設定を反映させたいときに使う |

## 動かなくなったときは

Twitter は GraphQL API の識別子（queryId）や必須フラグ（features）を予告なく変更します。
変更されると、該当する操作だけが失敗するようになります。この場合は設定画面から
新しい値を入れれば復旧できます。

1. PC のブラウザで x.com を開き、開発者ツールの Network タブを表示する
2. フィルタに操作名を入力する（ツイートなら CreateTweet、いいねなら FavoriteTweet、
   リツイートなら CreateRetweet、プロフィールの一覧なら UserTweets）
3. その操作を実際に 1 回行う
4. 記録されたリクエストの URL から queryId を読み取る

```
https://x.com/i/api/graphql/hIL9XdleMYEtVXOZVbr8Bg/CreateTweet
                            ^^^^^^^^^^^^^^^^^^^^^^ この部分が queryId
```

5. 設定画面の対応する欄に貼り付け、Twitter を再起動する

features も同様に、リクエストの Payload からコピーして貼り付けられます。
欄を空にすると内蔵の値に戻ります。

## うまく動かない場合

まず次を確認してください。

- Twitter を完全終了してから起動し直したか
- Twitter にログインしているか（未ログインでは認証情報を取得できません）
- Wi-Fi にプロキシ設定が残っていないか

設定で詳細ログを有効にすると `/var/mobile/te_debug.log` に記録されます。
正常なときは次のように出力されます。

```
intercepted /1.1/statuses/update.json
rewrote -> CreateTweet
CreateTweet ok -> translated to v1.1
```

`refused: {"errors":[{"code":...}]}` が出ている場合はサーバに拒否されています。
code 37 は端末認証によるもので、リプライで発生する既知の制限です。

調査が終わったら詳細ログは戻してください。リクエストごとに書き込みが発生します。

## アンインストール

パッケージを削除し、Twitter を再起動すれば元の状態に戻ります。
設定ファイルとログが気になる場合は次も削除してください。

```
/var/mobile/Library/Preferences/com.himais0giiiin.twenabler.plist
/var/mobile/te_debug.log
```

## 補足

認証情報は端末内で完結します。通信先は Twitter の API のみで、
tweak が独自に外部へ送信することはありません。

keychain ダンプ機能は開発用に残していますが、有効にすると秘密情報が平文で
保存されます。使い終わったらオフに戻し、`/var/mobile/te_keychain_dump.txt`
を削除してください。

プロフィール画面については、アプリ内の実験設定（バケット）を新しい表示方式に
固定しています。旧方式に戻す場合は設定ファイルの `urt_profile` に `control`
を指定してください。通常は変更する必要はありません。

ビルド方法と内部構造は [BUILDING.md](BUILDING.md) を参照してください。

## 免責

このソフトウェアは非公式であり、Twitter（X Corp.）とは一切関係がありません。
公式に提供されていない方法でアプリの通信を変更するため、利用は自己責任でお願いします。

署名には Twitter for iPhone の consumer key を使用しています。この値は以前から
広く知られているものですが、利用にあたっては各サービスの規約を確認してください。
本ソフトウェアの使用によって生じたいかなる損害についても、作者は責任を負いません。

## ライセンス

MIT
