include ../AxsCovertCamBuild.mk
include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = AxsCovertCamPrefs
AxsCovertCamPrefs_FILES = $(wildcard *.m)
AxsCovertCamPrefs_CFLAGS = -fobjc-arc -I../Sources
AxsCovertCamPrefs_FRAMEWORKS = UIKit Foundation CoreFoundation
AxsCovertCamPrefs_PRIVATE_FRAMEWORKS = Preferences
AxsCovertCamPrefs_INSTALL_PATH = /Library/PreferenceBundles

include $(THEOS_MAKE_PATH)/bundle.mk
