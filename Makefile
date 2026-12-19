TARGET := iphone:clang:16.5:15.0
# SpringBoard is arm64e on A12+, so this tweak needs the arm64e slice. Build it on
# macOS (Xcode) for the new arm64e ABI that iOS 15+ requires; Linux toolchains only
# make the old one, which A12+ devices refuse to load.
ARCHS = arm64 arm64e
INSTALL_TARGET_PROCESSES = SpringBoard
THEOS_PACKAGE_SCHEME ?= rootless

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = Lucent
Lucent_FILES = Tweak.x LGIconStyler.c
Lucent_CFLAGS = -fobjc-arc -O2
Lucent_FRAMEWORKS = UIKit QuartzCore CoreGraphics

include $(THEOS_MAKE_PATH)/tweak.mk

SUBPROJECTS += lucentprefs
include $(THEOS_MAKE_PATH)/aggregate.mk
