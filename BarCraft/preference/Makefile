# ============================================================
# BarCraftPreference - 纯 UIKit 表格设置面板子工程（零依赖）
# ============================================================

include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = BarCraftPreference
# 偏好 bundle 必须安装在 PreferenceBundles；entry plist 单独放在 Preferences 目录
BarCraftPreference_INSTALL_PATH = /Library/PreferenceBundles
BarCraftPreference_FILES = BCPaneModel.m BCCardCell.m BCSliderCell.m BCCodeCell.m BCFooterView.m BCBaseListController.m BCRootListController.m BCSubListControllers.m
# 零依赖：不链接 CepheiPrefs / Cephei
BarCraftPreference_FRAMEWORKS = Foundation UIKit

# Preferences 私有框架必须显式链接。
#
# 为什么：PSListController / PSViewController / PSSpecifier 全部来自
# Preferences.framework。不链接它们时，这些符号只能靠 -undefined dynamic_lookup
# 在运行时动态查找，而 iOS 从 10 起禁用了 dylib 的 flat namespace 查找，
# 这些符号在运行期会被解析成 NULL。
#
# 后果（就是 v7/v8「点开面板必闪退」的真正原因）：
#   BCBaseListController 继承自 PSListController，superclass 指针为 NULL，
#   类继承链断裂 -> 系统的 -[PSListController controllerForSpecifier:] 里
#   [result init] / [result setRootController:] 全部找不到实现，
#   走 ObjC forwarding -> unrecognized selector -> abort()。
#
# 为什么不用 -framework Preferences：Preferences 属于 PrivateFrameworks，
# theos / Xcode 的 SDK 里只有它的 Headers、没有可用于链接的 .tbd，
# 直接 -framework 会报 "framework 'Preferences' not found"。
# 所以仓库里自带一个链接 stub（frameworks/Preferences.framework/Preferences.tbd），
# 由它生成对系统框架的 two-level 强绑定。
BarCraftPreference_LDFLAGS += $(CURDIR)/frameworks/Preferences.framework/Preferences.tbd
BarCraftPreference_CFLAGS = -fobjc-arc -Wno-unused-parameter -Wno-error

# 注意：这里绝对不能加 -undefined dynamic_lookup。
#
# 加了它，所有未定义符号都会被标成 weak-import，ObjC 类引用会落在
# __DATA,__objc_classrefs 里由 dyld 在加载时「尽力修复」；一旦修复不到，
# 指针被置为 NULL，superclass 就成了 NULL，继承链断裂。
#
# 正确的做法是把符号都解析干净：PS 三个类由上面的 .tbd 提供 strong binding
# （落到 __DATA_CONST,__objc_classrefs，地址固定，运行时必然解析成功），
# 其余系统类由 Foundation / UIKit / libobjc / libSystem 正常提供。
# 若还有缺失符号，链接器会直接报错列出符号名，不会静默降级成 NULL。

# 面板里显示的版本号直接取 ../control 的 Version，保证与 deb 包版本一致
BC_VERSION := $(shell sed -n 's/^Version: *//p' $(CURDIR)/../control | tr -d '\r\n')
ifeq ($(strip $(BC_VERSION)),)
BC_VERSION := 1.0.1
endif
BarCraftPreference_CFLAGS += -DBC_VERSION_STRING=@\"$(BC_VERSION)\"

include $(THEOS_MAKE_PATH)/bundle.mk

# 把设置入口与图标安装到 PreferenceLoader 可发现的位置
internal-stage::
	$(ECHO_NOTHING)mkdir -p $(THEOS_STAGING_DIR)/Library/PreferenceBundles/BarCraftPreference.bundle/icons$(ECHO_END)
	$(ECHO_NOTHING)mkdir -p $(THEOS_STAGING_DIR)/Library/PreferenceLoader/Preferences$(ECHO_END)
	$(ECHO_NOTHING)cp entry.plist $(THEOS_STAGING_DIR)/Library/PreferenceLoader/Preferences/BarCraft.plist$(ECHO_END)
	$(ECHO_NOTHING)cp Resources/bc_entry.png $(THEOS_STAGING_DIR)/Library/PreferenceLoader/Preferences/bc_entry.png$(ECHO_END)
	$(ECHO_NOTHING)cp Resources/bc_entry@2x.png $(THEOS_STAGING_DIR)/Library/PreferenceLoader/Preferences/bc_entry@2x.png$(ECHO_END)
	$(ECHO_NOTHING)cp Resources/bc_entry@3x.png $(THEOS_STAGING_DIR)/Library/PreferenceLoader/Preferences/bc_entry@3x.png$(ECHO_END)
