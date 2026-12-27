# TweetEnabler

A jailbreak tweak that gets Twitter for iPhone 7.29.1 (iOS 9 and later), 6.x (iOS 8 and later), 5.0.x (iOS 5-8), and Tweetbot 2.7.2 (iOS 5-8) working again on modern X (formerly Twitter).

TweetEnabler intercepts the app's network requests, routes them to the current GraphQL API or still-working REST endpoints, and converts the responses back to formats the legacy clients understand.

[日本語](README.md)

> **Note:** AI was used in developing the code and documentation in this repository.

## Supported Environment

| App | iOS | Module | Tested on |
| --- | --- | --- | --- |
| Twitter 7.29.1 | Jailbroken iOS 9 and later (armv7 / arm64) | `TweetEnabler.dylib` | iPod touch 5G / iOS 9.3.5, iPhone 5s / iOS 10.3.3 |
| Twitter 6.x (tested on 6.13.6) | Jailbroken iOS 8 and later (armv7 / arm64) | `TweetEnabler.dylib` | iPod touch 5G / iOS 9.3.5 (iOS 8 and arm64 hardware untested) |
| Twitter 5.0.x (tested on 5.0.3) | Jailbroken iOS 5-8 (armv7) | `TweetEnablerLegacy.dylib` | iPhone 5 / iOS 6.1.4, iPhone 4S / iOS 6.1.3 |
| Tweetbot 2.7.2 | Jailbroken iOS 5-8 (armv7) | `TweetEnablerLegacy.dylib` | iPhone 5 / iOS 6.1.3, iPod touch 5G / iOS 6.1.3 |

One `.deb` package contains both modules; only the one matching the device's iOS version loads. See [Twitter 6.x](#twitter-6x), [Twitter 5.0.3](#twitter-503), and [Tweetbot 2.7.2](#tweetbot-272) for details.

## Signing In

You can sign in with a web `auth_token` cookie (works on Twitter 7.29.1, 6.x, and 5.0.3).

1. Sign in to `https://x.com` in a desktop or mobile browser.
2. Open Developer Tools (Application > Cookies > `https://x.com`) and copy the `auth_token` value (40 hex characters).
3. Open the Sign In screen in Twitter on your iPhone or iPod touch.
4. Put any text in the username field (your `@handle` or `cookie` works), paste `auth_token` into the password field, and tap Log In.

Note: On 5.0.3, the Twitter account in iOS Settings is not used. Tweetbot 2.7.2 uses an `auth_token` form on its OAuth page (see [Tweetbot 2.7.2](#tweetbot-272)).

## What Works (Twitter 7.29.1)

- Sign-in and multiple accounts
- Home timeline (For You and Latest)
- Notifications tab
- Posting tweets (text, images, quote tweets), replies, and retweets (including unretweeting)
- Reading full long-form tweets
- Deleting tweets
- Liking and unliking
- Tweet detail and conversation threads
- Viewing and editing profiles (bio, avatar, header)
- All profile tabs (Tweets, Tweets & Replies, Media, Likes)
- Search (Top, Latest, People, Photos, Videos) and trends
- List tweets and members with paging
- Bookmarks list with paging
- Direct Messages
- Creating, viewing, and voting in polls
- Link cards and translation
- `pic.x.com` to `pic.twitter.com` URL rewrite so images render inline
- Share sheet action to copy the author's profile URL

Compatibility fixes for replies, retweets, search, lists, polls, link cards, translation, and profile editing were merged from [@shima0625](https://github.com/shima0625)'s [TweetEnabler+](https://github.com/shima0625/TweetEnabler-plus) in [PR #3](https://github.com/himais0giiiin/TweetEnabler/pull/3), where they were tested on an iPhone 5s running iOS 10.3.3.

## Known Limitations (Twitter 7.29.1)

- The News and Broadcasts search tabs are approximated by searching for tweets with links or broadcast URLs.
- When a tweet has both a photo and a quoted tweet, 7.29.1 prefers the photo and may not show the quote.
- Video play counts are not shown.
- Timelines can load slowly or stutter while scrolling.

## Twitter 6.x

`TweetEnabler.dylib` now supports iOS 8 and later (`armv7` / `arm64`), handling Twitter 6.x v1.1 traffic (`NSURLConnection` / `NSURLSession`), certificate pinning, and SPDY.

### What Works (tested on 6.13.6)

- Sign-in
- Home timeline with paging
- Notifications (activity)
- Search
- Profiles and media tab
- Tweet detail and conversation threads
- Direct Messages
- Posting tweets, likes, and retweets (including unretweeting)

### Limitations

- Twitter 6.x on real iOS 8 and 64-bit (`arm64`) hardware is untested (build and binary structure verified only).
- UI fix hooks specific to 7.29.1 are disabled on 6.x.

## Twitter 5.0.3

Added via [PR #3](https://github.com/himais0giiiin/TweetEnabler/pull/3) by [@shima0625](https://github.com/shima0625) for iOS 5-8. `TweetEnablerLegacy.dylib` answers the Twitter API v1 requests made by 5.0.3 directly inside the app; no relay server is involved.

### Requirements

The system networking on iOS 5-6 has no TLS 1.2 support, so a separate tweak that adds TLS 1.2 is required. STBridge (iPhone 5) and TLSFix (iPhone 4S) were used for testing. iOS 5, 7, and 8 are build-tested only.

### What Works

- Sign-in, home timeline, profiles
- Tweets, replies, tweets with an image
- List of users who retweeted
- Search, stories, suggested users
- Lists
- Reading and sending Direct Messages
- Link cards
- Push notifications

### Limitations

- Only the first image of a multi-image tweet is shown.
- New Direct Messages appear after reopening the app.
- Stories are built from trends and image search.
- Drafts do not sync with other devices.

## Tweetbot 2.7.2

Added to `Legacy5` (`TweetEnablerLegacy.dylib`) in [PR #5](https://github.com/himais0giiiin/TweetEnabler/pull/5) by [@potechilike](https://github.com/potechilike) and Muse [AI].

### Requirements

On iOS 5-6, a separate tweak that adds TLS 1.2 support (such as Secure Bridge) is required.

### Signing In

When adding an account, enter your `auth_token` into the form shown on the OAuth page (`/oauth/authorize`).

### What Works

- Home timeline
- Posting tweets, likes, retweets, replies, and modern quote tweets (`attachment_url`)
- Direct Messages
- Search
- Lists
- Profiles
- Conversations (ancestor chain)

### Limitations

- Conversations show the ancestor chain only (a Tweetbot 2.7.2 limitation).
- Push notifications and streaming are not supported.

## Building

Requires Theos with `iPhoneOS11.4.sdk` (for `TweetEnabler`, target iOS 8.0) and `iPhoneOS9.3.sdk` (for `Legacy5`, target iOS 5.0; `11.4:5.0` also works on WSL when the 9.3 SDK is unusable). The `.deb` in `packages/` contains `TweetEnabler.dylib` (`armv7` / `arm64`), `TweetEnablerLegacy.dylib` (`armv7`), and the runtime/license files under `/Library/Application Support/TweetEnabler/`.

```bash
export THEOS=~/theos
make clean package FINALPACKAGE=1
```

When building under Windows WSL (e.g., Ubuntu), `/mnt/c` permissions default to `0777`, which causes `dpkg-deb` to fail. Copy the source directory to the Linux filesystem and fix permissions before building:

```bash
cp -r TweetEnabler ~/te-build
chmod -R u+rwX,go+rX,go-w ~/te-build
cd ~/te-build
THEOS=~/theos FINALPACKAGE=1 make clean package
```

For file structure, internal architecture, testing instructions, and endpoint mappings, see [BUILDING.md](BUILDING.md).

## Troubleshooting

X rotates GraphQL `queryId` values and `features` flags without notice. If a specific action suddenly stops working, please open an issue.

## Special Thanks

- **[@potechilike](https://github.com/potechilike) & Muse [AI]** — Contributed [PR #5](https://github.com/himais0giiiin/TweetEnabler/pull/5), adding Tweetbot 2.7.2 support to `Legacy5` (`TweetEnablerLegacy.dylib`): OAuth-page `auth_token` login, home timeline, posting, likes, retweets, replies, quote tweets, DMs, search, lists, profiles, conversations, and 64-bit ID rounding fixes.
- **[@shima0625](https://github.com/shima0625)** — Creator of [TweetEnabler+](https://github.com/shima0625/TweetEnabler-plus) and contributor of [PR #3](https://github.com/himais0giiiin/TweetEnabler/pull/3), bringing the Twitter 7.29.1 compatibility layer (replies, retweets, search, lists, polls, link cards, translation, profile editing, `x-client-transaction-id` generation, and more), Twitter 5.0.x support for iOS 5-8 (`Legacy5`), and the on-device regression test suite.
- **[@Preloading](https://github.com/Preloading)** — [TwitterAPIBridge](https://github.com/Preloading/TwitterAPIBridge) (reference for Twitter API v1 endpoints and response shapes used by the 5.0.x module).
- **[@vladkens](https://github.com/vladkens)** — [twscrape](https://github.com/vladkens/twscrape) (reference for bookmark entry and cursor parsing).

See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) for all bundled and referenced third-party libraries and licenses.

## Disclaimer

This software is unofficial and not affiliated with X Corp. It modifies app network traffic in an unsupported way; use it at your own risk.

## License

Copyright (c) 2026 himais0giiiin

Effective December 24, 2026 (JST), TweetEnabler has changed its license from MIT to the [GNU General Public License v3.0 (GPLv3)](LICENSE).

GPLv3 applies to the use, modification, and redistribution of the version containing this license change and subsequent GPLv3 versions. Commits and releases previously published under MIT remain available under the MIT license, including when used on or after December 24, 2026.

The 5.0.3 module follows [TwitterAPIBridge](https://github.com/Preloading/TwitterAPIBridge) (GPLv3) for the API and response shapes. Third-party code is listed in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
