SHELL         = /bin/bash
ARCHS         = arm64
TARGET        = iphone:clang:14.5:14.0

include $(THEOS)/makefiles/common.mk

SDK = $(THEOS)/sdks/iPhoneOS14.5.sdk

TWEAK_NAME = DuyLocIosCheat
DuyLocIosCheat_FILES   = DuyLocIosCheat_Combined.xm
DuyLocIosCheat_FRAMEWORKS = UIKit Foundation WebKit
DuyLocIosCheat_CFLAGS  = -fobjc-arc \
                          -isystem $(SDK)/usr/include \
                          -iframework $(SDK)/System/Library/Frameworks \
                          -I$(THEOS)/vendor/include \
                          -I$(THEOS)/vendor/lib/CydiaSubstrate.framework/Headers \
                          -DTARGET_OS_IPHONE=1 \
                          -DTHEOS_LEAN_AND_MEAN \
                          -fno-modules \
                          -Wno-error
DuyLocIosCheat_LDFLAGS = -F$(THEOS)/vendor/lib \
                          -framework CydiaSubstrate \
                          -Wl,-platform_version,ios,14.0,14.5 \
                          -Wl,-rpath,@loader_path/Frameworks

TARGET_CC  = /home/runner/.local/bin/ios-clang
TARGET_CXX = /home/runner/.local/bin/ios-clang++
TARGET_LD  = /home/runner/.local/bin/ios-clang++

# Disable module flags + Apple-only linker flags (Linux lld doesn't support them)
MODULESFLAGS =
LEGACYFLAGS  =

TARGET_LIPO = /home/runner/.local/bin/lipo

include $(THEOS)/makefiles/tweak.mk
