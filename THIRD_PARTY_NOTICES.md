# Third-party notices

TweetEnabler is distributed under the GNU General Public License version 3 (see
LICENSE). It includes or adapts the following third-party code.

## HeaderRuntime

`layout/Library/Application Support/TweetEnabler/HeaderRuntime/` contains
JavaScript used to compute X's client header in a web view on iOS 9: Babel
standalone, core-js, regenerator-runtime, js-sha256, web-animations-js and a
bootstrap that follows XClientTransaction. Each license file is in that folder.

## twscrape

Compat/BookmarkReference.h adapts twscrape API._gql_entries and API._get_cursor into Objective-C.
Source commit: 840a475944e19d3bfccff1d4a5ec0e3a723b0c61
Source: https://raw.githubusercontent.com/vladkens/twscrape/840a475944e19d3bfccff1d4a5ec0e3a723b0c61/twscrape/api.py

MIT License

Copyright (c) 2023 vladkens

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.

## TwitterAPIBridge

Legacy5/ follows TwitterAPIBridge for the Twitter API v1 endpoints that
Twitter for iPhone 5.0.x calls and for the JSON shapes it expects (fields,
defaults, activity entries). No server code is included; the module answers
those requests on the device.

Author: Preloading
Source: https://github.com/Preloading/TwitterAPIBridge
License: GNU General Public License version 3 (see LICENSE)
