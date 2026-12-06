# ============================================================
# BarCraftPreference - 纯系统 PSListController 设置面板子工程（零依赖）
# ============================================================

include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = BarCraftPreference
# 偏好 bundle 必须安装在 PreferenceBundles；entry plist 单独放在 Preferences 目录
BarCraftPreference_INSTALL_PATH = /Library/PreferenceBundles
BarCraftPreference_FILES = BCRootListController.m BCSubListControllers.m
# 零依赖：不链接 CepheiPrefs / Cephei
BarCraftPreference_FRAMEWORKS = Foundation UIKit
# Preferences 私有框架不显式链接：下载的 Theos SDK 中可能不含它，
# PSListController / PSSpecifier 在运行时由设置进程提供，ObjC 消息动态解析。
BarCraftPreference_CFLAGS = -fobjc-arc -Wno-unused-parameter -Wno-error
# PSListController 是系统私有类，运行时由设置进程提供，链接期用动态查找
BarCraftPreference_LDFLAGS += -undefined dynamic_lookup

include $(THEOS_MAKE_PATH)/bundle.mk

# 把设置入口与图标安装到 PreferenceLoader 可发现的位置
internal-stage::
	$(ECHO_NOTHING)mkdir -p $(THEOS_STAGING_DIR)/Library/PreferenceLoader/Preferences$(ECHO_END)
	$(ECHO_NOTHING)cp entry.plist $(THEOS_STAGING_DIR)/Library/PreferenceLoader/Preferences/BarCraft.plist$(ECHO_END)
	$(ECHO_NOTHING)cp Resources/bc_entry.png $(THEOS_STAGING_DIR)/Library/PreferenceLoader/Preferences/bc_entry.png$(ECHO_END)
	$(ECHO_NOTHING)cp Resources/bc_entry@2x.png $(THEOS_STAGING_DIR)/Library/PreferenceLoader/Preferences/bc_entry@2x.png$(ECHO_END)
	$(ECHO_NOTHING)cp Resources/bc_entry@3x.png $(THEOS_STAGING_DIR)/Library/PreferenceLoader/Preferences/bc_entry@3x.png$(ECHO_END)
