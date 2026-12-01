DEBUG = 0
FINALPACKAGE = 1

ARCHS = arm64 arm64e

include PowerProbeBuild.mk
include $(THEOS)/makefiles/common.mk

TWEAK_NAME = PowerProbe
PowerProbe_FILES = $(wildcard Hooks/*.xm Sources/*.m)
PowerProbe_CFLAGS = -fobjc-arc -I./Headers -I./Sources
PowerProbe_FRAMEWORKS = UIKit Foundation CoreFoundation
PowerProbe_LIBRARIES = substrate

include $(THEOS_MAKE_PATH)/tweak.mk
