DEBUG = 0
FINALPACKAGE = 1

ARCHS = arm64 arm64e

# Share the SDK and deployment targets with the PreferenceBundle.
include CoverGlassBuild.mk
include $(THEOS)/makefiles/common.mk

TWEAK_NAME = CoverGlass
CoverGlass_FILES = $(wildcard Hooks/*.xm Sources/*.m)
CoverGlass_CFLAGS = -fobjc-arc -I./Headers -I./Sources
CoverGlass_FRAMEWORKS = UIKit Foundation CoreFoundation
CoverGlass_LIBRARIES = substrate

include $(THEOS_MAKE_PATH)/tweak.mk

SUBPROJECTS += CoverGlassPrefs
include $(THEOS_MAKE_PATH)/aggregate.mk
