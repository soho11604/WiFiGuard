TARGET := iphone:clang:latest:15.0
ARCHS = arm64 arm64e
THEOS_PACKAGE_SCHEME ?= roothide

include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = WiFiGuardPrefs

WiFiGuardPrefs_FILES = WGPRootListController.m
WiFiGuardPrefs_FRAMEWORKS = UIKit Foundation CoreFoundation
WiFiGuardPrefs_PRIVATE_FRAMEWORKS = Preferences
WiFiGuardPrefs_INSTALL_PATH = /Library/PreferenceBundles
WiFiGuardPrefs_CFLAGS = -fobjc-arc -Wall

include $(THEOS_MAKE_PATH)/bundle.mk
