# TweetEnabler の返信中継

Cloudflare Worker と D1 を使い、iPod の Twitter 7.29.1 で書いたテキスト返信を X 公式 API（v2）経由で送る仕組みです。初回の認可だけ iPhone や PC のブラウザで行います。iPod 側で使っているアカウントと、ブラウザで認可する X アカウントは同じものにしてください。

なお、現在の X 公式 API（従量課金）の仕様上、元の投稿者が自分をメンションしているか、自分の投稿を引用している場合にしか返信できません。条件を満たさない投稿への返信は X 側で拒否されます。詳しくは [X の返信 API 仕様](https://docs.x.com/x-api/posts/manage-tweets/introduction#reply-to-a-post) を参照してください。

## Worker の配置

1. [X Developer Console](https://console.x.com/) でアプリを作り、OAuth 2.0 の種類を Web App にします。コールバック URL に `https://<Workerのホスト>/callback` を登録します。
2. このディレクトリで `wrangler d1 create tweetenabler-replies` を実行し、出力されたデータベース ID を `wrangler.jsonc` に書きます。続けて `wrangler d1 execute tweetenabler-replies --remote --file schema.sql` でテーブルを作ります。
3. Worker に次の環境変数とシークレットを設定します。`X_CLIENT_SECRET` と `RELAY_ENCRYPTION_KEY` は `wrangler secret put <名前>` で入れます。

   | 名前                   | 内容                                              |
   | ---------------------- | ------------------------------------------------- |
   | `RELAY_ORIGIN`         | Worker の HTTPS オリジン（末尾の `/` は付けない） |
   | `ALLOWED_X_USER_IDS`   | 利用を許可する X の数値ユーザー ID（自分の ID）   |
   | `X_CLIENT_ID`          | Web App の OAuth 2.0 Client ID                    |
   | `X_CLIENT_SECRET`      | Web App の OAuth 2.0 Client Secret                |
   | `RELAY_ENCRYPTION_KEY` | 32 バイトの乱数を Base64URL にした文字列          |

   暗号化キーは `node -e "console.log(require('node:crypto').randomBytes(32).toString('base64url'))"` で作れます。あとから変えると再認可が必要です。

4. `wrangler deploy` でデプロイし、`/health` が返るか確かめます。

## iPod 側の設定

1. iPhone か PC のブラウザで Worker の `/connect` を開き、X の認可画面でアクセスを許可します。画面に出る 43 文字の連携キーを控えておきます（再連携すると古いキーは使えなくなります）。
2. iPod の `/var/mobile/Library/Preferences/com.himais0giiiin.twenabler.plist` に、`reply_relay_origin` キーで Worker のオリジン（`https://...`）を書きます。
3. Twitter.app で適当な投稿の共有メニューを開き、「返信中継を設定」を選んで連携キーを保存します。キーは端末のキーチェーンに入ります。
4. Twitter.app から返信を送り、元投稿の返信欄に出るか確かめます。通信エラーが出た場合も、再送する前に一度返信欄を確認してください。

連携をやめるときは、共有メニューの「返信中継を設定」でキーを空にして保存し、X 側の「連携しているアプリ」から許可を外します。Worker は返信先 ID と本文を X に中継するだけで、本文は D1 に残しません。D1 に保存するのは暗号化した OAuth トークンと二重送信防止用のハッシュだけです。

## ローカルでのテスト

`node --test worker.test.mjs` を実行すると、ローカルの SQLite にスキーマを当てた状態で、認可や返信成功、アカウント不一致、X 側の拒否を一通りモック検証できます。
