# ============================================================
# BarCraftPreference - Cephei / PSListController 设置面板子工程
# ============================================================

include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = BarCraftPreference
# 显式指定安装路径，PreferenceLoader 会在此目录下发现 bundle 与 entry plist
BarCraftPreference_INSTALL_PATH = /Library/PreferenceLoader/Preferences
BarCraftPreference_FILES = BCRootListController.m BCSubListControllers.m
BarCraftPreference_EXTRA_FRAMEWORKS = CepheiPrefs Cephei
BarCraftPreference_FRAMEWORKS = Foundation UIKit
# Preferences 框架由 CepheiPrefs/运行时提供，下载的 Theos SDK 中可能不含该私有框架
# 不显式链接：ObjC 消息在运行时解析，避免 ld 报 framework not found
BarCraftPreference_CFLAGS = -fobjc-arc -Wno-unused-parameter

include $(THEOS_MAKE_PATH)/bundle.mk

# 把设置入口与图标安装到 PreferenceLoader 可发现的位置
internal-stage::
	$(ECHO_NOTHING)mkdir -p $(THEOS_STAGING_DIR)/Library/PreferenceLoader/Preferences$(ECHO_END)
	$(ECHO_NOTHING)cp entry.plist $(THEOS_STAGING_DIR)/Library/PreferenceLoader/Preferences/BarCraft.plist$(ECHO_END)
	$(ECHO_NOTHING)cp Resources/bc_entry.png $(THEOS_STAGING_DIR)/Library/PreferenceLoader/Preferences/bc_entry.png$(ECHO_END)
