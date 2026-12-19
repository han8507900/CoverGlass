DEBUG = 0
FINALPACKAGE = 1

ARCHS = arm64 arm64e

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = FeedRevive
FeedRevive_FILES = $(wildcard Hooks/*.xm Sources/*.m)
FeedRevive_CFLAGS = -fobjc-arc -I./Headers -I./Sources
FeedRevive_FRAMEWORKS = UIKit Foundation CoreFoundation
FeedRevive_LIBRARIES = substrate

include $(THEOS_MAKE_PATH)/tweak.mk
