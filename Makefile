# iPod5,1 / iOS 9.3.5 is 32-bit only -> armv7. arm64 kept for other 64-bit iOS9 devices.
TARGET := iphone:clang:latest:9.0
ARCHS := armv7 arm64

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = TweetEnabler
TweetEnabler_FILES = Tweak.xm
TweetEnabler_CFLAGS = -fobjc-arc -Wall
TweetEnabler_FRAMEWORKS = Foundation Security

# Investigation build: adds request backtraces, session-creation logging and
# NSURLConnection tracing (hot paths - do not ship).
#   make package TE_DIAG=1
ifeq ($(TE_DIAG),1)
TweetEnabler_FILES += Diagnostics.xm
TweetEnabler_CFLAGS += -DTE_DIAG=1
endif

include $(THEOS)/makefiles/tweak.mk

SUBPROJECTS += twenablerprefs
include $(THEOS_MAKE_PATH)/aggregate.mk

after-install::
	install.exec "killall -9 Twitter || true"

# Release build (optimized, stripped, no "+debug" suffix on the .deb):
#   make clean package FINALPACKAGE=1
