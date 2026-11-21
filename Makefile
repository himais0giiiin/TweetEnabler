# iPod5,1 / iOS 9.3.5 is 32-bit only -> armv7. arm64 kept for other 64-bit iOS9 devices.
TARGET := iphone:clang:10.3:9.0
ARCHS := armv7 arm64

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = TweetEnabler
TweetEnabler_FILES = Tweak.xm ProfileLink.x
TweetEnabler_CFLAGS = -fobjc-arc -Wall
TweetEnabler_FRAMEWORKS = Foundation Security UIKit
TweetEnabler_LDFLAGS = -lc++abi -Wl,-U,__Unwind_Resume -Wl,-U,___gxx_personality_v0

ifeq ($(TE_LOGIN_DIAG),1)
TweetEnabler_FILES += LoginDiagnostics.xm
TweetEnabler_CFLAGS += -DTE_LOGIN_DIAG=1
endif

# Investigation build: adds request backtraces, session-creation logging and
# NSURLConnection tracing (hot paths - do not ship).
#   make package TE_DIAG=1
ifeq ($(TE_DIAG),1)
TweetEnabler_FILES += Diagnostics.xm
TweetEnabler_CFLAGS += -DTE_DIAG=1
endif

include $(THEOS)/makefiles/tweak.mk

after-install::
	install.exec "killall -9 Twitter || true"

# Release build (optimized, stripped, no "+debug" suffix on the .deb):
#   make clean package FINALPACKAGE=1
