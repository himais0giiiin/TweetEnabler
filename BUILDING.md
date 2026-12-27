# ビルドと内部構造

## ビルド

Theos と、7.29.1 / 6.x 版用の iPhoneOS11.4.sdk（ターゲット 8.0）、5.0.x / Tweetbot 2.7.2 版用の iPhoneOS9.3.sdk（ターゲット 5.0）を使います。iPod touch 5G（iPod5,1）は 32bit 端末なので armv7 が必須です。Makefile は標準で armv7 と arm64 のユニバーサルバイナリを出力します。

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
| `Compat/` | 7.29.1 向けの補正。`Tweak.xm` が作ったリクエストと応答を、もう一段外側で直す |
| `Legacy5/` | Twitter 5.0.x / Tweetbot 2.7.2 用のモジュール（iOS 5〜8、armv7） |
| `layout/` | 端末に入れるファイル。iOS 9 でヘッダーを計算するための JavaScript |
| `tests/` | 端末で動かす回帰テスト。`tests/build.sh` でビルドする |

パッケージには `TweetEnabler.dylib` と `TweetEnablerLegacy.dylib`（それぞれの plist を含む）、`/Library/Application Support/TweetEnabler/` の JavaScript とライセンスが入ります。

## 仕組み

1. `NSURLSession` のタスク生成メソッドをフックする。7.29.1 がツイート送信で使うのは主に `uploadTaskWithRequest:fromData:`（delegate 方式）
2. URL とパラメータから操作を判別し、廃止されたエンドポイントを GraphQL リクエストへ書き換える
3. 自前の `NSURLProtocol`（`TETweetProtocol`）で通信を引き取り、返ってきた GraphQL JSON を旧アプリ向けの v1.1 / v2 URT 形式に変換して返す
4. Web セッション（`-TEWEBSESSION`）の通信は `x.com/i/api/...`（画像は `upload.x.com/i/media/...`）へ向け直し、`auth_token` と `ct0` で認証する

## Compat の仕組み

`Compat/TECompat.m` は `Tweak.xm` と同じ `NSURLSession` のメソッドを、あとからもう一段フックします。対象は `Tweak.xm` が送る内部リクエスト（`X-TweetEnabler-Internal: 1` が付いたもの）と、カード・翻訳など一部の通信です。

- 送信前に、操作ごとに通る接続先とヘッダーへ直す。多くの操作は `api.x.com` へ、X が Web 版のヘッダーを求める操作は `x-client-transaction-id` を付けて `x.com` へ送る
- 応答を、7.29.1 のモデルが読める形へ直す（リスト、アンケート、カード、翻訳、ブックマークの並び順など）
- 通信だけでは直らない画面を、7.29.1 のクラスをフックして直す（トレンドのタブ、アンケートの表示など）

`x-client-transaction-id` は、X が公開しているスクリプトと同じ計算で作ります。必要な値は `https://x.com/` の公開ページから取り、アカウントの Cookie は使いません。iOS 9 の `WKWebView` で動かすための変換用ライブラリが `layout/` に入っています。

| ファイル | 役割 |
| --- | --- |
| `TECompat.m` | フック本体。接続先の判定と応答の補正の入口 |
| `NativeHeaderBootstrap.h` / `NativeHeaderCore.h` / `HeaderBootstrapParser.h` / `HeaderAnimation.h` / `HeaderWaitCompat.h` | `x-client-transaction-id` の計算 |
| `RESTContracts.h` | 7.29.1 が使う REST API の一覧と、接続先の選び方 |
| `SearchCompat.h` | 検索 |
| `ListCompat.h` / `ListCompatSpec.h` / `FlatResultsCompat.h` | リストと、`legacy` のない新しい応答の変換 |
| `Bookmark*.h` | ブックマークのページ送りと並び順 |
| `CardsCompat.h` / `PollCards.h` / `PollRegistryCompat.h` | リンクカードとアンケート |
| `TranslationCompat.h` | 翻訳 |
| `LivePipeline.h` / `StreamingRelay.h` | 逐次受信 |
| `NativeUIFix.h` / `AutoplayCompat.h` / `TextMeasureCompat.h` | 画面の修正と軽量化 |

## 5.0.x の仕組み

5.0.x は `NSURLConnection` で Twitter API v1 を呼びます。`Legacy5/TE5Main.m` が `NSURLProtocol` でそれを受け取り、`Legacy5/Core/` で GraphQL や REST のリクエストに直して送ります。応答は `T5Direct.h` と `T5Legacy.h` が v1 の JSON へ直します。`queryId`、`features`、Web セッションの保存は `TEConfig.h` を、リストやヘッダーの処理は `Compat/` の一部を 7.29.1 版と共用しています。

iOS 5・6 にない `NSURLComponents` などは `T5Foundation.m` が補います。

## テスト

```bash
THEOS=~/theos bash tests/build.sh
```

`tests/bin/` にできた `compat-tests`（arm64、iOS 9 以降）と `legacy5-core-tests`（armv7、iOS 5 以降）を端末へ送り、実行します。通信もアカウントも使いません。

## エンドポイント対応表

7.29.1 版の対応表です。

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
| `2/search/adaptive.json` / `1.1/search/tweets.json` | `SearchTimeline`（失敗したときは `/1.1/search/typeahead.json` に切り替え） |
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
