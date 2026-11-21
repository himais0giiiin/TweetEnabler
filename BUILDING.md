# ビルドと内部構造

## ビルド

Theos と iOS 9 相当の SDK（iPhoneOS10.3.sdk など、ターゲット 9.0）を使います。iPod touch 5G（iPod5,1）は 32bit 端末なので armv7 が必須です。Makefile は標準で armv7 と arm64 のユニバーサルバイナリを出力します。

```bash
export THEOS=~/theos
make clean package FINALPACKAGE=1
```

Windows の WSL（Ubuntu 24.04）でビルドするときは、`/mnt/c` の下だとパーミッションが `0777` になって `dpkg-deb` がエラーを出します。一度 Linux 側のディレクトリ（`/home/...`）へコピーして `chmod -R go-w` してからビルドしてください。

```bash
cp -r TweetEnabler ~/te-build
chmod -R u+rwX,go+rX,go-w ~/te-build
cd ~/te-build
THEOS=/home/ios9build/theos FINALPACKAGE=1 make clean package
```

## ファイル構成

| ファイル | 役割 |
| --- | --- |
| `Tweak.xm` | 本体。URL の判定、GraphQL への書き換え、Web セッション処理、各種フック |
| `TEConfig.h` | GraphQL の `queryId`、`features`、`fieldToggles` 定数と Web セッションのキーチェーン保存 |
| `TEResponse.h` | GraphQL の応答を旧アプリが読める v1.1 や v2 URT の JSON に組み直す処理 |
| `TELogin.h` | `auth_token` と `ct0` を使ったログイン処理、Web セッション用のヘッダ付与とホスト書き換え |
| `ProfileLink.x` | iOS 共有メニューへの項目追加（投稿者のプロフィール URL コピー） |
| `TELog.h` | ログ出力 |

パッケージに入る成果物は `TweetEnabler.dylib` と `TweetEnabler.plist` の 2 つだけです。

## 仕組み

1. `NSURLSession` のタスク生成メソッドをフックする。7.29.1 がツイート送信で使うのは主に `uploadTaskWithRequest:fromData:`（delegate 方式）
2. URL とパラメータから操作を判別し、廃止されたエンドポイントを GraphQL リクエストへ書き換える
3. 自前の `NSURLProtocol`（`TETweetProtocol`）で通信を引き取り、返ってきた GraphQL JSON を旧アプリ向けの v1.1 / v2 URT 形式に変換して返す
4. Web セッション（`-TEWEBSESSION`）の通信は `x.com/i/api/...`（画像は `upload.x.com/i/media/...`）へ向け直し、`auth_token` と `ct0` で認証する

## エンドポイント対応表

| アプリが呼ぶ旧 URL | 置き換え先 |
| --- | --- |
| `auth/1/xauth_password.json` | Web セッションログイン（`auth_token` から `ct0` を取り `Viewer` で検証） |
| `statuses/update.json` | `CreateTweet` |
| `statuses/destroy/<id>.json` | `DeleteTweet` |
| `favorites/create.json` / `destroy.json` | `FavoriteTweet` / `UnfavoriteTweet` |
| `statuses/retweet/<id>.json` | `CreateRetweet` |
| `statuses/unretweet/<id>.json` | `DeleteRetweet`（変数は `source_tweet_id`、応答キーは `unretweet`） |
| `statuses/show/<id>.json` | `TweetResultByRestId` |
| `2/timeline/conversation/<id>.json` | `TweetDetail` を取得し、7.29.1 の `conversationThread` 形式に変換 |
| `2/search/adaptive.json` / `1.1/search/tweets.json` | `SearchTimeline`（404 のときは `/1.1/search/typeahead.json` に切り替え） |
| `users/show.json` | `UserByScreenName` または `UserByRestId` |
| `users/lookup.json` | `UsersByRestIds` / `UsersByScreenNames` |
| `account/verify_credentials.json` | `Viewer` |
| `2/timeline/profile/<id>.json` | `UserTweets`、返信タブは `UserRepliesTimeline` |
| `2/timeline/media/<id>.json` | `UserMedia` |
| `2/timeline/favorites/<id>.json` / `1.1/favorites/list.json` | `Likes` |
| `2/timeline/bookmark.json` | `Bookmarks` |
| `2/timeline/home.json` / `home_latest.json` / `1.1/statuses/home_timeline.json` | `HomeTimeline` / `HomeLatestTimeline` |
| `1.1/statuses/mentions_timeline.json` | `NotificationsTimeline`（通知タブ本体は `ios_ntab_urt_6720` を `ntab_urt` に固定して `/2/notifications/all.json` 等を直接使う） |
| `upload.twitter.com/1.1/media/upload.json` | `upload.x.com/i/media/upload.json` へ書き換え |
