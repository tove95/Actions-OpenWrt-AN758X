# Actions-OpenWrt-AN758X-build — Airoha AN758x PON 固件本地编译

由 [tove95/Actions-OpenWrt-AN758X](https://github.com/tove95/Actions-OpenWrt-AN758X)（`sonic-fullcone` 分支）
的 GitHub Actions 云编译版本改造而来：**移除全部云编译工作流，改为一键本地编译脚本**，
同时完整保留云编译的选项选择功能（源码 fork、分支、机型、构建范围、SONiC fullcone 等）。

源码指向 [pbs05/ponwrt](https://github.com/pbs05/ponwrt)（默认分支 `master`），
针对 AN7581 / AN7583 PON 光猫，默认集成 SONiC fullcone NAT 补丁。

## 快速开始

```bash
# 1. 初始化编译环境（Ubuntu 22.04/24.04 或 Debian 12+，需 root）
sudo bash setup-env.sh

# 2. 直接编译（使用 build.config 默认值）
./build.sh

# 或者交互式逐项选择（源码 fork / 机型 / 构建范围等，回车保留默认）
./build.sh --menu

# 或者命令行参数指定
./build.sh --profile h3c_hm2004-du --scope firmware
```

编译产物在 `output/ponwrt-<SoC>-<机型>-<时间戳>/`，附 `sha256sums.txt` 校验文件。

### 硬件要求

| 项目 | 最低 | 建议 |
|------|------|------|
| 内存 | 8 GB | 16 GB+ |
| 磁盘 | 40 GB | 60 GB+ |
| CPU | 4 核 | 8 核+ |

> 首次全量编译（工具链 + 内核 + 全包）耗时较长；工具链编好后留在
> `BUILD_ROOT/openwrt/staging_dir`，之后增量编译只需几分钟到几十分钟。

## 编译选项（与云编译 workflow_dispatch 输入一一对应）

三种设置方式，优先级：**命令行参数 > `build.config` > 内置默认值**。

| 选项 | 命令行参数 | 默认值 | 说明 |
|------|-----------|--------|------|
| 源码仓库 | `--source` | `pbs05/ponwrt` | `fork`（Enceka/ponwrt）或 `pbs05/ponwrt`，也可直接填任意仓库 URL |
| 源码分支 | `--branch` | `master` | ponwrt 源码分支 |
| SoC 平台 | `--soc` | `an7581` | `an7581` / `an7583`；profile 确定后自动校正 |
| 机型 profile | `--profile` | `fiberhome_hg5585f-ct` | 见下方机型表；`all` = 全机型编译 |
| 构建范围 | `--scope` | `firmware` | `firmware` 完整编译；`toolchain-only` 仅预热工具链 |
| SONiC fullcone | `--sonic-fullcone` | `true` | `true` 克隆上游补丁替换自带 fullcone；`false` 保留自带 kmod-nft-fullcone |
| 固件作者后缀 | `--fw-author` | `qwe` | LuCI 概览页「固件版本」后缀 |
| 构建时间 | `--fw-build-time` | 自动 | 留空 = 构建时时间（Asia/Shanghai） |
| 版本后缀 | `--fw-desc-suffix` | 自动 | 填了则完全自定义 |
| 强制重编工具链 | `--ignore-cache` | `false` | `true` 删除已有工具链重编 |
| ccache | `--ccache` | `false` | 本地磁盘持久，二次编译提速明显 |
| 编译线程 | `--jobs` | `nproc` | 内存不足时调小 |
| 编译工作目录 | `--build-root` | `$HOME/ponwrt-build` | 源码 + dl 缓存 + 工具链，持久保留 |

所有选项也可在 `build.config` 中改默认值（含 5G WiFi 国家码/信道/频宽等）。

### 本地缓存机制（替代云编译的 actions/cache）

云编译依赖 GitHub 的 dl / 工具链 / ccache 缓存；本地编译改为**目录持久化**，无需额外配置：

| 云编译缓存 | 本地对应 |
|-----------|---------|
| `dl` 下载缓存（周号 key） | `$BUILD_ROOT/openwrt/dl` 天然持久，二次编译自动跳过已下载文件 |
| 工具链缓存（actions/cache + Release） | `staging_dir/host*` / `tool*` 存在即跳过工具链编译；`--ignore-cache true` 强制重编 |
| ccache 缓存 | `USE_CCACHE=true` 时启用，`.ccache` 目录持久 |
| Release 发布固件 | 产物收集到本仓库 `output/<机型>-<时间戳>/` |

> 首次使用建议先 `./build.sh --scope toolchain-only` 预热工具链，再跑完整编译。

## 项目结构

```
├── build.sh              # 本地编译主脚本（选项解析 + 全流程）
├── build.config          # 编译选项默认值（对应云编译输入项）
├── setup-env.sh          # 编译环境初始化（依赖安装 + 可选 swap）
├── diy-part1.sh          # 拉取可选插件到 package/custom（开关在脚本顶部）
├── diy-part2.sh          # 时区 / 5G WiFi / 固件版本后缀定制
├── configs/              # 各机型精简配置（diffconfig 格式）
├── files/                # rootfs 覆盖文件（uci-defaults / sbin 脚本）
├── scripts/
│   ├── add_sonic_fullcone.sh    # SONiC fullcone NAT 补丁注入
│   └── patch-luci-cpuusage.sh   # 概览页 CPU 使用率行定制
└── output/               # 编译产物（自动生成）
```

### 编译流程（对应原 workflow 步骤）

1. 解析机型 → 自动校正 SoC
2. 环境检查（缺依赖提示运行 `setup-env.sh`）
3. 克隆/复用源码（`$BUILD_ROOT/openwrt`）
4. `feeds update -a && feeds install -a`
5. `diy-part1.sh` 拉取可选插件
6. `add_sonic_fullcone.sh` 注入 SONiC fullcone 补丁
7. 加载 `.config`（源码基座打底 + 机型配置追加 + files/ 覆盖）
8. 机型裁剪（只保留一个 TARGET_DEVICE）
9. `diy-part2.sh` 默认值定制
10. `make defconfig` + 关键包/机型校验
11. 工具链下载与编译（本地持久缓存）
12. `make download` + `make` 编译固件
13. 产物收集到 `output/` + sha256 校验

## 支持的机型

| SoC | profile |
|-----|---------|
| AN7581 | `fiberhome_hg5382a` `fiberhome_hg5585f-ct` `fiberhome_hg5585f-cu` `gemtek_xg2010g` `nokia_xg-040g-md-ubi` `nokia_xg-040g-tf-ubi` `unionman_ung00a` `znxt_zn504xg-d` `znxt_zn515xg-d` `h3c_hm2004-du` |
| AN7583 | `nokia_xg-040g-mf` `nokia_xg-040g-mf-ubi` |

机型名写错会在校验步骤直接报错退出，不会静默地全机型编译。
管理 IP：`192.168.5.1`。

## diy-part1.sh —— 插件开关

**默认开启**：

| 开关 | 包 | 作用 |
|------|-----|------|
| `ADD_AIROHA_NPU` | `luci-app-airoha-npu` | Airoha SoC 状态页：NPU 卸载 / CPU 频率与超频 / Frame Engine / PPE 流表 |
| `ADD_FLUENT` | `luci-theme-fluent` | Fluent 2 风格主题 |
| `ADD_LUCI_APP` | `luci-app-natmode` / `luci-app-pon-status` | NAT 类型三选一（全锥形 NAT1 / 受限型 NAT3 / 全对称型 NAT4）；PON 光模块卡片（温度/收光/发光/偏置电流/供电电压） |
| `ADD_FTTR` / `ADD_FMCS_FW` | `luci-app-fttr` / `h3c-fmcs-firmware` | FTTR 管理界面 + HM2004-DU Micro-OLT FPGA 比特流（仅 `h3c_hm2004-du` 机型生效） |

其余默认关闭（改 `diy-part1.sh` 顶部开关为 `true` 即拉取）：
`ADD_FLUENT_LITE` / `ADD_FLUENT_DASH` / `ADD_SSRPLUS` / `ADD_PASSWALL` / `ADD_OPENCLASH` /
`ADD_MOSDNS` / `ADD_LUCKY` / `ADD_TAILSCALE` / `ADD_OPENLIST` / `ADD_SMARTDNS` /
`ADD_EASYTIER` / `ADD_POWEROFF` / `ADD_OWQ_WOL` / `ADD_WATCHDOG` / `ADD_TASKPLAN` / `ADD_OAF`。

> 开关打开后，还需在 `configs/<机型>.config` 里把对应
> `# CONFIG_PACKAGE_xxx is not set` 改成 `=y`，固件里才会真正装该包。

### luci-app-airoha-npu 的源与中文

源仓库为 `luanmuc/luci-app-airoha-npu`（`rchen14b` 的 fork 改进版）：
自带 `po/zh_Hans` 完整中文翻译（48 条）、单层仓库结构（feed 索引不会中断）、
已修 luci.mk include 路径、独立 CPU 温度与 PLL 备用频率。

## SONiC fullcone NAT

`--sonic-fullcone true`（默认）时，`scripts/add_sonic_fullcone.sh` 会：

1. 克隆上游补丁仓库 `mufeng05/openwrt-sonic-fullcone`；
2. 移除 ponwrt/immortalwrt 自带的 fullcone 实现（`kmod-nft-fullcone` 等，与 sonic 内核补丁互斥）；
3. 注入内核（984/985/986）、iptables、libnftnl、nftables、firewall4/3、LuCI 补丁，
   实现全锥形 NAT（Full Cone NAT），LuCI「网络 → 防火墙」可开关。

刷机后启用：

```sh
uci set firewall.@defaults[0].fullcone='1'
uci set firewall.@zone[1].fullcone='1'
uci commit firewall && /etc/init.d/firewall restart
```

## 概览页「CPU 使用率（%）」行：总量 USR/SYS + 每核占用

```
CPU 使用率（%）   USR: 2% SYS: 1% · CPU0 3% CPU1 0% CPU2 1% CPU3 5%
```

数据源为 `files/sbin/cpuusage`（两次 `/proc/stat` 采样求差值），
`scripts/patch-luci-cpuusage.sh` 只把 rpcd ucode 里 `popen()` 的命令字符串换掉。
任一环节不满足都只警告、不会让构建失败。想关掉：注释掉 `diy-part2.sh` 里调用该补丁的那段。

## PON 光模块卡片与温度行

- `luci-app-pon-status` 卡片（概览页「系统」下一格）表格显示收发光/温度/偏置电流/电压。
- `files/sbin/tempinfo` 顶部开关 `SHOW_PON_OPTICS`（默认 `0`）：
  `1` = 温度行附带 PON 光功率/电流/电压；`0` = 只显示温度（CPU / WiFi / PON）。
  与 pon-status 卡片内容重复，故默认关闭。

## NPU 固件

NPU 是 Airoha SoC 里的 RISC-V 核，host 端驱动按固定名字找两个固件镜像
（`airoha/en7581_npu_rv32.bin` + `en7581_npu_data.bin`，AN7583 为 `an7583_*`），
由 ponwrt 自带的 linux-firmware 包提供，`configs/<机型>.config` 里
`CONFIG_PACKAGE_airoha-en7581-npu-firmware=y` 即装进 rootfs。编译脚本不介入固件选择。

刷完验证：

```sh
dmesg | grep -i npu           # probe 时打 NPU fw version
ls -l /lib/firmware/airoha/   # 两个 bin 在位
```

## 常见问题

| 问题 | 处理 |
|------|------|
| 提示缺少依赖 | `sudo bash setup-env.sh` |
| 编译中途 OOM / cc1 被杀 | `--jobs 2` 降低线程数，或加 swap |
| 想换源码分支 | `--branch <name>`（会复用已克隆目录并 fetch） |
| 想彻底重来 | 删除 `$BUILD_ROOT`（默认 `$HOME/ponwrt-build`）后重跑 |
| 工具链改了源码想重编 | `--ignore-cache true` |
| 机型配置写错 | 校验步骤会直接报错并提示 profile 名称 |

> 安装前请用 AN758x-Stock2UBI 备份原厂 flash，刷机后恢复 PON/校准数据。
