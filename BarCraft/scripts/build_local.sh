#!/bin/bash
# ============================================================
# BarCraft 本地一键编译脚本（在 macOS 上运行）
# 用法：
#   cd BarCraft
#   bash scripts/build_local.sh              # 默认 RootHide
#   bash scripts/build_local.sh rootless     # 普通 rootless
# 产物：packages/*.deb
# ============================================================
set -e

SCHEME="${1:-roothide}"

echo "==> 检查 Theos"
if [ -z "$THEOS" ]; then
  if [ -d "$HOME/theos" ]; then
    export THEOS="$HOME/theos"
  else
    echo "未找到 Theos。请先安装："
    if [ "$SCHEME" = "roothide" ]; then
      echo '  bash -c "$(curl -fsSL https://raw.githubusercontent.com/roothide/theos/master/bin/install-theos)"'
    else
      echo '  bash -c "$(curl -fsSL https://raw.githubusercontent.com/theos/theos/master/bin/install-theos)"'
    fi
    exit 1
  fi
fi
export PATH="$THEOS/bin:$PATH"
echo "    THEOS=$THEOS"

echo "==> 检查 Xcode"
if ! command -v xcrun >/dev/null 2>&1; then
  echo "未找到 Xcode 命令行工具，请先安装 Xcode 并执行 xcode-select --install"
  exit 1
fi
echo "    SDK: $(xcrun --sdk iphoneos --show-sdk-version 2>/dev/null || echo unknown)"

cd "$(dirname "$0")/.."

echo "==> 清理旧产物"
make clean

echo "==> 构建 scheme=$SCHEME"
if [ "$SCHEME" = "roothide" ]; then
  make THEOS_PACKAGE_SCHEME=roothide package
elif [ "$SCHEME" = "rootless" ]; then
  make THEOS_PACKAGE_SCHEME=rootless package
else
  echo "未知 scheme: $SCHEME（可选 roothide / rootless）"
  exit 1
fi

echo "==> 产物："
ls -lh packages/*.deb

echo ""
echo "安装到设备（需 OpenSSH，设备与 Mac 同网段）："
echo "  1) 先把 deb 拷到设备： scp packages/*.deb root@<设备IP>:/var/tmp/"
echo "  2) SSH 登录设备：       ssh root@<设备IP>"
echo "  3) 安装：               dpkg -i /var/tmp/*.deb"
echo "  4) 重启 SpringBoard：   killall -9 SpringBoard"
echo "  或用 Sileo / Zebra 直接安装该 deb。"
