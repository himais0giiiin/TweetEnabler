# Twitter for iOS 5.0.x: 32-bit only, iOS 5.0 minimum. Built from the top-level Makefile.
ARCHS = armv7
TARGET = iphone:clang:9.3:5.0

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = TweetEnablerLegacy
TweetEnablerLegacy_FILES = TE5Main.m T5Foundation.m
# -O0 is the setting this module was tested with on devices.
TweetEnablerLegacy_CFLAGS = -fobjc-arc -fno-modules -O0 -include T5Prefix.h -Wno-unused-function -Wno-unused-variable -Wno-unguarded-availability -Wno-unguarded-availability-new
TweetEnablerLegacy_FRAMEWORKS = Foundation Security CFNetwork CoreText CoreGraphics
# The iOS 9 SDK puts NSURLConnection/NSURLProtocol/NSHTTPURLResponse in
# CFNetwork; on iOS 5-8 they live in Foundation. Flat namespace lets dyld
# bind them from whichever loaded image exports them.
TweetEnablerLegacy_LDFLAGS = -Wl,-flat_namespace -Wl,-undefined,dynamic_lookup

include $(THEOS_MAKE_PATH)/tweak.mk
