# ビルドと内部構造

利用者向けの説明は [README.md](README.md) にあります。

## ビルド

Theos（iOS 9 SDK）が必要です。iPod5,1 は 32bit なので **armv7 を必ず含めます**。

```bash
export THEOS=~/theos
make clean package FINALPACKAGE=1
```

投稿経路の調査が必要なときだけ、診断ビルドを使います。リクエスト生成の
バックトレース・セッション生成ログ・NSURLConnection トレースが追加されます。
ホットパスに乗るので常用しないでください。

```bash
make clean package TE_DIAG=1
```

## 構成

| ファイル | 役割 |
|---|---|
| `Tweak.xm` | 本体。横取り・変換・OAuth 再署名・レスポンス翻訳すべて |
| `TELog.h` | ログと設定読み込みの共通処理 |
| `Diagnostics.xm` | 調査用フック（`TE_DIAG=1` のときのみコンパイル） |
| `twenablerprefs/` | 設定アプリ内のパネル（PreferenceLoader） |

成果物は dylib 1つ + 設定バンドルです。設定アプリは別プロセスなので、
tweak 本体とは設定 plist を介してやり取りします。

## 仕組み

1. `NSURLSession` のタスク生成メソッドを hook。7.29.1 が実際にツイートを送るのは
   **`uploadTaskWithRequest:fromData:`（delegate 方式・completion handler なし）**
2. 対象の v1.1 リクエストを判定し、GraphQL へ書き換え
3. `NSURLProtocol`（`TETweetProtocol`）が引き取って自前で送信し、
   **レスポンスを v1.1 形式に翻訳**してアプリへ返す
4. OAuth 1.0a はレガシー iPhone consumer key で**再署名**。トークン秘密鍵は
   Twitter のキーチェーンから実行時に取得（同じ access group を共有するため）

GET（読み取り系）はクエリ文字列が署名対象に含まれる点が POST と異なります。

## 対応表

| v1.1 | GraphQL |
|---|---|
| `statuses/update.json` | `CreateTweet`（features 必要） |
| `favorites/create.json` / `destroy.json` | `FavoriteTweet` / `UnfavoriteTweet` |
| `statuses/retweet/<id>.json` | `CreateRetweet` |
| `statuses/unretweet/<id>.json` | `DeleteRetweet`（変数名は `source_tweet_id`） |
| `statuses/show/<id>.json` | `TweetResultByRestId`（GET） |
| `users/show.json?screen_name=` | `UserByScreenName` |
| `users/show.json?user_id=` | `UserTweets` の作者情報から組み立て |
| `2/timeline/profile/<id>.json` | `UserTweets` → URT 形式に翻訳 |

## 詰まりやすい点

- **エンゲージメント系の応答は id か `"Done"` だけ**返る。アプリは v1.1 と同じ
  完全なツイートオブジェクトを要求するため、成功後に `TweetResultByRestId` で
  取得し直して返している。直後の取得は古い状態を返すことがあるので、
  実行した操作（`favorited` / `retweeted`）で上書きしている。
- **新しい GraphQL のユーザーオブジェクトは `legacy` の外**にプロフィールを
  持つ（`relationship_counts` など）。マッピングしないとヘッダーが空になる。
- **プロフィールのツイート一覧は実験バケットで形式が変わる**。
  `urt_profile_tweets_timeline_7086` が `"control"`（真偽値ではなく文字列）だと
  旧方式になり、旧方式の endpoint はすでに死んでいる。tweak は
  `stringForKey:` / `stringForName:` を hook して URT 側に固定し、
  そのとき呼ばれる `/2/timeline/profile/<id>.json` を横取りしている。
- **tweak 自身が出したリクエストは自分の hook に再入する**。`dispatch_once` の
  中から同じトークンを再取得するとデッドロックするので注意。

## デバッグ

設定 plist で `debug` を有効にすると `/var/mobile/te_debug.log` に記録されます。
タイムライン変換の検証には、アプリへ渡した JSON をそのまま保存する
`/var/mobile/te_last_timeline.json` と、実際に動いている
`/2/timeline/home.json` のキャプチャを機械的に diff するのが確実です。

アプリのエラー表示で失敗の種類が切り分けられます。

- 「ツイートを読み込めません」= 形式そのものが違う（パースエラー）
- 「まだツイートはありません」= パースは成功、中身を認識できていない
