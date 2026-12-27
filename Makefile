# Support iOS 8+ (armv7 for iPod5,1 / arm64 for iPhone 6 and newer).
# Using 11.4 SDK for TweetEnabler avoids missing memcmp/memcpy/memset in some 10.3 SDK builds.
# Legacy5/Makefile retains its own TARGET = iphone:clang:9.3:5.0.
TARGET := iphone:clang:11.4:8.0
ARCHS := armv7 arm64
# Some SDKs carry a private WebKit stub that would hide the public framework.
TARGET_PRIVATE_FRAMEWORK_INCLUDE_PATH = $(ISYSROOT)/System/Library/Frameworks
TARGET_PRIVATE_FRAMEWORK_PATH = $(SYSROOT)/System/Library/Frameworks

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = TweetEnabler
TweetEnabler_FILES = Tweak.xm ProfileLink.x Compat/TECompat.m
TweetEnabler_CFLAGS = -fobjc-arc -Wall
# -O0 is the setting the compat layer was tested with on devices.
Compat/TECompat.m_CFLAGS = -O0
TweetEnabler_FRAMEWORKS = Foundation Security CFNetwork UIKit WebKit QuartzCore CoreGraphics CoreText
TweetEnabler_LIBRARIES = substrate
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

# Twitter 5.0.x (iOS 5-8) is a separate armv7 dylib.
SUBPROJECTS = Legacy5
include $(THEOS)/makefiles/aggregate.mk

internal-stage::
	cp LICENSE THIRD_PARTY_NOTICES.md "$(THEOS_STAGING_DIR)/Library/Application Support/TweetEnabler/"

after-install::
	install.exec "killall -9 Twitter || true"

# Release build (optimized, stripped, no "+debug" suffix on the .deb):
#   make clean package FINALPACKAGE=1
