# ============================================================
# BarCraft - 原创 iOS 状态栏定制 Tweak
# 目标：iOS 16 (最低 15.0)，RootHide 架构，ElleKit 注入 SpringBoard
# 构建：make package          -> RootHide deb
#       make THEOS_PACKAGE_SCHEME=rootless package -> 普通 rootless deb
# 注意：RootHide 需使用 roothide/theos；普通 rootless 用官方 theos 即可。
# ============================================================

# RootHide 为默认方案；可通过命令行覆盖为 rootless
THEOS_PACKAGE_SCHEME ?= roothide
export THEOS_PACKAGE_SCHEME

export TARGET = iphone:clang:latest:15.0
export ARCHS = arm64 arm64e

# roothide/theos 对 rootless 路径宏的兼容提示（已按 RootHide 规范编写）
export DISABLE_ROOTLESS_COMPAT_WARNING = 1

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = BarCraft
BarCraft_FILES = Tweak.x \
                 Sources/BCPreferences.m \
                 Sources/BCNetworkSpeedMonitor.m \
                 Sources/BCStatusBarExtraView.m \
                 Sources/BCWeatherManager.m \
                 Sources/BCSpringBoardOverlay.m

# Cephei 提供 HBPreferences（配置读写与自动刷新）
BarCraft_EXTRA_FRAMEWORKS = Cephei
BarCraft_FRAMEWORKS = Foundation UIKit CoreFoundation CoreTelephony SystemConfiguration CoreLocation
BarCraft_CFLAGS = -fobjc-arc -Wno-unused-parameter -Wno-error

# 注入目标进程：SpringBoard（全局状态栏）
INSTALL_TARGET_PROCESSES = SpringBoard

include $(THEOS_MAKE_PATH)/tweak.mk

# 偏好面板作为子工程一起构建
SUBPROJECTS += preference
include $(THEOS_MAKE_PATH)/aggregate.mk
