#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
按参考截图的行结构生成全部子页面 plist（真实控件，绑定偏好键）。
仅生成 UI 配置，不包含任何底层 Hook。
同时输出新增配置键清单到 scripts/new_keys.json，供 BCPreferences 注册。
"""
from pathlib import Path
import plistlib, json

ROOT = Path(__file__).resolve().parent.parent
RES = ROOT / "preference" / "Resources"
DOMAIN = "com.research.barcraft.prefs"
KEYS = {}  # key -> 'bool' | 'float' | 'int' | 'str'

# 已注册键从 BCPreferences.m 动态读取，避免重复声明
def _load_existing():
    import re
    m = (ROOT / "Sources" / "BCPreferences.m").read_text(encoding="utf-8")
    keys = set(re.findall(r'BC_REG_(?:BOOL|INT|FLOAT|OBJ)\((\w+),', m))
    keys.add("enabled")
    return keys

EXISTING = _load_existing()


def track(key, typ):
    KEYS[key] = typ


def sw(label, key, default=False, icon=None, sub=None, visible_when=None, visible_value=True):
    track(key, "bool")
    d = {"cell":"PSSwitchCell","label":label,"defaults":DOMAIN,"key":key,"default":default}
    if icon: d["icon"] = icon
    if sub: d["sub"] = sub
    # 原包 XLForm hidden predicate "$<parent> == 0" -> 父开关关闭时隐藏该行。
    # BarCraft 等价机制：bcVisibleWhenKey + bcVisibleWhenValue。
    if visible_when:
        d["bcVisibleWhenKey"] = visible_when
        d["bcVisibleWhenValue"] = visible_value
    return d


def txt(label, key, default="", numeric=False, sub=None, visible_when=None, visible_value=True):
    track(key, "float" if numeric else "str")
    d = {"cell":"PSEditTextCell","label":label,"defaults":DOMAIN,"key":key,"default":default}
    if numeric: d["keyboardType"] = "UIKeyboardTypeNumbersAndPunctuation"
    if sub: d["sub"] = sub
    if visible_when:
        d["bcVisibleWhenKey"] = visible_when
        d["bcVisibleWhenValue"] = visible_value
    return d


def sel(label, key, titles, values, default=0, visible_when=None, visible_value=True):
    track(key, "int")
    d = {"cell":"PSMultiValueSpecifier","label":label,"defaults":DOMAIN,"key":key,
         "default":default,"titles":titles,"values":values}
    if visible_when:
        d["bcVisibleWhenKey"] = visible_when
        d["bcVisibleWhenValue"] = visible_value
    return d


def grp(label=None, footer=None):
    d = {"cell":"PSGroupCell"}
    if label: d["label"] = label
    if footer: d["footerText"] = footer
    return d


def btn(label, action, visible_when=None, visible_value=True):
    d = {"cell":"PSButtonCell","label":label,"action":action}
    if visible_when:
        d["bcVisibleWhenKey"] = visible_when
        d["bcVisibleWhenValue"] = visible_value
    return d


def page(title, rows):
    return {"title":title,"items":rows}

PAGES = {}

# ---------------- 时间 ----------------
PAGES["Time"] = page("时间设置", [
 grp("时间样式"),
 sw("自定时间样式","timeCustomStyle",True,icon="bc_time.png",sub="支持显示星期,日期,农历等信息"),
 sw("每秒刷新一次","timeRefreshEverySecond",False,sub="时间代码里加入 HH:mm:ss 可以显示秒钟",visible_when="timeCustomStyle"),
 sw("锁屏显示时间","timeLockScreenShow",False,sub="在锁屏界面将运营商名字替换为时间",visible_when="timeCustomStyle"),
 sel("铃铛图标位置","timeBellPosition",["不使用","左","右"],[0,1,2],visible_when="timeCustomStyle"),
 sw("活动视图时间","timeActivityView",False,sub="在导航/热点/通话时左上角显示自定义时间",visible_when="timeCustomStyle"),
 sw("水平自动适应","timeAutoFit",False,sub="模块水平位置和宽度由系统控制",visible_when="timeCustomStyle"),
 sw("显示系统图标","timeShowSystemIcons",False,sub="在时间后面显示定位,勿扰模式等图标",visible_when="timeCustomStyle"),
 grp("设置模块的位置 / 宽度 / 高度 / 字体等信息"),
 txt("距左","timeXOffset",0,numeric=True, visible_when="timeCustomStyle"),
 txt("距上","timeYOffset",0,numeric=True, visible_when="timeCustomStyle"),
 txt("宽度","timeWidth",80,numeric=True, visible_when="timeCustomStyle"),
 txt("高度","timeHeight",40,numeric=True, visible_when="timeCustomStyle"),
 txt("模块圆角半径","timeCornerRadius",0,numeric=True, visible_when="timeCustomStyle"),
 txt("模块背景透明度","timeBGAlpha",0,numeric=True, visible_when="timeCustomStyle"),
 txt("文字行间距","timeLineSpacing",6,numeric=True, visible_when="timeCustomStyle"),
 sel("文字对齐方式","timeTextAlignment",["左对齐","居中对齐","右对齐"],[0,1,2],1, visible_when="timeCustomStyle"),
 txt("模块背景色","timeModuleBGColor","#CDCDCD", visible_when="timeCustomStyle"),
 sw("自定语言地区","timeCustomLocale",False, visible_when="timeCustomStyle"),
 sw("自定星期显示","timeCustomWeekday",False, visible_when="timeCustomStyle"),
 sel("农历显示类型","timeLunarType",["默认","农历","不显示"],[0,1,2], visible_when="timeCustomStyle"),
 sel("字体显示样式","timeFontStyle",["系统默认","粗体","细体"],[0,1,2], visible_when="timeCustomStyle"),
 sw("时间英文文言","timeEnglishText",False,sub="以英文风格显示时间文案", visible_when="timeCustomStyle"),
 sw("日历英文文言","timeCalendarEnglish",False,sub="公历 09/16 与农历 08/06 Sep.16 / 等于 + Spring Festival", visible_when="timeCustomStyle"),
 sel("时间格式预设","timeFormatPreset",
     ["无预设"]+[f"格式{i}" for i in range(1,17)],[0]+list(range(1,17)), visible_when="timeCustomStyle"),
 sw("自定格式开关","timeCustomFormatSwitch",False,sub="开启后使用下方时间代码", visible_when="timeCustomStyle"),
 sw("时间独立模块","timeIndependentModule",False,sub="增加随时间的位置而变化，将相当于时间的开并且显示在这个时间的右侧", visible_when="timeCustomStyle"),
 sw("模块跟随灵动岛","timeFollowDynamicIsland",False,sub="增加随时间的位置而变化，将相当于时间的开并且显示在这个时间的右侧", visible_when="timeCustomStyle"),
 txt("前缀标识","timePrefixMark","",sub="显示在时间前面，例如 [Time]", visible_when="timeCustomStyle"),
 txt("网速符号","timeNetSpeedSymbol","12",numeric=True,sub="驳接在时间右边 11-13；建议不要低于 10", visible_when="timeCustomStyle"),
 sw("仅在桌面显示","timeDesktopOnly",False,sub="开启后只在主屏幕显示，进入 App 后自动隐藏", visible_when="timeCustomStyle"),
 sel("横屏显示模式","timeLandscapeMode",["不使用","随设备旋转"],[0,1], visible_when="timeCustomStyle"),
 sel("旋转角度","timeLandscapeAngle",["自动","0°","90°","180°","270°"],[0,1,2,3,4], visible_when="timeCustomStyle"),
 txt("时间代码","timeCode","({text=HH:mm,size=14,weight=7})", visible_when="timeCustomStyle"),
 grp("管理"),
 btn("时间样式管理","manageTimeStyles", visible_when="timeCustomStyle"),
 btn("重置本页设置","resetTime", visible_when="timeCustomStyle"),
])

# ---------------- 天气 ----------------
PAGES["Weather"] = page("天气显示设置", [
 grp("天气信息"),
 sw("天气信息显示","weatherEnabled",True,icon="bc_weather.png"),
 txt("天气刷新频率","weatherRefreshInterval","15",numeric=True,sub="单位：分钟"),
 grp("模块控制"),
 sw("隐藏这个模块","weatherHidden",False),
 txt("天气图标文件","weatherIconFile",""),
 sw("颜色自动适应","weatherAutoColor",True,sub="图标颜色自动跟随系统改变"),
 sw("显示区县信息","weatherShowDistrict",False),
 sw("天气图标大小","weatherIconSize",False),
 grp("自定模块设置（位置/宽度/高度/字体）"),
 txt("距左","weatherXOffset",0,numeric=True),
 txt("距上","weatherYOffset",31,numeric=True),
 txt("宽度","weatherWidth",0,numeric=True),
 txt("高度","weatherHeight",15,numeric=True),
 txt("模块圆角半径","weatherCornerRadius",0,numeric=True),
 txt("模块背景透明度","weatherBGAlpha",0,numeric=True),
 txt("文字行间距","weatherLineSpacing",-1,numeric=True),
 sel("文字对齐方式","weatherTextAlignment",["左对齐","居中对齐","右对齐"],[0,1,2],1),
 txt("模块背景色","weatherModuleBGColor","#CDCDCD"),
 txt("天气代码","weatherCode","(text=tq_icon,color=0/#9CD964)"),
 grp("管理"),
 btn("天气样式管理","manageWeatherStyles"),
 btn("查看帮助文档","weatherHelp"),
 btn("重置本页设置","resetWeather"),
])

# ---------------- 电池 ----------------
PAGES["Battery"] = page("电池相关设置", [
 grp("电池显示"),
 sw("自定电池显示","batteryCustomShow",True,icon="bc_battery.png"),
 sw("控制中心原生","batteryControlCenterNative",False,sub="在控制中心显示原生电池"),
 sw("禁用百分符号","batteryDisablePercentSymbol",False),
 sw("显示百分符号","batteryShowPercentSymbol",False),
 txt("电池整体大小","batteryOverallSize","1.0",numeric=True),
 txt("电池图标位移","batteryIconOffset","0",numeric=True),
 sw("控制中心设置","batteryControlCenter",False,sub="仅影响控制中心一只电池"),
 grp("颜色与文字"),
 txt("电池边框颜色","batteryBorderColor","#0,#0,#0,#0"),
 txt("电池填充颜色","batteryFillColor","#0,#0,#0,#0"),
 txt("电池字体颜色","batteryFontColor","#0,#0,#0,#0"),
 txt("文字前缀","batteryTextPrefix","#0,#0,#0,#0"),
 txt("文字后缀","batteryTextSuffix","#0,#0,#0,#0"),
 txt("电池百分比字体大小","batteryPercentFontSize","8",numeric=True),
 sel("百分符号粗细","batterySymbolWeight",["默认","Bold","Thin"],[0,1,2],1),
 sel("充电符号显示","batteryChargingSymbol",["原生图标","自定义","不显示"],[0,1,2]),
 sel("自定电池模式","batteryMode",["电池 数字 %","仅数字","仅图标"],[0,1,2]),
 grp("高级"),
 sw("显示电池灯头","batteryHead",True,sub="iOS16电池样式，默认开启"),
 sw("隐藏电池填充部分","batteryHideFill",False),
 sw("电池圆角半径","batteryCornerEnable",False),
 txt("电池圆角半径值","batteryCornerRadius","0",numeric=True),
 sw("使用胶果效果","batteryGelEffect",False),
 sw("电池详情显示","batteryDetail",False),
 grp("管理"),
 btn("重置本页设置","resetBattery"),
])

# ---------------- 网速 ----------------
PAGES["Extras"] = page("网速显示设置", [
 grp("网速显示"),
 sw("开启网速显示","netSpeedEnabled",True,icon="bc_speed.png"),
 sw("隐藏这个模块","netSpeedHidden",False,sub="开启/关闭网速显示"),
 sw("显示上载速率","netSpeedShowUpload",False),
 sw("仅显示下载速率","netSpeedOnlyDownload",False,sub="仅统计下载速率,不统计上传速率"),
 txt("自定速率前缀","netSpeedPrefix","#0,#0",sub="格式为 WiFi时,流量时"),
 sel("显示位置","netSpeedPosition",["显示在状态栏里","显示在全局最顶层"],[0,1]),
 txt("自定显示风格","netSpeedStyle","0K 1K 1.0M"),
 sw("无速率时隐藏","netSpeedHideWhenZero",False),
 sw("网速字体加粗","netSpeedBold",True),
 grp("自定模块设置（位置/宽度/高度/字体）"),
 txt("距左","netSpeedXOffset",83,numeric=True),
 txt("距上","netSpeedYOffset",0,numeric=True),
 txt("宽度","netSpeedWidth",63,numeric=True),
 txt("高度","netSpeedHeight",15,numeric=True),
 txt("模块圆角半径","netSpeedCornerRadius",6,numeric=True),
 txt("模块背景透明度","netSpeedBGAlpha",0,numeric=True),
 txt("字体大小","netSpeedFontSize",12,numeric=True),
 sel("文字对齐方式","netSpeedTextAlignment",["左对齐","居中对齐","右对齐"],[0,1,2],1),
 txt("模块背景色","netSpeedModuleBGColor","#CDCDCD"),
 txt("自定文字颜色","netSpeedColor","",sub="留空自适应颜色"),
 txt("文字描边颜色","netSpeedStrokeColor","",sub="留空不使用颜色描边"),
 txt("文字描边宽度","netSpeedStrokeWidth","1.5",numeric=True),
 grp("自定义标签"),
 sw("启用自定义标签","customLabelEnabled",False),
 txt("标签文字","customLabelText",""),
 txt("标签颜色","customLabelColor",""),
 txt("标签字体大小","customLabelFontSize","11",numeric=True),
 txt("标签 X 偏移","customLabelXOffset","0",numeric=True),
 txt("标签 Y 偏移","customLabelYOffset","0",numeric=True),
 grp("管理"),
 btn("重置本页设置","resetSpeed"),
])

# ---------------- 系统状态 ----------------
PAGES["SystemStatus"] = page("系统图标.运营商.蜂窝.WIFI显示设置", [
 grp("系统图标显示"),
 sw("启用系统图标显示","systemIconsEnabled",True,icon="bc_signal.png"),
 sw("隐藏这个模块","systemIconsHidden",False),
 txt("自定运营商文字","carrierText",""),
 grp("蜂窝与运营商"),
 sw("隐藏蜂窝信号","signalHidden",False),
 sw("隐藏 WiFi 图标","wifiHidden",False),
 sw("隐藏运营商","carrierHidden",False),
 sw("显示 WiFi 名称","wifiNameEnabled",False),
 sel("信号样式","signalStyle",["系统默认","圆点","条形","数字"],[0,1,2,3]),
 txt("信号附属文字","signalSuffixText",""),
 txt("信号颜色","signalColor",""),
 txt("运营商颜色","carrierColor",""),
 txt("WiFi 颜色","wifiColor",""),
 txt("WiFi X 偏移","wifiXOffset","0",numeric=True),
 txt("WiFi Y 偏移","wifiYOffset","0",numeric=True),
 grp("独立图标开关"),
 sw("隐藏定位图标","hideLocation",False),
 sw("隐藏闹钟图标","hideAlarm",False),
 sw("隐藏蓝牙图标","hideBluetooth",False),
 sw("隐藏 VPN 图标","hideVPN",False),
 sw("隐藏专注模式图标","hideFocus",False),
 sw("隐藏耳机图标","hideHeadphones",False),
 sw("隐藏个人热点图标","hideHotspot",False),
 sw("隐藏飞行模式图标","hideAirplane",False),
 sw("隐藏屏幕旋转图标","hideRotation",False),
 sw("隐藏 AirPlay 图标","hideAirPlay",False),
 sw("隐藏 CarPlay 图标","hideCarPlay",False),
 sw("隐藏 TTY 图标","hideTTY",False),
 sw("隐藏电池百分比","hideBatteryPercent",False),
 sw("隐藏数据网络标识","hideDataNetwork",False),
 grp("管理"),
 btn("重置本页设置","resetSystemStatus"),
])

# ---------------- 图标显示 ----------------
PAGES["AppIcons"] = page("图标显示设置", [
 grp("应用图标显示"),
 sw("应用图标显示","appIconEnabled",True,icon="bc_icons.png"),
 sw("隐藏这个模块","appIconHidden",False),
 txt("自定显示应用","appIconCustomApps","0 条"),
 sw("自动隐藏图标","appIconAutoHide",False,sub="如果没有新消息则隐藏图标"),
 sw("点击打开应用","appIconTapToOpen",False),
 sw("纵向排列图标","appIconVertical",False),
 txt("调整图标间距","appIconSpacing","5",numeric=True),
 sel("显示未读条数","appIconBadgeCount",["使用角标","不使用","数字"],[0,1,2]),
 sel("角标显示位置","appIconBadgePosition",["右上","左上","右下","左下"],[0,1,2,3]),
 txt("自定角标大小","appIconBadgeSize","35",numeric=True),
 txt("自定图标大小","appIconSize","16",numeric=True),
 grp("自定模块设置"),
 txt("距左","appIconXOffset","0",numeric=True),
 txt("距上","appIconYOffset","30",numeric=True),
 txt("宽度","appIconWidth","0",numeric=True),
 txt("高度","appIconHeight","24",numeric=True),
 txt("模块圆角半径","appIconCornerRadius","0",numeric=True),
 txt("模块透明程度","appIconAlpha","0",numeric=True),
 sel("文字对齐方式","appIconTextAlignment",["左对齐","居中对齐","右对齐"],[0,1,2],1),
 txt("模块背景色","appIconModuleBGColor","#CDCDCD"),
 grp("管理"),
 btn("重置本页设置","resetAppIcons"),
])

# ---------------- 临退模式 ----------------
PAGES["Escape"] = page("临退模式设置", [
 grp("临退模式"),
 sw("临退模式设置","escapeEnabled",True,icon="bc_escape.png",sub="开启或关闭临退模式"),
 txt("选择应用列表","escapeAppList","0 条"),
 sw("临退状态提示","escapeStatusNotice",False,sub="提示用户当前App已处于临退状态"),
 sw("使用增强模式","escapeEnhanced",False,sub="增强隐藏,避免注入失败"),
 grp("说明"),
 grp(footer="面板控件已按截图对齐；注入隔离逻辑尚未实现，修改以上选项不会实际影响注入行为。"),
])

# ---------------- 常用手势 ----------------
PAGES["Gesture"] = page("常用手势设置", [
 grp("点击与滑动"),
 sel("单击屏幕右上","gestureSingleTopRight",["不使用","刷新状态栏","显示电池详情"],[0,1,2]),
 sel("双击屏幕右上","gestureDoubleTopRight",["不使用","刷新状态栏","显示电池详情"],[0,1,2]),
 sel("长按屏幕右上","gestureLongTopRight",["不使用","刷新状态栏","显示电池详情"],[0,1,2]),
 sel("状态栏向左滑","gestureStatusLeft",["不使用","切换深度模式","显示天气"],[0,1,2]),
 sel("状态栏向右滑","gestureStatusRight",["不使用","切换深度模式","显示天气"],[0,1,2]),
 sw("更改触摸区域","gestureChangeTouchArea",False),
 grp("按键"),
 sel("长按锁屏按键","gestureLongLock",["不使用","手电筒","相机"],[0,1,2]),
 sel("双击锁屏按键","gestureDoubleLock",["不使用","手电筒","相机"],[0,1,2]),
 sel("长按音量加键","gestureLongVolumeUp",["不使用","显示电池详情","显示天气"],[0,1,2]),
 sel("长按音量减键","gestureLongVolumeDown",["不使用","显示电池详情","显示天气"],[0,1,2]),
 grp("主屏幕"),
 sel("在主屏幕长按","gestureHomeLong",["不使用","刷新","显示电池详情"],[0,1,2]),
 sel("在主屏幕下滑","gestureHomeDown",["不使用","通知中心","显示天气"],[0,1,2]),
 sel("在主屏幕上滑","gestureHomeUp",["不使用","控制中心","显示电池"],[0,1,2]),
 sel("左下角向上滑","gestureBottomLeftUp",["不使用","返面","多任务"],[0,1,2]),
 sel("右下角向上滑","gestureBottomRightUp",["不使用","返回","多任务"],[0,1,2]),
 txt("自定触摸宽度","gestureTouchWidth","15",numeric=True),
 sw("禁用这组手势","gestureDisableGroup",False),
 grp("电池详情"),
 sw("电池详情上滑","gestureBatteryDetailUp",False),
 sw("显示天气信息","gestureShowWeather",True),
 txt("天气图标文件","gestureWeatherIcon",""),
 txt("每行指令个数","gestureCommandsPerRow","2",numeric=True),
 txt("最多显示行数","gestureMaxRows","6",numeric=True),
 grp("管理"),
 btn("重置本页设置","resetGesture"),
])

# ---------------- 实用功能 ----------------
PAGES["Utility"] = page("实用功能设置", [
 grp("系统行为"),
 sel("锁定屏幕模式","utilityLockScreenMode",["不使用","轻触锁定","双击锁定"],[0,1,2]),
 sw("低电量提示","utilityLowBatteryNotice",False),
 sw("禁用相机快门声","utilityDisableShutter",False),
 sw("启用手电筒","utilityFlashlight",False),
 sw("静音模式提示","utilitySilentNotice",False),
 sw("勿扰模式提示","utilityDNDNotice",False),
 sw("锁紧屏幕","utilityLockScreen",False),
 sw("双击电源键","utilityDoublePower",False),
 sw("相机水印","utilityCameraWatermark",False),
 sw("隐藏刘海","utilityHideNotch",False),
 sw("通话录音提示","utilityCallRecordNotice",False),
 sw("禁用低电量提示","utilityDisableLowBattery",False),
 sw("隐藏系统更新提醒","utilityHideUpdateNotice",False),
 grp("说明"),
 grp(footer="面板控件已按截图对齐；系统行为开关的底层实现未包含，修改不会实际生效。"),
 grp("管理"),
 btn("重置本页设置","resetUtility"),
])

# ---------------- 悬浮时间窗（对齐演示视频） ----------------
PAGES["Floating"] = page("悬浮时间窗设置", [
 grp("悬浮窗显示"),
 sw("悬浮窗显示","floatEnabled",False,icon="bc_float.png",sub="在屏幕上显示可拖动的悬浮时间胶囊"),
 grp("悬浮窗样式"),
 txt("悬浮窗宽度","floatWidth",63,numeric=True),
 txt("悬浮窗高度","floatHeight",13,numeric=True),
 txt("悬浮窗圆角","floatCornerRadius",6,numeric=True),
 txt("悬浮字体大小","floatFontSize",10,numeric=True),
 txt("悬浮字体颜色","floatFontColor","",sub="留空自适应颜色"),
 grp("布局位置"),
 txt("整体高度","floatOverallHeight",0,numeric=True),
 txt("整体宽度","floatOverallWidth",0,numeric=True),
 txt("左右位置","floatLeftRightPos",8,numeric=True),
 txt("布局圆角","floatLayoutCornerRadius",0,numeric=True),
 txt("水平直距","floatHorizontalGap",12,numeric=True),
 txt("垂直边距","floatVerticalGap",60,numeric=True),
 btn("恢复默认位置","resetFloatPosition"),
 grp("动态效果"),
 sel("悬浮窗效果","floatEffect",
     ["基础","水滴","幽灵","爱心","霓虹","星河","脉冲","心跳","波浪","极光","流彩","清凉"],
     list(range(12))),
 txt("极光流速","floatAuroraSpeed",50,numeric=True,sub="1 ~ 100"),
 grp("关闭手势"),
 sw("双击关闭悬浮窗","floatDoubleTapClose",True,sub="双击悬浮窗上的任意位置，即可选择关闭悬浮窗或进入主设置"),
 sw("三击关闭悬浮窗","floatTripleTapClose",False),
 sw("四击关闭悬浮时间窗","floatQuadrupleTapClose",False),
 grp("说明"),
 grp(footer="面板控件已对齐演示视频；悬浮窗渲染、拖动与手势的底层实现未包含，修改不会实际生效。"),
])

# ---------------- 全局 / 深浅色（沿用已有键，保持控件对齐） ----------------
PAGES["Global"] = page("全局布局设置", [
 grp("整体"),
 sw("一键隐藏状态栏","statusBarHidden",False,icon="bc_global.png"),
 txt("状态栏高度增减","statusBarHeight","0",numeric=True),
 txt("整体 X 偏移","globalXOffset","0",numeric=True),
 txt("整体 Y 偏移","globalYOffset","0",numeric=True),
 txt("图标间距调整","itemSpacing","0",numeric=True),
 grp("背景"),
 sw("启用自定义背景色","statusBarBGEnabled",False),
 txt("背景颜色","statusBarBGColor","#000000"),
 txt("透明度 0~1","statusBarBGAlpha","0",numeric=True),
 grp("排序"),
 txt("图标自定义排序","itemOrder","time,signal,carrier,wifi,battery"),
])

PAGES["Appearance"] = page("深浅色独立样式", [
 grp("模式"),
 sw("深浅色使用独立样式","useSeparateAppearance",False,icon="bc_appearance.png"),
 grp("深色模式专用颜色"),
 txt("时间深色","darkTimeColor",""),
 txt("运营商深色","darkCarrierColor",""),
 txt("信号深色","darkSignalColor",""),
 txt("WiFi 深色","darkWiFiColor",""),
 txt("电池深色","darkBatteryColor",""),
 txt("网速深色","darkNetSpeedColor",""),
 txt("标签深色","darkLabelColor",""),
 txt("背景深色","darkBGColor","#FFFFFF"),
])


def main():
    for name, obj in PAGES.items():
        with open(RES / f"BC{name}.plist", "wb") as f:
            plistlib.dump(obj, f)
        print("written", "BC" + name + ".plist", len(obj["items"]), "rows")

    new_keys = {k:v for k,v in KEYS.items() if k not in EXISTING}
    (ROOT / "scripts" / "new_keys.json").write_text(
        json.dumps(new_keys, ensure_ascii=False, indent=2, sort_keys=True), encoding="utf-8")
    print("new keys:", len(new_keys), "existing reused:", len(KEYS) - len(new_keys))


if __name__ == "__main__":
    main()
