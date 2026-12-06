# ============================================================
# BarCraftPreference - 纯 UIKit 表格设置面板子工程（零依赖）
# ============================================================

include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = BarCraftPreference
# 偏好 bundle 必须安装在 PreferenceBundles；entry plist 单独放在 Preferences 目录
BarCraftPreference_INSTALL_PATH = /Library/PreferenceBundles
BarCraftPreference_FILES = BCPaneModel.m BCCardCell.m BCBaseListController.m BCRootListController.m BCSubListControllers.m
# 零依赖：不链接 CepheiPrefs / Cephei
BarCraftPreference_FRAMEWORKS = Foundation UIKit
# Preferences 私有框架不显式链接：PSListController 在运行时由设置进程提供，
# 链接期用动态查找（v4 已验证该 import 在 Theos SDK 中可用）。
BarCraftPreference_CFLAGS = -fobjc-arc -Wno-unused-parameter -Wno-error
BarCraftPreference_LDFLAGS += -undefined dynamic_lookup

# 面板里显示的版本号直接取 ../control 的 Version，保证与 deb 包版本一致
BC_VERSION := $(shell sed -n 's/^Version: *//p' $(CURDIR)/../control | tr -d '\r\n')
ifeq ($(strip $(BC_VERSION)),)
BC_VERSION := 1.0.1
endif
BarCraftPreference_CFLAGS += -DBC_VERSION_STRING=@\"$(BC_VERSION)\"

include $(THEOS_MAKE_PATH)/bundle.mk

# 把设置入口与图标安装到 PreferenceLoader 可发现的位置
internal-stage::
	$(ECHO_NOTHING)mkdir -p $(THEOS_STAGING_DIR)/Library/PreferenceLoader/Preferences$(ECHO_END)
	$(ECHO_NOTHING)cp entry.plist $(THEOS_STAGING_DIR)/Library/PreferenceLoader/Preferences/BarCraft.plist$(ECHO_END)
	$(ECHO_NOTHING)cp Resources/bc_entry.png $(THEOS_STAGING_DIR)/Library/PreferenceLoader/Preferences/bc_entry.png$(ECHO_END)
	$(ECHO_NOTHING)cp Resources/bc_entry@2x.png $(THEOS_STAGING_DIR)/Library/PreferenceLoader/Preferences/bc_entry@2x.png$(ECHO_END)
	$(ECHO_NOTHING)cp Resources/bc_entry@3x.png $(THEOS_STAGING_DIR)/Library/PreferenceLoader/Preferences/bc_entry@3x.png$(ECHO_END)
