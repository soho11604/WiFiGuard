TARGET := iphone:clang:latest:15.0
ARCHS = arm64 arm64e
THEOS_PACKAGE_SCHEME ?= roothide
INSTALL_TARGET_PROCESSES = SpringBoard Preferences

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = WiFiGuard

WiFiGuard_FILES = Tweak.x
WiFiGuard_CFLAGS = -fobjc-arc -Wall
WiFiGuard_FRAMEWORKS = Foundation UIKit CoreFoundation

include $(THEOS_MAKE_PATH)/tweak.mk

SUBPROJECTS += wifiguardprefs wifiguard-ctl
include $(THEOS_MAKE_PATH)/aggregate.mk
