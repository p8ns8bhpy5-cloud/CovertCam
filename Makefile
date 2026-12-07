DEBUG = 0
FINALPACKAGE = 1

ARCHS = arm64 arm64e

# Share the SDK and deployment targets with the PreferenceBundle.
include AxsCovertCamBuild.mk
include $(THEOS)/makefiles/common.mk

TWEAK_NAME = AxsCovertCam
AxsCovertCam_FILES = $(wildcard Hooks/*.xm Sources/*.m)
AxsCovertCam_CFLAGS = -fobjc-arc -I./Headers -I./Sources
AxsCovertCam_FRAMEWORKS = UIKit Foundation CoreFoundation AVFoundation AudioToolbox
AxsCovertCam_LIBRARIES = substrate

include $(THEOS_MAKE_PATH)/tweak.mk

SUBPROJECTS += AxsCovertCamPrefs
include $(THEOS_MAKE_PATH)/aggregate.mk
