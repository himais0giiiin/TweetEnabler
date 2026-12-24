# TweetEnabler

A jailbreak tweak that gets Twitter for iPhone 7.29.1 working again on iOS 9.

TweetEnabler intercepts the app's network requests and routes them to the current GraphQL API or still-working REST endpoints.

[日本語](README.md)

> **Note:** AI was used in developing the code and documentation in this repository.

## Supported Environment

- Jailbroken iOS 9 (armv7 / arm64; tested on an iPod touch 5G on iOS 9.3.5)
- Twitter for iPhone 7.29.1 (other versions are untested)

## Signing In

You can sign in with a web `auth_token` cookie.

1. Sign in to `https://x.com` in a desktop or mobile browser.
2. Open Developer Tools (Application > Cookies > `https://x.com`) and copy the `auth_token` value (40 hex characters).
3. Open the Sign In screen in Twitter 7.29.1 on iOS 9.
4. Put any text in the username field (your `@handle` or `cookie` works), paste `auth_token` into the password field, and tap Log In.

## What Works

Verified on an iPod touch 5G running iOS 9.3.5:

- Sign-in and multiple accounts
- Home timeline (For You and Latest)
- Notifications tab
- Posting tweets (text, images, quote tweets)
- Reading full long-form tweets
- Deleting tweets
- Liking and unliking
- Tweet detail and conversation threads
- Profiles
- All profile tabs (Tweets, Tweets & Replies, Media, Likes)
- Bookmarks list
- Direct Messages
- `pic.x.com` to `pic.twitter.com` URL rewrite so images render inline
- Share sheet action to copy the author's profile URL

## Known Limitations

Some actions are blocked by X's server-side checks.

Retweets (`CreateRetweet`) frequently get HTTP 404 from X, so retrying once or twice is needed and it mostly fails in practice. Quote tweets work normally.

Search (`SearchTimeline`) is also mostly rejected with HTTP 404 by X. When that happens, TweetEnabler falls back to returning matching user accounts only. Keyword and hashtag tweet searches return empty.

Sending replies is blocked by X's automated-request checks.

## Building

Requires Theos and an SDK targeting iOS 9.0 (such as `iPhoneOS10.3.sdk`, configured as `TARGET := iphone:clang:10.3:9.0`). By default, the Makefile builds a universal binary (`armv7` / `arm64`) and outputs the `.deb` package (containing `TweetEnabler.dylib` and `TweetEnabler.plist`) into `packages/`.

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

For file structure, internal architecture, and endpoint mappings, see [BUILDING.md](BUILDING.md).

## Troubleshooting

X rotates GraphQL `queryId` values and `features` flags without notice. If a specific action suddenly stops working, please open an issue.

## Disclaimer

This software is unofficial and not affiliated with X Corp. It modifies app network traffic in an unsupported way; use it at your own risk.

## License

Copyright (c) 2026 himais0giiiin

Effective December 24, 2026 (JST), TweetEnabler has changed its license from MIT to the [GNU General Public License v3.0 (GPLv3)](LICENSE).

GPLv3 applies to the use, modification, and redistribution of the version containing this license change and subsequent GPLv3 versions. Commits and releases previously published under MIT remain available under the MIT license, including when used on or after December 24, 2026.

The previous MIT license and copyright notice are preserved in [licenses/MIT-previous.txt](licenses/MIT-previous.txt). Third-party code and assets with separate licenses remain subject to their respective terms.
