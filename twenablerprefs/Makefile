ARCHS := armv7 arm64
TARGET := iphone:clang:latest:9.0

include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = TwEnablerPrefs
TwEnablerPrefs_FILES = TWEPrefsListController.m
TwEnablerPrefs_INSTALL_PATH = /Library/PreferenceBundles
TwEnablerPrefs_FRAMEWORKS = UIKit
TwEnablerPrefs_PRIVATE_FRAMEWORKS = Preferences
TwEnablerPrefs_CFLAGS = -fobjc-arc

include $(THEOS_MAKE_PATH)/bundle.mk

internal-stage::
	$(ECHO_NOTHING)mkdir -p $(THEOS_STAGING_DIR)/Library/PreferenceLoader/Preferences$(ECHO_END)
	$(ECHO_NOTHING)cp entry.plist $(THEOS_STAGING_DIR)/Library/PreferenceLoader/Preferences/TwEnabler.plist$(ECHO_END)
