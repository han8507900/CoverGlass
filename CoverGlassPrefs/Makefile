include ../CoverGlassBuild.mk
include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = CoverGlassPrefs
CoverGlassPrefs_FILES = $(wildcard *.m)
CoverGlassPrefs_CFLAGS = -fobjc-arc -I../Sources
CoverGlassPrefs_FRAMEWORKS = UIKit Foundation CoreFoundation
CoverGlassPrefs_PRIVATE_FRAMEWORKS = Preferences
CoverGlassPrefs_INSTALL_PATH = /Library/PreferenceBundles

include $(THEOS_MAKE_PATH)/bundle.mk
