TARGET := iphone:clang:latest:9.0
ARCHS := armv7 arm64

include $(THEOS)/makefiles/common.mk

TWEAK_NAME := TweetEnablerResponseFix
TweetEnablerResponseFix_FILES := ResponseFix.x
TweetEnablerResponseFix_CFLAGS := -fobjc-arc
TweetEnablerResponseFix_FRAMEWORKS := Foundation CFNetwork

include $(THEOS_MAKE_PATH)/tweak.mk

after-stage::
	install -Dm644 ../LICENSE "$(THEOS_STAGING_DIR)/usr/share/doc/org.tweetenabler.responsefix/copyright"
