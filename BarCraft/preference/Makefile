# ============================================================
# BarCraftPreference - 纯 UIKit 表格设置面板子工程（零依赖）
# ============================================================

include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = BarCraftPreference
# 偏好 bundle 必须安装在 PreferenceBundles；entry plist 单独放在 Preferences 目录
BarCraftPreference_INSTALL_PATH = /Library/PreferenceBundles
BarCraftPreference_FILES = BCSettingItem.m BCSettingLoader.m BCCardCell.m BCGenericTableViewController.m BCRootViewController.m
# 零依赖：不链接 CepheiPrefs / Cephei
BarCraftPreference_FRAMEWORKS = Foundation UIKit
# 只声明 PSViewController 最小接口供 PreferenceLoader 校验入口类；
# 实际类由设置进程在运行时提供，不显式链接 Preferences.framework。
BarCraftPreference_CFLAGS = -fobjc-arc -Wno-unused-parameter -Wno-error
BarCraftPreference_LDFLAGS += -undefined dynamic_lookup

include $(THEOS_MAKE_PATH)/bundle.mk

# 把设置入口与图标安装到 PreferenceLoader 可发现的位置
internal-stage::
	$(ECHO_NOTHING)mkdir -p $(THEOS_STAGING_DIR)/Library/PreferenceLoader/Preferences$(ECHO_END)
	$(ECHO_NOTHING)cp entry.plist $(THEOS_STAGING_DIR)/Library/PreferenceLoader/Preferences/BarCraft.plist$(ECHO_END)
	$(ECHO_NOTHING)cp Resources/bc_entry.png $(THEOS_STAGING_DIR)/Library/PreferenceLoader/Preferences/bc_entry.png$(ECHO_END)
	$(ECHO_NOTHING)cp Resources/bc_entry@2x.png $(THEOS_STAGING_DIR)/Library/PreferenceLoader/Preferences/bc_entry@2x.png$(ECHO_END)
	$(ECHO_NOTHING)cp Resources/bc_entry@3x.png $(THEOS_STAGING_DIR)/Library/PreferenceLoader/Preferences/bc_entry@3x.png$(ECHO_END)
