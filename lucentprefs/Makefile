TARGET := iphone:clang:16.5:15.0
ARCHS = arm64 arm64e
ifneq ($(shell uname -s),Darwin)
$(warning LucentPrefs: building on $(shell uname -s) gives an old-ABI arm64e slice that A12+ devices refuse to load. Build on macOS for packages you install.)
endif

include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = LucentPrefs
LucentPrefs_FILES = LCRootListController.m
LucentPrefs_FRAMEWORKS = UIKit
LucentPrefs_PRIVATE_FRAMEWORKS = Preferences
LucentPrefs_INSTALL_PATH = /Library/PreferenceBundles
LucentPrefs_CFLAGS = -fobjc-arc

include $(THEOS_MAKE_PATH)/bundle.mk
