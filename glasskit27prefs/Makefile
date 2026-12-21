TARGET := iphone:clang:16.5:15.0
ARCHS = arm64 arm64e
ifneq ($(shell uname -s),Darwin)
$(warning GlassKit27Prefs: building on $(shell uname -s) gives an old-ABI arm64e slice that A12+ devices refuse to load. Build on macOS for packages you install.)
endif

include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = GlassKit27Prefs
GlassKit27Prefs_FILES = GKRootListController.m
GlassKit27Prefs_FRAMEWORKS = UIKit
GlassKit27Prefs_PRIVATE_FRAMEWORKS = Preferences
GlassKit27Prefs_INSTALL_PATH = /Library/PreferenceBundles
GlassKit27Prefs_CFLAGS = -fobjc-arc

include $(THEOS_MAKE_PATH)/bundle.mk
