#!/bin/bash
# ================================================================
# setup-env.sh —— 本地编译环境初始化（对应云编译的
# "Free disk space & init build environment" 步骤）
#
# 适用：Ubuntu 24.04+（默认推荐）/ Ubuntu 22.04 / Debian 12+（原生 Linux）
# 用法：sudo bash setup-env.sh
# ================================================================

set -e

if [ "$(id -u)" != "0" ]; then
  echo "请用 root 或 sudo 运行: sudo bash setup-env.sh"
  exit 1
fi

export DEBIAN_FRONTEND=noninteractive

if [ -r /etc/os-release ]; then
  # shellcheck disable=SC1091
  . /etc/os-release
  echo "检测到系统: ${PRETTY_NAME:-unknown}"
fi

echo "=========================================="
echo " 安装 OpenWrt 本地编译依赖"
echo "=========================================="

apt-get -y update
# Ubuntu 24.04+ (Python 3.12) 已移除 python3-distutils，改用 python3-setuptools
apt-get -y install \
  build-essential gcc g++ clang llvm dwarves \
  libssl-dev libelf-dev libncurses-dev zlib1g-dev \
  bc flex bison gawk m4 pkg-config \
  python3 python3-dev python3-setuptools python3-pyelftools \
  xz-utils bzip2 cpio tar unzip zip zstd dos2unix \
  ccache cmake ninja-build swig gettext \
  rsync file wget curl git subversion patch quilt \
  time perl

# 旧版 Ubuntu (<= 22.04) 若源里有 python3-distutils 则顺带安装，24.04+ 跳过不报错
apt-get -y install python3-distutils 2>/dev/null || \
  echo "  (python3-distutils 在当前系统不可用，已由 python3-setuptools 取代)"

echo "=========================================="
echo " （可选）运行 ImmortalWrt 官方环境初始化脚本"
echo "=========================================="
read -r -p "是否运行 init_build_environment.sh? [y/N] " ans
if [ "$ans" = "y" ] || [ "$ans" = "Y" ]; then
  bash <(curl -sL https://build-scripts.immortalwrt.org/init_build_environment.sh) || \
    echo "::warning::官方初始化脚本失败，可手动排查后继续"
fi

echo "=========================================="
echo " （可选）配置 Swap（内存 < 16G 建议开启）"
echo "=========================================="
read -r -p "是否创建 8G swapfile? [y/N] " ans
if [ "$ans" = "y" ] || [ "$ans" = "Y" ]; then
  SWAPFILE=/swapfile
  if [ ! -f "$SWAPFILE" ]; then
    fallocate -l 8G "$SWAPFILE"
    chmod 600 "$SWAPFILE"
    mkswap "$SWAPFILE"
    swapon "$SWAPFILE"
    # 持久化（重启后生效）
    grep -q "$SWAPFILE" /etc/fstab || echo "$SWAPFILE none swap sw 0 0" >> /etc/fstab
    echo "✅ 8G swap 已启用"
  else
    echo "swapfile 已存在，跳过"
  fi
fi

echo ""
echo "磁盘空间:"; df -hT
echo "内存/Swap:"; free -h
echo ""
echo "🎉 环境初始化完成，运行 ./build.sh 开始编译"
