TARGET := iphone:clang:latest:15.0
ARCHS = arm64
include $(THEOS)/makefiles/common.mk

TWEAK_NAME = LayaRPC
LayaRPC_FILES = Tweak.x
LayaRPC_CFLAGS = -fobjc-arc
LayaRPC_FRAMEWORKS = Foundation UIKit MediaPlayer Security
LayaRPC_LOGOS_DEFAULT_GENERATOR = internal

include $(THEOS_MAKE_PATH)/tweak.mk
