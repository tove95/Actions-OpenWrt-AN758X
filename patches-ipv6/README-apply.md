# 在 tove95/Actions-OpenWrt-AN758X (sonic-fullcone 分支) 引入 IPv6 硬件卸载补丁

## 一、事实核查结论（已对 Enceka/ponwrt `wifi/offload-fixes` 分支逐一比对）

从 wuziwei/ponwrt-AN7581 提取的 22 个 IPv6 流卸载/硬件加速补丁中：

- **19 个已存在**于 Enceka 分支 `target/linux/airoha/patches-6.18/`（其中 932、941-02、930、
  951-01、951-02 与 wuziwei 版本逐字节一致；931、991 为 Enceka 微调变体）。
- **仅 3 个缺失**，即本目录的 997a / 997b / 997c。
- Enceka 额外拥有自己的 `996-*-wlan-rx-ppe-fastpath` 与 `998-10/11/12/13`（direct intra-BSS
  PPE offload，含 IPv6 TCP 扩展）系列，**996 与 998 编号已被占用，997 段空闲**。

## 二、为什么 997a 是"适配版"

wuziwei 原版 `996-net-airoha-fix-ipv6-wed-and-bridge-smac.patch` 给
`airoha_ppe_foe_entry_prepare()` 增加了第 8 个参数 `bool is_bridge`。
而 Enceka 的 `998-10/11/12`（direct intra-BSS offload）系列以**原 7 参数原型**调用该函数。
无论补丁先后顺序如何，两者在函数签名上都互斥（调用点参数数量对不上会直接编译失败）。

本目录 `997a` 已去除签名变更：
- 保留核心：新增 `airoha_ppe_get_lan_smac_id()`、WDMA/GDM 出口 SMAC 选择逻辑、IPv6 路由
  表项的 UPDMEM 动态同步（`type >= PPE_PKT_TYPE_IPV6_ROUTE_3T` 触发）；
- `is_bridge` 判断简化为 `type != PPE_PKT_TYPE_BRIDGE`（桥接 IPv6 5 元组也会做 LAN SMAC
  解析——对 ZN504XG-D/HG5585F 这类多 GDM 板卡语义反而更正确）。

## 三、部署步骤（改动最小，共 2 处）

### 1. 把本目录 3 个补丁放进编译仓库

在 `tove95/Actions-OpenWrt-AN758X` 的 `sonic-fullcone` 分支新建目录 `patches-ipv6/`，
将 997a / 997b / 997c 三个 `.patch` 上传进去。

### 2. 在 diy-part2.sh 开头（`set -euo pipefail` 之后）加一段注入脚本

```bash
# ---------------------------------------------------------
# 0. IPv6 硬件卸载补丁：复制到 airoha 内核补丁目录，
#    OpenWrt 构建系统会在编译内核时按文件名顺序自动 quilt 应用
# ---------------------------------------------------------
if [ -d "$GITHUB_WORKSPACE/patches-ipv6" ] && [ -d "target/linux/airoha/patches-6.18" ]; then
  cp "$GITHUB_WORKSPACE"/patches-ipv6/*.patch target/linux/airoha/patches-6.18/
  echo "✅ 已注入 IPv6 硬件卸载补丁: $(ls "$GITHUB_WORKSPACE"/patches-ipv6/*.patch | wc -l) 个"
fi
```

> 放在 diy-part2.sh 开头即可——它运行于源码根目录（$BUILD_ROOT/openwrt），且远早于内核
> 编译；workflow 的步骤 2/4/5.5/6 都不会被影响。也可选择在 workflow 里新增独立步骤，效果相同。

### 3. 触发编译参数（无需改 workflow）

workflow 的 `build-ponwrt.yml` 中 branch 输入是自由文本：

| 输入 | 值 |
|------|-----|
| source | `fork`（→ REPO_URL 即 Enceka/ponwrt） |
| branch | `wifi/offload-fixes` |
| sonic_fullcone | `true`（保持默认） |
| soc / profile | 按机型 |

## 四、应用顺序与补丁编号

OpenWrt quilt 按文件名字典序应用补丁，最终顺序为：
`... → 996(wlan-rx fastpath) → 997a(IPv6 SMAC/UPDMEM) → 997b(PPE MTU/UPDMEM 同步) → 997c(WED SER) → 998-*(intra-BSS offload) → 999`
- 997a 依赖 931/932 已应用（两分支该部分一致）✓
- 997b 依赖 931 的 `VLAN_ETH_HLEN + 16` 行（Enceka 的 931 变体同样包含）✓
- 997c 与 Enceka 996 对 `airoha_wed.c` 的修改无函数重叠 ✓

## 五、编译失败时如何定位

1. 打开 Actions 日志，在内核构建阶段搜索 `FAILED` 或 `.rej`：
   `grep -E "Hunk.*(FAILED|fuzz)" -A3`（quilt 默认容许 ±3 行 fuzz）。
2. 若某个 997x 补丁 reject：临时删除该补丁重编定位影响面；
   reject 的 `.rej`/`.orig` 会留在 `build_dir/target-*/linux-airoha_*/linux-6.18/drivers/net/ethernet/airoha/`。
3. 语义层面的已知重叠（无冲突但需知晓）：
   - Enceka `998-11` 强制 intra-BSS IPv6 流的 `smac_id == 0xf`（保留原始源 MAC），
     与 997a 的动态 SMAC 选择是两条并存路径，互不影响；
   - Enceka `996-wlan-rx` 已处理 AN7581 LAN 侧 `AIROHA_FOE_IB2_FAST_PATH` 禁用，
     与 997a 的 SMAC/UPDMEM 修复不重叠，两者都需要。
