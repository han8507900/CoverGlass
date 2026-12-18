DEBUG = 0
FINALPACKAGE = 1

ARCHS = arm64 arm64e

include FeedProbeBuild.mk
include $(THEOS)/makefiles/common.mk

TWEAK_NAME = FeedProbe
FeedProbe_FILES = $(wildcard Hooks/*.xm Sources/*.m)
FeedProbe_CFLAGS = -fobjc-arc -I./Headers -I./Sources
FeedProbe_FRAMEWORKS = UIKit Foundation CoreFoundation
FeedProbe_LIBRARIES = substrate

include $(THEOS_MAKE_PATH)/tweak.mk
