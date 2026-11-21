# TweetEnabler Response Fix

TweetEnabler 0.2.2 を使っている端末向けの補助パッケージです。v0.3 以降の TweetEnabler 本体にはこのパッケージの処理が統合されているため、v0.3 以降では不要です（同時に入れると競合するため、v0.3 側の `control` で自動的に置き換わるようにしています）。

0.2.2 環境で X にリポストなどを拒否されたときのエラー表示と、投稿が 1 件もないプロフィールを開いたときの変換処理を補います。

使う場合は `org.tweetenabler.responsefix_1.0.0_iphoneos-arm.deb` を入れて Twitter を再起動してください。設定はありません。

## ブラウザ用の Web Intent リンク

アプリ側から直接できない操作をブラウザで開くときの URL 形式です。なお、iOS 9 標準の Safari はすでに X のサポート対象外なので、別端末や対応ブラウザで開く用途になります（[X の対応ブラウザ](https://help.x.com/en/using-x/x-supported-browsers)）。

| 操作 | URL |
| --- | --- |
| 返信 | `https://x.com/intent/tweet?in_reply_to=投稿ID` |
| フォロー | `https://x.com/intent/follow?screen_name=ユーザー名` |
| リポスト | `https://x.com/intent/retweet?tweet_id=投稿ID` |
| DM 作成 | `https://x.com/messages/compose` |
