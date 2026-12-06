#!/bin/bash
# ================================================================
# build.sh —— Actions-OpenWrt-AN758X-build 本地编译脚本
#
# 由 GitHub Actions 云编译工作流 (build-ponwrt.yml) 改造而来，
# 在原生 Linux 上一键完成：克隆源码 → feeds → 插件 → SONiC fullcone
# → 加载配置 → 机型裁剪 → 定制 → 工具链 → 编译固件 → 收集产物。
#
# 选项（源码 fork / 分支 / 机型 / 构建范围 / fullcone 等）与云编译
# 的 workflow_dispatch 输入一一对应，三种设置方式：
#   1) 改 build.config 默认值
#   2) ./build.sh --menu        交互式逐项选择（回车保留默认）
#   3) ./build.sh --profile xxx 命令行参数（优先级最高）
#
# 用法示例：
#   ./build.sh                                  # 按 build.config 编译
#   ./build.sh --menu                           # 交互式选择后编译
#   ./build.sh --scope toolchain-only           # 仅预热工具链
#   ./build.sh --profile h3c_hm2004-du          # 指定机型
#   ./build.sh --source fork --sonic-fullcone false
#   ./build.sh --help
# ================================================================

set -euo pipefail

# 允许在 root / 容器环境下编译（OpenWrt host tools 的 configure 默认拒绝 root）
export FORCE_UNSAFE_CONFIGURE=1
if [ "${EUID:-$(id -u)}" = "0" ]; then
  git config --global --get-all safe.directory '*' >/dev/null 2>&1 || \
    git config --global --add safe.directory '*'
fi

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIG_FILE="$REPO_DIR/build.config"

# =========================================================
# 内置默认值（与云编译 workflow env 默认值一致）
# =========================================================
SOURCE="pbs05/ponwrt"
REPO_BRANCH="master"
SOC="an7581"
PROFILE="fiberhome_hg5585f-ct"
BUILD_SCOPE="firmware"
APPLY_SONIC_FULLCONE="true"
FW_AUTHOR="qwe"
FW_BUILD_TIME=""
FW_DESC_SUFFIX=""
IGNORE_CACHE="false"
USE_CCACHE="false"
JOBS=""
BUILD_ROOT=""
WIFI_5G_COUNTRY="CN"
WIFI_5G_CHANNEL="auto"
WIFI_5G_HTMODE="HE160"
WIFI_5G_FALLBACK="HE80"

# 载入 build.config（若存在；自动过滤可能的 Windows CRLF / UTF-8 BOM）
if [ -f "$CONFIG_FILE" ]; then
  # shellcheck disable=SC1090
  source <(sed '1s/^\xef\xbb\xbf//; s/\r$//' "$CONFIG_FILE")
fi

log()  { echo -e "\033[1;32m[build]\033[0m $*"; }
warn() { echo -e "\033[1;33m[warn]\033[0m $*"; }
err()  { echo -e "\033[1;31m[error]\033[0m $*" >&2; }
die()  { err "$*"; exit 1; }

usage() {
  cat <<'EOF'
用法: ./build.sh [选项]

选项（与云编译 workflow_dispatch 输入对应）:
  --source <fork|pbs05/ponwrt>   编译源码仓库
  --branch <name>                ponwrt 源码分支（默认 master）
  --soc <an7581|an7583>          SoC 平台（profile 确定后自动校正）
  --profile <name|all>           机型 profile（all=全机型编译）
  --scope <firmware|toolchain-only>  构建范围
  --sonic-fullcone <true|false>  SONiC fullcone NAT 补丁
  --fw-author <name>             固件版本后缀作者名（默认 qwe）
  --fw-build-time <text>         固件构建时间（留空=自动）
  --fw-desc-suffix <text>        完全自定义固件版本后缀
  --ignore-cache <true|false>    删除工具链强制重编
  --ccache <true|false>          启用 ccache
  --jobs <N>                     编译线程数（默认 nproc）
  --build-root <dir>             编译工作目录（默认 $HOME/ponwrt-build）
  --menu                         交互式逐项选择所有选项
  --help                         显示本帮助

优先级: 命令行参数 > build.config > 内置默认值
EOF
}

# =========================================================
# 解析命令行参数
# =========================================================
MENU_MODE=false
while [ $# -gt 0 ]; do
  case "$1" in
    --source)          SOURCE="$2"; shift 2 ;;
    --branch)          REPO_BRANCH="$2"; shift 2 ;;
    --soc)             SOC="$2"; shift 2 ;;
    --profile)         PROFILE="$2"; shift 2 ;;
    --scope)           BUILD_SCOPE="$2"; shift 2 ;;
    --sonic-fullcone)  APPLY_SONIC_FULLCONE="$2"; shift 2 ;;
    --fw-author)       FW_AUTHOR="$2"; shift 2 ;;
    --fw-build-time)   FW_BUILD_TIME="$2"; shift 2 ;;
    --fw-desc-suffix)  FW_DESC_SUFFIX="$2"; shift 2 ;;
    --ignore-cache)    IGNORE_CACHE="$2"; shift 2 ;;
    --ccache)          USE_CCACHE="$2"; shift 2 ;;
    --jobs)            JOBS="$2"; shift 2 ;;
    --build-root)      BUILD_ROOT="$2"; shift 2 ;;
    --menu)            MENU_MODE=true; shift ;;
    --help|-h)         usage; exit 0 ;;
    *)                 err "未知参数: $1"; usage; exit 1 ;;
  esac
done

# =========================================================
# 交互式菜单（对应云编译的选择选项功能）
# =========================================================
ask() {  # ask <变量名> <提示> <可选值(竖线分隔)|空=自由输入>
  local __var="$1" __prompt="$2" __opts="${3:-}" __val __input
  while true; do
    if [ -n "$__opts" ]; then
      echo "$__prompt [${__opts//|/ /}] (当前: ${!__var}):"
    else
      echo "$__prompt (当前: ${!__var}):"
    fi
    read -r __input || __input=""
    [ -z "$__input" ] && { log "保留默认: ${!__var}"; return 0; }
    if [ -n "$__opts" ]; then
      __val="$__input"
      IFS='|' read -ra __arr <<< "$__opts"
      local ok=false o
      for o in "${__arr[@]}"; do
        [ "$__val" = "$o" ] && { ok=true; break; }
      done
      if [ "$ok" = true ]; then
        printf -v "$__var" '%s' "$__val"
        log "$__var=$__val"
        return 0
      fi
      warn "无效选项，可选: ${__opts//|/ /}"
    else
      printf -v "$__var" '%s' "$__input"
      log "$__var=$__input"
      return 0
    fi
  done
}

if [ "$MENU_MODE" = true ]; then
  echo "=========================================="
  echo " 本地编译选项设置（回车保留当前默认值）"
  echo "=========================================="
  ask SOURCE          "编译源码仓库"            "pbs05/ponwrt|fork"
  ask REPO_BRANCH     "ponwrt 源码分支"
  ask PROFILE         "机型 profile (all=全机型)" \
    "fiberhome_hg5585f-cu|fiberhome_hg5585f-ct|fiberhome_hg5382a|gemtek_xg2010g|nokia_xg-040g-md-ubi|nokia_xg-040g-tf-ubi|unionman_ung00a|znxt_zn504xg-d|znxt_zn515xg-d|h3c_hm2004-du|nokia_xg-040g-mf|nokia_xg-040g-mf-ubi|all"
  ask BUILD_SCOPE     "构建范围"                "firmware|toolchain-only"
  ask APPLY_SONIC_FULLCONE "SONiC fullcone NAT" "true|false"
  ask FW_AUTHOR       "固件版本后缀作者名"
  ask IGNORE_CACHE    "忽略工具链强制重编"      "false|true"
  ask USE_CCACHE      "启用 ccache"             "false|true"
  ask JOBS            "编译线程数（留空=自动）"
  ask BUILD_ROOT      "编译工作目录（留空=默认）"
  echo "=========================================="
fi

# =========================================================
# 0. 解析机型 -> 自动校正 SoC（与云编译 Resolve device profile 一致）
# =========================================================
if [ "$PROFILE" != "all" ]; then
  case "$PROFILE" in
    nokia_xg-040g-mf*) SOC="an7583" ;;
    *)                 SOC="an7581" ;;
  esac
fi

# 源码仓库映射（与云编译 env.REPO_URL 一致）
if [ "$SOURCE" = "fork" ]; then
  REPO_URL="https://github.com/Enceka/ponwrt"
elif [ "$SOURCE" = "pbs05/ponwrt" ]; then
  REPO_URL="https://github.com/pbs05/ponwrt"
else
  # 允许直接填任意仓库 URL 或 user/repo
  case "$SOURCE" in
    http*) REPO_URL="$SOURCE" ;;
    *)     REPO_URL="https://github.com/$SOURCE" ;;
  esac
fi

[ -z "$BUILD_ROOT" ] && BUILD_ROOT="$HOME/ponwrt-build"
SRC_DIR="$BUILD_ROOT/openwrt"
DEVICE_NAME="ponwrt-${SOC}-${PROFILE}"

# 每机型一份 config；profile=all 时回退到 SoC 通用配置
if [ "$PROFILE" = "all" ]; then
  CONFIG_FILE_SRC="configs/${SOC}.config"
else
  CONFIG_FILE_SRC="configs/${PROFILE}.config"
fi

[ -z "$JOBS" ] && JOBS=$(nproc)

echo "========================================"
echo " 本地编译配置"
echo "----------------------------------------"
echo " SoC      : $SOC"
echo " Profile  : $PROFILE"
echo " Source   : ${SOURCE} (${REPO_URL})"
echo " Branch   : ${REPO_BRANCH}"
echo " Scope    : ${BUILD_SCOPE}"
echo " Fullcone : ${APPLY_SONIC_FULLCONE}"
echo " Author   : ${FW_AUTHOR}"
echo " ccache   : ${USE_CCACHE}"
echo " Jobs     : ${JOBS}"
echo " BuildRoot: ${BUILD_ROOT}"
echo "========================================"

# =========================================================
# 1. 环境检查
# =========================================================
log "检查编译环境..."
MISSING=""
for cmd in git curl wget python3 tar unzip gcc make flex bison gettext diff quilt; do
  command -v "$cmd" >/dev/null 2>&1 || MISSING="$MISSING $cmd"
done
if command -v dpkg >/dev/null 2>&1; then
  for lib in libssl-dev libelf-dev zlib1g-dev; do
    dpkg -s "$lib" >/dev/null 2>&1 || MISSING="$MISSING $lib"
  done
fi
if [ -n "$MISSING" ]; then
  warn "缺少依赖:$MISSING"
  warn "请先运行: sudo bash setup-env.sh   （或手动安装后重试）"
  die "编译环境不完整"
fi
log "环境检查通过"

mkdir -p "$BUILD_ROOT"

# =========================================================
# 2. 克隆源码（本地持久：已存在则复用；切换 source/branch 时自动同步）
# =========================================================
if [ -d "$SRC_DIR/.git" ]; then
  CUR_URL=$(git -C "$SRC_DIR" remote get-url origin 2>/dev/null || echo "")
  if [ "$CUR_URL" != "$REPO_URL" ]; then
    log "源码仓库变更为 $REPO_URL，更新 remote..."
    git -C "$SRC_DIR" remote set-url origin "$REPO_URL"
  fi
  log "源码已存在，同步分支 $REPO_BRANCH: $SRC_DIR"
  git -C "$SRC_DIR" fetch --depth=1 origin "$REPO_BRANCH" 2>/dev/null || true
  git -C "$SRC_DIR" checkout -B "$REPO_BRANCH" "origin/$REPO_BRANCH" 2>/dev/null || true
else
  log "克隆源码: $REPO_URL -b $REPO_BRANCH -> $SRC_DIR"
  mkdir -p "$BUILD_ROOT"
  git clone "$REPO_URL" -b "$REPO_BRANCH" --single-branch --depth=1 "$SRC_DIR" \
    || die "源码克隆失败，请检查网络"
fi
cd "$SRC_DIR"
log "commit: $(git rev-parse --short HEAD)"

# =========================================================
# 3. 更新并安装 Feeds
# =========================================================
log "更新并安装 feeds..."
./scripts/feeds update -a
./scripts/feeds install -a

# =========================================================
# 4. diy-part1.sh —— 拉取可选插件（开关在 diy-part1.sh 顶部）
# =========================================================
log "执行 diy-part1.sh（拉取可选插件）..."
chmod +x "$REPO_DIR/diy-part1.sh"
PROFILE="$PROFILE" bash "$REPO_DIR/diy-part1.sh" || die "diy-part1.sh 失败"

# =========================================================
# 5. SONiC fullcone NAT 补丁（APPLY_SONIC_FULLCONE=true 时）
# =========================================================
if [ "$APPLY_SONIC_FULLCONE" = "true" ]; then
  log "应用 SONiC fullcone NAT 补丁..."
  chmod +x "$REPO_DIR/scripts/add_sonic_fullcone.sh"
  bash "$REPO_DIR/scripts/add_sonic_fullcone.sh" || die "add_sonic_fullcone.sh 失败"
fi

# =========================================================
# 6. 加载 .config —— 源码基座 defconfig 打底 + 机型精简配置追加
# =========================================================
log "加载 .config..."
if [ -d "$REPO_DIR/files" ]; then
  mkdir -p files
  cp -a "$REPO_DIR/files/." files/
fi
[ -d files/sbin ] && chmod +x files/sbin/* 2>/dev/null || true
[ -d files/etc/uci-defaults ] && chmod +x files/etc/uci-defaults/* 2>/dev/null || true

# 先用源码自带的 configs/<soc>.config 基座打底，再追加机型差异
if [ -f "configs/${SOC}.config" ]; then
  cp "configs/${SOC}.config" .config
  log "已用源码基座 defconfig 打底: configs/${SOC}.config"
else
  : > .config
  warn "源码中无 configs/${SOC}.config，仅用精简配置"
fi

# 再追加工型精简配置（其中的 =y / is not set 会覆盖基座）
if [ -e "$REPO_DIR/${CONFIG_FILE_SRC}" ]; then
  cat "$REPO_DIR/${CONFIG_FILE_SRC}" >> .config
  log "已追加机型配置: ${CONFIG_FILE_SRC}"
elif [ -e "$REPO_DIR/configs/${SOC}.config" ]; then
  cat "$REPO_DIR/configs/${SOC}.config" >> .config
  log "已追加 SoC 通用配置"
else
  die "找不到机型配置 ${CONFIG_FILE_SRC}"
fi
sed -i 's/\r$//' .config

# =========================================================
# 7. 按机型裁剪: 只保留一个 TARGET_DEVICE
# =========================================================
if [ "$PROFILE" = "all" ]; then
  log "全机型编译，不做裁剪"
else
  sed -i '/CONFIG_TARGET_DEVICE_/d; /^CONFIG_TARGET_MULTI_PROFILE=/d' .config
  {
    echo "CONFIG_TARGET_MULTI_PROFILE=y"
    echo "CONFIG_TARGET_DEVICE_airoha_${SOC}_DEVICE_${PROFILE}=y"
    echo "CONFIG_TARGET_DEVICE_PACKAGES_airoha_${SOC}_DEVICE_${PROFILE}=\"\""
  } >> .config
  log "已裁剪为: CONFIG_TARGET_DEVICE_airoha_${SOC}_DEVICE_${PROFILE}=y"
fi

# =========================================================
# 8. diy-part2.sh —— 时区改为中国、5G WiFi、固件版本后缀
# =========================================================
log "执行 diy-part2.sh（默认值定制）..."
chmod +x "$REPO_DIR/diy-part2.sh"
FW_AUTHOR="$FW_AUTHOR" FW_BUILD_TIME="$FW_BUILD_TIME" FW_DESC_SUFFIX="$FW_DESC_SUFFIX" \
WIFI_5G_COUNTRY="$WIFI_5G_COUNTRY" WIFI_5G_CHANNEL="$WIFI_5G_CHANNEL" \
WIFI_5G_HTMODE="$WIFI_5G_HTMODE" WIFI_5G_FALLBACK="$WIFI_5G_FALLBACK" \
APPLY_SONIC_FULLCONE="$APPLY_SONIC_FULLCONE" \
  bash "$REPO_DIR/diy-part2.sh" || die "diy-part2.sh 失败"

# =========================================================
# 9. defconfig + 校验（唯一一次 defconfig）
# =========================================================
log "make defconfig..."
make defconfig 2>&1 | tail -5

# 关键包校验：defconfig 会把 feeds 里不存在的包静默剔除
MISSING_PKGS=""
for p in kmod-airoha-xpon kmod-airoha-pon-frontend airoha-pond airoha-ponctl luci-app-pon; do
  grep -q "^CONFIG_PACKAGE_${p}=y" .config || MISSING_PKGS="$MISSING_PKGS $p"
done
if [ -n "$MISSING_PKGS" ]; then
  warn "以下关键包在 defconfig 后未启用，检查 feeds 是否完整:$MISSING_PKGS"
fi

# 机型校验: 机型名写错时直接失败，避免静默全编译
if [ "$PROFILE" != "all" ]; then
  if ! grep -q "^CONFIG_TARGET_DEVICE_airoha_${SOC}_DEVICE_${PROFILE}=y" .config; then
    die "机型 ${PROFILE} 在 ${SOC} 下不存在，请检查 profile 名称"
  fi
  log "机型校验通过: ${PROFILE}"
fi

# =========================================================
# 10. 下载工具链源码（必须在编工具链之前）
# =========================================================
log "下载工具链源码..."
for i in 1 2 3; do
  if make tools/download toolchain/download -j"$JOBS"; then break; fi
  [ "$i" = 3 ] && die "工具链源码下载失败"
  warn "第 $i 次下载失败，5 秒后重试"; sleep 5
done

# 清理下载失败残留的小文件
find dl -size -1024c -type f -exec rm -f {} \; 2>/dev/null || true

# 工具链三大件强校验
MISS=""
for pat in "musl-*.tar.gz" "gcc-*" "binutils-*"; do
  ls dl/$pat >/dev/null 2>&1 || MISS="$MISS $pat"
done
[ -n "$MISS" ] && die "工具链源码缺失:$MISS"
log "工具链源码校验通过"

# =========================================================
# 11. 工具链（本地持久缓存：staging_dir 已存在则跳过）
# =========================================================
if [ "$IGNORE_CACHE" = "true" ]; then
  warn "IGNORE_CACHE=true，删除已有工具链强制重编"
  rm -rf staging_dir/host* staging_dir/tool*
fi

TOOLCHAIN_READY=false
if [ -d staging_dir ] && ls -d staging_dir/host* staging_dir/tool* >/dev/null 2>&1; then
  TOOLCHAIN_READY=true
  log "检测到已有工具链，跳过工具链编译（增量编译）"
fi

if [ "$TOOLCHAIN_READY" != true ]; then
  log "编译工具链（首次约 30-60 分钟）..."
  make tools/install -j"$JOBS" || make tools/install -j1 V=s || die "tools 编译失败"
  make toolchain/install -j"$JOBS" || make toolchain/install -j1 V=s || die "toolchain 编译失败"
fi

# 后续 make 跳过工具链重编：touch stamp 而非改 Makefile
touch toolchain/stamp-compile tools/stamp-compile 2>/dev/null || true

if [ "$BUILD_SCOPE" = "toolchain-only" ]; then
  log "=========================================="
  log "工具链预热完成 (scope=toolchain-only)"
  log "再次运行 ./build.sh --scope firmware 即可编固件"
  log "=========================================="
  exit 0
fi

# =========================================================
# 12. ccache（opt-in，与云编译 Setup ccache 步骤一致）
# =========================================================
if [ "$USE_CCACHE" = "true" ]; then
  log "配置 ccache..."
  sed -i '/^CONFIG_CCACHE=/d; /^# CONFIG_CCACHE is not set/d' .config
  echo 'CONFIG_CCACHE=y' >> .config
  make defconfig >/dev/null 2>&1 || true
  if [ ! -x staging_dir/host/bin/ccache ]; then
    log "ccache 缺失，补装 tools/ccache ..."
    if ! make tools/ccache/install -j"$JOBS"; then
      warn "tools/ccache 安装失败，自动关闭 ccache 继续编译"
      sed -i 's/^CONFIG_CCACHE=y/# CONFIG_CCACHE is not set/' .config
    fi
  fi
  if grep -q '^CONFIG_CCACHE=y' .config && [ -x staging_dir/host/bin/ccache ]; then
    log "ccache 已启用 ($(staging_dir/host/bin/ccache --version | head -1))"
  else
    warn "ccache 不可用，已关闭"
  fi
fi

# =========================================================
# 13. 下载软件包
# =========================================================
log "下载软件包（dl 目录本地持久，二次编译自动跳过已下载）..."
for i in 1 2 3; do
  if make download -j"$JOBS"; then break; fi
  [ "$i" = 3 ] && die "软件包下载失败"
  warn "第 $i 次下载失败，5 秒后重试"; sleep 5
done
find dl -size -1024c -type f -exec rm -f {} \; 2>/dev/null || true

# =========================================================
# 14. 编译固件
# =========================================================
log "开始编译固件 (${JOBS} 线程) / 机型: ${PROFILE}"
df -h "$BUILD_ROOT" | tail -1

if make -j"$JOBS"; then
  log "多线程编译成功"
elif make -j1; then
  log "单线程编译成功"
elif make -j1 V=s; then
  log "单线程详细日志编译成功"
else
  die "编译失败"
fi

# =========================================================
# 15. 收集固件产物到 output/ 目录
# =========================================================
FILE_DATE="_$(date +"%Y%m%d%H%M")"
OUTPUT_DIR="$REPO_DIR/output/${DEVICE_NAME}${FILE_DATE}"
FIRMWARE_SRC=$(echo bin/targets/*/*)

log "收集固件产物 -> $OUTPUT_DIR"
mkdir -p "$OUTPUT_DIR"
# 只收固件镜像与 manifest，不收 packages 软件源目录
for f in "$FIRMWARE_SRC"/*.bin "$FIRMWARE_SRC"/*.ubi "$FIRMWARE_SRC"/*.img \
         "$FIRMWARE_SRC"/*.img.gz "$FIRMWARE_SRC"/*.itb "$FIRMWARE_SRC"/*.fit \
         "$FIRMWARE_SRC"/*.trx "$FIRMWARE_SRC"/*.tar.gz "$FIRMWARE_SRC"/*.manifest \
         "$FIRMWARE_SRC"/*.json; do
  [ -f "$f" ] && cp -f "$f" "$OUTPUT_DIR/"
done

# sha256 校验文件
( cd "$OUTPUT_DIR" && sha256sum * > "sha256sums.txt" 2>/dev/null ) || true

cat <<EOF

==========================================
 🎉 本地编译完成
------------------------------------------
 机型    : ${DEVICE_NAME}
 产物目录: ${OUTPUT_DIR}
------------------------------------------
$(ls -lh "$OUTPUT_DIR" 2>/dev/null | tail -n +2)
==========================================
EOF

log "安装前请用 AN758x-Stock2UBI 备份原厂 flash，刷机后恢复 PON/校准数据。"
