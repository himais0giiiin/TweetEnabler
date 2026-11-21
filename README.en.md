# TweetEnabler

A jailbreak tweak that gets Twitter for iPhone 7.29.1 working again on iOS 9.

When Twitter shut down the old v1.1 API, 7.29.1 stopped being able to sign in, post, or load most timelines.
TweetEnabler intercepts the app's network requests and routes them to the current GraphQL API or still-working REST endpoints. The app binary itself is untouched.

[日本語](README.md)

## Requirements

- Jailbroken iOS 9 (armv7 / arm64; tested on an iPod touch 5G on iOS 9.3.5)
- Twitter for iPhone 7.29.1 (other versions are untested)
- MobileSubstrate

## Installation

1. Copy the deb to the device and install it with Filza or `dpkg -i`
2. Force-quit Twitter and launch it again

No respring and no Settings configuration are needed; install it and use Twitter as usual.
OAuth signing secrets are read from Twitter's own keychain at runtime, so multiple accounts work without extra setup.

TweetEnabler bypasses Twitter 7.29.1's expired app-level certificate pinning check. Because this relaxes Twitter's extra pin check, stick to networks you trust.

## Signing In (auth_token)

X shut down both legacy password login (`POST /auth/1/xauth_password.json`) and old onboarding flows, so normal username/password sign-in no longer works. Starting in v0.3, you can sign in with a web `auth_token` cookie instead.

1. Sign in to `https://x.com` in a desktop or mobile browser.
2. Open Developer Tools (Application > Cookies > `https://x.com`) and copy the `auth_token` value (40 hex characters).
3. Open the Sign In screen in Twitter 7.29.1 on iOS 9.
4. Put any text in the username field (your `@handle` or `cookie` works), paste `auth_token` into the password field, and tap Log In.

TweetEnabler fetches `ct0` automatically, checks the account via GraphQL `Viewer`, and finishes Twitter 7.29.1's login flow. Subsequent requests for that account use the saved web session.

If you already have an older OAuth 1.0a account signed in on the device, keep it as is. Signing into the same account again with `auth_token` causes Twitter.app to erase the old OAuth 1.0a token from the keychain, and web sessions face stricter X-side limits on search and retweets.

## What Works (v0.3.7)

Verified on an iPod touch 5G running iOS 9.3.5:

- Sign-in and multiple accounts via `auth_token` cookie
- Home timeline (For You and Latest via `HomeTimeline` / `HomeLatestTimeline`)
- Notifications tab (pins the in-app experiment bucket to `ntab_urt` so live `/2/notifications/all.json` and `mentions.json` load natively)
- Posting tweets (text, images via `upload.x.com/i/media/upload.json`, quote tweets, long-form tweets over 280 characters)
- Reading full long-form tweets (`NoteTweet`)
- Deleting tweets, pinning and unpinning
- Liking and unliking
- Tweet detail and conversation threads (translated to 7.29.1's `conversationThread` format with promoted items stripped)
- Profiles by `@screen_name` or numeric user ID, including accounts with zero posts
- All profile tabs (Tweets, Tweets & Replies, Media, Likes, Pinned tweets)
- Bookmarks (list, add, remove)
- Still-live REST features such as DMs, following, and trends
- `pic.x.com` to `pic.twitter.com` URL rewrite so images render inline
- Share sheet actions (copy author's profile URL, set web session, set reply relay)

## Known X-Side Limitations

Retweets (`CreateRetweet`) work reliably on OAuth 1.0a accounts. On web-session accounts, X intermittently returns HTTP 404 without browser anti-automation headers, so you may need to tap retweet once or twice again. Quote tweets work on the first try.

Search (`SearchTimeline`) also works across all tabs on OAuth 1.0a accounts. On web-session accounts, X rejects most `SearchTimeline` calls with HTTP 404, so TweetEnabler falls back to `/1.1/search/typeahead.json` to return matching user profiles. Keyword and hashtag tweet search returns empty under web sessions.

Replies are blocked by X on both auth paths (code 37 on OAuth 1.0a; code 226, 344, or empty `tweet_results` on web sessions). To send replies, set up the bundled Cloudflare Worker relay using the official X API v2. See [ReplyRelay/README.md](ReplyRelay/README.md).

## Troubleshooting

Check these first:

- Did you force-quit and relaunch Twitter?
- Are you signed in? Without an account there are no credentials to use.
- Is an old Wi-Fi proxy still configured?

X rotates GraphQL `queryId` values and `features` flags without notice. If a specific action suddenly breaks, wait for an updated tweak release or open an issue.

## Uninstalling

Remove the package and relaunch Twitter. To clear the log file too:

```
/var/mobile/te_debug.log
```

## Notes

Credentials stay on the device. Requests only go to X / Twitter APIs (and your own ReplyRelay Worker if you configure one).

There is no Settings app panel; GraphQL query updates and maintenance are handled through tweak releases.

Build steps and internals are documented in [BUILDING.md](BUILDING.md).

## Disclaimer

This software is unofficial and not affiliated with X Corp. It modifies app network traffic in an unsupported way; use it at your own risk.

OAuth 1.0a signing uses the long-known Twitter for iPhone consumer key. Check X's terms of service before using it. The author is not responsible for any damage caused by using this tweak.

## License

MIT
