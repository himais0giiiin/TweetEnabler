# TweetEnabler

A jailbreak tweak that restores tweeting and other actions in Twitter for iPhone 7.29.1 on iOS 9.

Twitter retired the old v1.1 API, which left 7.29.1 unable to post or like anything.
TweetEnabler intercepts the app's requests and re-routes them to the current GraphQL API.
The app binary itself is not patched.

[日本語](README.md)

## Requirements

- Jailbroken iOS 9 (armv7 / arm64; tested on an iPod touch 5G running iOS 9.3.5)
- Twitter for iPhone 7.29.1 (other versions are untested)
- MobileSubstrate, PreferenceLoader
- An account already signed in to Twitter

## Installation

1. Copy the deb to the device and install it with Filza or `dpkg -i`
2. Force-quit Twitter and launch it again

No respring is needed, and there is nothing to configure. The OAuth token secret used
for signing is read from Twitter's own keychain at runtime, so multiple accounts work
without any setup.

## What works

- Posting tweets (text and images)
- Liking and unliking
- Retweeting and undoing retweets
- Tweet detail view
- Profile view and the profile tweet list

## What does not work

- Replies
- Quote tweets
- Long-form tweets (over 280 characters)

Replies specifically require device attestation (App Attest) on Twitter's side.
That mechanism was introduced in iOS 14, so an iOS 9 device cannot produce it.
The request is built correctly, but the server rejects it with code 37.
There is no way around this from the tweak.

## Settings

Available under TweetEnabler in the Settings app. The defaults are usually fine.

| Item | Description |
| --- | --- |
| Enabled | Turns the tweak on and off |
| queryId, features | Used to follow Twitter's API changes (see below) |
| Verbose log | For troubleshooting; leave off normally |
| Keychain dump | Development aid; writes secrets in plain text, so leave off |
| Quit Twitter | Restarts the app so changes take effect |

## When something stops working

Twitter changes GraphQL query identifiers (queryId) and required flags (features)
without notice. When that happens, the affected action starts failing. You can
recover by entering the new value in the settings.

1. Open x.com in a desktop browser and open the Network tab of the developer tools
2. Filter by the operation name (CreateTweet for posting, FavoriteTweet for likes,
   CreateRetweet for retweets, UserTweets for the profile tweet list)
3. Perform the action once
4. Read the queryId out of the recorded request URL

```
https://x.com/i/api/graphql/hIL9XdleMYEtVXOZVbr8Bg/CreateTweet
                            ^^^^^^^^^^^^^^^^^^^^^^ this is the queryId
```

5. Paste it into the matching field in the settings and restart Twitter

The features object can be copied from the request payload the same way.
Leaving a field empty restores the built-in value.

## Troubleshooting

Check these first.

- Was Twitter fully quit and relaunched?
- Is the account signed in? Without it there are no credentials to read.
- Is a Wi-Fi proxy still configured on the device?

Enabling the verbose log writes to `/var/mobile/te_debug.log`. A healthy run looks
like this.

```
intercepted /1.1/statuses/update.json
rewrote -> CreateTweet
CreateTweet ok -> translated to v1.1
```

A line containing `refused: {"errors":[{"code":...}]}` means the server rejected the
request. Code 37 is the device attestation error and is the known limitation on replies.

Turn the verbose log back off when you are done; it writes on every request.

## Uninstalling

Remove the package and relaunch Twitter. To clean up the leftover files as well:

```
/var/mobile/Library/Preferences/com.himais0giiiin.twenabler.plist
/var/mobile/te_debug.log
```

## Notes

Credentials stay on the device. The only host contacted is Twitter's API; the tweak
does not send anything anywhere else.

The keychain dump option is kept for development. While enabled it stores secrets in
plain text, so turn it off afterwards and delete `/var/mobile/te_keychain_dump.txt`.

For the profile screen the tweak pins an in-app experiment bucket to the newer
timeline format. To go back to the old one, set `urt_profile` to `control` in the
preferences file. This is not normally necessary.

Build instructions and internals are in [BUILDING.md](BUILDING.md).

## Disclaimer

This software is unofficial and is not affiliated with Twitter (X Corp.) in any way.
It alters the app's network traffic in a way that is not officially supported, so use
it at your own risk.

Requests are signed with the Twitter for iPhone consumer key. That value has been
publicly known for years, but you should review the relevant terms of service before
using it. The author accepts no liability for any damage resulting from the use of
this software.

## License

MIT
