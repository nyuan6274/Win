TARGET := iphone:clang:latest:14.0
ARCHS = arm64 arm64e
include $(THEOS)/makefiles/common.mk

LIBRARY_NAME = JBTSGhost_v9
JBTSGhost_v9_FILES = Tweak.m
JBTSGhost_v9_CFLAGS = -fobjc-arc
JBTSGhost_v9_FRAMEWORKS = UIKit Foundation
JBTSGhost_v9_INSTALL_PATH = @executable_path/Frameworks
JBTSGhost_v9_LDFLAGS = -install_name @executable_path/Frameworks/JBTSGhost_v9.dylib

include $(THEOS_MAKE_PATH)/library.mk
