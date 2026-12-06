# BarCraft — iOS 状态栏定制 Tweak（原创实现）

> 原创工程，**不是**任何商业插件的复刻或破解版。界面、图标、代码结构均为本项目独立设计。
> 用途仅限你有权分析的设备上的安全研究与学习。

## 1. 项目定位

| 项目 | 说明 |
|---|---|
| 目标系统 | iOS 15.0 ~ iOS 17.x（重点适配 iOS 16） |
| 注入目标 | SpringBoard（全局状态栏） |
| 注入引擎 | ElleKit（兼容 mobilesubstrate 依赖） |
| 架构 | RootHide（`THEOS_PACKAGE_SCHEME=roothide`），同时支持普通 rootless |
| 设置面板 | Cephei `HBRootListController` / `HBListController`（PSListController 子类） |
| 配置存储 | `com.research.barcraft.prefs` plist，Cephei HBPreferences 跨进程同步 |
| 激活策略 | **不存在**：无需任何授权或校验，无弹窗、无远程请求 |

## 2. 目录结构

```
BarCraft/
├── Makefile                  # 主构建脚本（默认 roothide）
├── control                   # deb 元数据与依赖
├── Tweak.x                   # 核心 SpringBoard Hook（含 iOS 15~17 差异注释）
├── Sources/
│   ├── BCPreferences.h/.m    # HBPreferences 配置层 + 深色取色工具 + 偏好回写
│   ├── BCNetworkSpeedMonitor.h/.m  # getifaddrs 实时网速采样
│   ├── BCStatusBarExtraView.h/.m   # 网速/自定义标签/天气叠加层
│   ├── BCWeatherManager.h/.m       # Open-Meteo 免密钥天气 + 可选定位
│   └── BCSpringBoardOverlay.h/.m   # 隐藏刘海/APP图标/状态栏手势/临时提示
├── preference/
│   ├── Makefile              # 偏好包子工程
│   ├── BCRootListController.h/.m
│   ├── BCSubListControllers.h/.m
│   ├── entry.plist           # PreferenceLoader 入口
│   └── Resources/            # 各子页面 plist + PNG 图标
├── Resources/icons/          # 原创 SVG 图标源文件
└── scripts/generate_icons.py # 图标再生成脚本
```

## 3. 功能清单

| 模块 | 已实现项 |
|---|---|
| 时间 | 隐藏时间、自定义文本、NSDateFormatter 格式、字体大小/颜色、XY 偏移、附加日期、自定义 AM/PM |
| 蜂窝信号 | 隐藏信号、圆点/条形/数字三种样式、信号颜色、附属文字、隐藏运营商、自定义运营商文字、运营商颜色 |
| Wi-Fi | 隐藏图标、圆点/条形图标替换、显示 SSID、颜色、XY 偏移 |
| 电池 | 隐藏电池、自定义电池文本、电量样式、颜色、替换电池图标、充电标识文字 |
| 独立图标 | 定位、闹钟、蓝牙、VPN、专注、耳机、个人热点、飞行、旋转、AirPlay、CarPlay、TTY、电池百分比、数据网络 |
| 全局布局 | 状态栏高度、整体 XY 偏移、一键隐藏、背景色/透明度、图标间距、类关键字排序 |
| 附加功能 | 实时上行+下行网速（0.5~5 秒采样）、自定义状态栏标签 |
| 深浅色 | 独立开关，深色模式可单独配置时间/运营商/WiFi/电池/信号/网速/标签/背景颜色 |
| 实用功能 | 隐藏刘海（顶部黑色覆盖块）、低电量提示（≤20% 附加"低电量"文字） |
| 图标显示 | 状态栏 APP 图标行（自定 bundle id 列表、大小/间距/横竖排/背景/圆角、点击打开应用） |
| 常用手势 | 屏幕右上角单击/双击/长按、状态栏左右滑（刷新状态栏/显示电池详情/切换深浅色配色/显示天气） |
| 天气显示 | Open-Meteo 免密钥接口，位置支持"纬度,经度"或自动定位，刷新频率可配，可显示区县名 |

### 3.1 面板控件与 Hook 的对应关系

全部子页面的每一行都按截图改成了**真实控件**：`PSSwitchCell`（开关）、`PSEditTextCell`（输入框/数值）、`PSMultiValueSpecifier`（选择器）、`PSButtonCell`（按钮）。每个控件都绑定偏好键，修改会持久化到 `com.research.barcraft.prefs` plist。

**已消费键（修改即生效，无需重启 SpringBoard，保存后面板自动刷新）**：第 3 节表格全部项目；实用功能页的隐藏刘海、低电量提示；图标显示页全部；手势页的右上角单击/双击/长按与状态栏左右滑、更改触摸区域、禁用这组手势；天气页全部。

**未消费键（面板可改可存，暂无 Hook）**：时间/电池/网速页中部分扩展样式键、手势页的按键组（锁屏键/音量键）与主屏幕/底部角落手势、临退模式页、实用功能页的相机水印/快门声/双击电源键/系统更新提醒等（依赖相机、电话等其他进程的额外 Hook）。

生成方式：`python3 scripts/build_preference_plists.py` 会从脚本定义重新生成全部 plist，并把新增键写入 `scripts/new_keys.json`；`BCPreferences.h/.m` 已注册全部 213 个键。

预览文件 `preview/settings_preview.html` 展示了完整面板效果（浅色主题，9 个分类全部可点击切换）。

## 4. 编译与打包（在 macOS 上执行）

本环境为 Windows，**无法在此编译、签名或真机验证**。以下步骤需在你的 Mac 上完成。

### 4.1 环境准备

```bash
# 1) 安装官方 Theos（普通 rootless 用）
bash -c "$(curl -fsSL https://raw.githubusercontent.com/theos/theos/master/bin/install-theos)"

# 2) RootHide 构建必须安装 roothide/theos（会替换/并存于 ~/theos）
bash -c "$(curl -fsSL https://raw.githubusercontent.com/roothide/theos/master/bin/install-theos)"

# 3) 配置环境变量（写入 ~/.zshrc 或 ~/.bash_profile）
export THEOS=$HOME/theos
export PATH=$THEOS/bin:$PATH
```

需要 Xcode 命令行工具与对应的 iOS SDK（工程最低部署版本为 15.0）。

### 4.2 构建命令

```bash
cd BarCraft

# RootHide 包（默认）
make clean
make package

# 普通 rootless 包（如 Dopamine 用户）
make clean
make THEOS_PACKAGE_SCHEME=rootless package

# 产物位于 packages/
ls packages/
```

切换 scheme 前务必 `make clean`，避免目标文件复用导致架构混用。

一键脚本：
```bash
bash scripts/build_local.sh            # RootHide
bash scripts/build_local.sh rootless   # 普通 rootless
```

### 4.2.1 云端编译（无 Mac 时）

工程自带 GitHub Actions 工作流 `.github/workflows/build.yml`，可在云端编译出 deb：

1. 把 `BarCraft` 目录作为仓库的一个子目录（保持 `BarCraft/Makefile` 这样的路径）推送到 GitHub 仓库的 `main` 或 `master` 分支。
2. 进入仓库的 **Actions** 页，等待 `Build BarCraft.deb` 工作流跑完（也可在页面点 **Run workflow** 手动触发）。
3. 工作流会并行产出两个 artifact：
   - `BarCraft-roothide`：RootHide 架构（对应 TrollStore + RootHide Bootstrap）
   - `BarCraft-rootless`：普通 rootless（对应 Dopamine + ElleKit）
4. 下载 artifact（zip），解压得到 `com.research.barcraft_1.0.0_iphoneos-arm64.deb`，拷到设备安装。

> 注意：GitHub Actions 的 macOS runner 免费额度有限；私有仓库超出额度后需自备 runner 或改用本地 Mac 编译。

### 4.3 依赖说明（control）

```
Depends: mobilesubstrate (>= 0.9.5000), ws.hbang.common (>= 1.16), preferenceloader
```

- `mobilesubstrate`：由 ElleKit 提供兼容实现
- `ws.hbang.common`：Cephei / CepheiPrefs
- `preferenceloader`：设置面板入口

## 5. 安装步骤

### 5.1 RootHide（推荐）

1. 用 **TrollStore** 安装 RootHide Bootstrap（RootHide 官方 IPA）。
2. 打开 RootHide 内的 Sileo / Zebra，添加你的本地 deb 或直接用Filza安装 `packages/com.research.barcraft_1.0.0_iphoneos-arm64.deb`。
3. 安装后在设置中找到 **BarCraft**，开启总开关。
4. 点击「重启 SpringBoard 应用更改」。

> 注意：**TrollStore 本身不能向 SpringBoard 注入 tweak dylib**。TrollStore 在这里的作用只是安装 RootHide Bootstrap，真正的注入由 RootHide + ElleKit 完成。

### 5.2 普通 rootless（Dopamine + ElleKit）

1. 设备已完成 Dopamine rootless 越狱，并安装 ElleKit。
2. 通过 Sileo / Zebra 安装 `make THEOS_PACKAGE_SCHEME=rootless package` 产出的 deb。
3. 重启 SpringBoard，进入设置配置。

### 5.3 TrollStore 单独使用

不支持。TrollStore 无 SpringBoard 注入能力，本工程必须通过 RootHide 或 rootless 越狱 + ElleKit 运行。

## 6. 图标资源说明

- 所有图标均为本项目**原创几何图形**，源文件在 `Resources/icons/*.svg`，由 `scripts/generate_icons.py` 生成。
- 输出 PNG 位于 `preference/Resources/bc_*.png`，尺寸 60×60，圆角底色 + 白色线性符号，适配设置面板行图标。
- 重新生成：`python3 scripts/generate_icons.py`（需要 Pillow）。
- `bc_entry.png` 会被复制到 `/Library/PreferenceLoader/Preferences/`，作为设置根入口图标。

## 7. 底层 Hook 与版本差异

| iOS 版本 | 状态栏实现特点 | 本工程处理 |
|---|---|---|
| iOS 15.x | 部分仍使用 `UIStatusBarXxxItemView` | 通过 KVC 多候选键查找视图 |
| iOS 16.0~16.3 | `_UIStatusBarItem` 体系，`-applyUpdate:toDisplayItem:` 写入显示项 | 在 `%orig` 后改写最终视图 |
| iOS 16.4~16.7 | 灵动岛机型时间视图改为 `-pillTimeView` | `pillTimeView`/`timeView`/`shortTimeView` 依次尝试 |
| iOS 17.x | 沿用 `_UIStatusBarItem`，部分 ivar 名微调 | 类名关键字匹配 + KVC 多候选键 |

Hook 点：`_UIStatusBarTimeItem`、`_UIStatusBarSignalStrengthItem`、`_UIStatusBarServiceItem`、`_UIStatusBarWifiItem`、`_UIStatusBarBatteryItem`、`_UIStatusBarForegroundView`。

非 Hook 辅助模块：`BCSpringBoardOverlay`（SpringBoard 主窗口覆盖层：刘海遮挡/APP 图标行/手势区/临时提示）、`BCWeatherManager`（定位 + Open-Meteo 拉取，通知驱动状态栏天气标签）。

## 8. 已知限制（诚实说明）

- 本工程**未在本机编译或真机运行**（当前环境 Windows，无 macOS/Xcode/越狱设备）。请在你的设备上验证；不同 iOS 小版本私有 ivar 名可能不同。
- Wi-Fi 名称依赖 `CNCopyCurrentNetworkInfo`，iOS 14+ 需要定位授权；SpringBoard 无授权时回退显示 `WiFi`。
- 天气数据来自 Open-Meteo 公开接口（HTTPS）。`weatherCode` 留空时会尝试 CLLocationManager 定位，首次可能触发系统定位授权弹窗；授权被拒则保持静默不重试。
- 状态栏 APP 图标通过 `UIImage` 私有方法与 `LSApplicationProxy` 两条路径获取，个别系统应用可能取不到图标（自动跳过）；「点击打开应用」依赖 `LSApplicationWorkspace`。
- 状态栏手势区为透明覆盖视图（`cancelsTouchesInView = NO`，不吞系统手势），但状态栏左右滑可能与系统下拉通知中心手势重叠，如遇冲突请把对应动作设为"不使用"。
- 隐藏刘海采用黑色覆盖块方案，宽度按状态栏高度自适应估算，个别机型上覆盖范围可能偏大/偏小。
- 手势动作中的「显示电池详情」读取 UIDevice 公开 API；部分场景 SpringBoard 电池监控未开启时百分比可能显示 0%。
- 状态栏高度调整通过修改前景视图 bounds 实现，部分系统布局场景可能覆盖该值，建议小幅度调整。
- 实时网速读取的是系统网络接口累计字节数，仅反映整机流量，不区分具体 App。
- SpringBoard 内 Hook 出错可能导致注销循环（黑屏/白苹果前的 respring 循环）；如遇此情况，请进入安全模式禁用本插件或卸载 deb。

## 9. 合规

本工程不含任何授权、校验或远程请求逻辑，安装后所有功能直接可用。请仅在**你有权分析的设备和应用**上用于安全研究与学习，遵守当地法律法规与平台条款。
