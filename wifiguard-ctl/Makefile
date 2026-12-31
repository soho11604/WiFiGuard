TARGET := iphone:clang:latest:15.0
ARCHS = arm64 arm64e
THEOS_PACKAGE_SCHEME ?= roothide

include $(THEOS)/makefiles/common.mk

TOOL_NAME = wifiguard-ctl

wifiguard-ctl_FILES = main.m
wifiguard-ctl_CFLAGS = -fobjc-arc -Wall
wifiguard-ctl_FRAMEWORKS = Foundation CoreFoundation SystemConfiguration
wifiguard-ctl_CODESIGN_FLAGS = -Sentitlements.plist
wifiguard-ctl_INSTALL_PATH = /usr/bin

include $(THEOS_MAKE_PATH)/tool.mk
