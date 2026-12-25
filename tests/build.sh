#!/usr/bin/env bash
# Builds the test programs into tests/bin. They run on a device: copy one over
# and start it from a shell. No account or network access is needed.
#   compat-tests        iOS 9+, arm64 (Compat/)
#   legacy5-core-tests  iOS 5+, armv7 (Legacy5/Core/)
set -eu
cd "$(dirname "$0")/.."
: "${THEOS:?Set THEOS to your Theos installation}"
TC="${TC:-$THEOS/toolchain/linux/iphone/bin}"
SDK="${SDK:-$THEOS/sdks/iPhoneOS9.3.sdk}"
mkdir -p tests/bin
cc() { "$TC/clang" -isysroot "$SDK" -B "$TC" -w "$@"; }
frameworks=(-framework Foundation -framework CFNetwork -framework Security)

cc -target arm64-apple-ios9.0 -fobjc-arc -I "$THEOS/vendor/include" -F "$THEOS/vendor/lib" \
    -L "$THEOS/vendor/lib" tests/compat-tests.m -o tests/bin/compat-tests "${frameworks[@]}" \
    -framework UIKit -framework WebKit -framework QuartzCore -framework CoreGraphics \
    -framework CoreText -lsubstrate &
compat=$!
legacy=(-target armv7-apple-ios5.0 -fobjc-arc -fno-modules -include Legacy5/T5Prefix.h -c)
cc "${legacy[@]}" tests/legacy5-core-tests.m -o tests/bin/core.o
cc "${legacy[@]}" Legacy5/T5Foundation.m -o tests/bin/foundation.o
# No -fobjc-arc when linking: iOS 5 has the ARC runtime, so libarclite is not needed.
cc -target armv7-apple-ios5.0 -Wl,-flat_namespace tests/bin/core.o tests/bin/foundation.o \
    -o tests/bin/legacy5-core-tests "${frameworks[@]}" -lobjc
wait $compat
for name in compat-tests legacy5-core-tests; do "$TC/ldid" -S "tests/bin/$name"; done
