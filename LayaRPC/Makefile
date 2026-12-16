TARGET := iphone:clang:latest:14.0
ARCHS := arm64 arm64e
INSTALL_TARGET_PROCESSES = Laya

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = LayaRPC
LayaRPC_FILES = Tweak.xm
LayaRPC_CFLAGS = -fobjc-arc
LayaRPC_FRAMEWORKS = Foundation UIKit MediaPlayer
LayaRPC_PRIVATE_FRAMEWORKS = MediaRemote

include $(THEOS_MAKE_PATH)/tweak.mk
