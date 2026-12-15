# ICAS3 CarLife 全屏（1366×700）

[简体中文](#简体中文) | [English](#english)

在 **ICAS3 / HMI HCN1.1.134（SW S2995，ID.6 X 中国版）** 上，把 CarLife 投屏画布从 `1354×666`（顶部 28px + 底部 6px + 左右留白）改成 `1366×700`，让 CarLife 铺满 `195…1560` 的内容区；CarLife 引擎接受 `1366×700`，HMI 裁掉最左 1px，可见区域严格 1:1。

**状态：2026-11-26 实车验证通过**（场景读数 + 截图见 [evidence](evidence/)）。

## 简体中文

### 效果

| 项 | 修改前 | 修改后 |
|---|---|---|
| CarLife 画布 | 1354×666 @ (2,28) | **1366×700 @ (-1,0)** |
| 下发分辨率 | 1354×666 | **1366×700**（`availresCL` 同值） |
| 顶部/底部 | 28px / 6px 留白 | **0 / 0** |
| 左侧/右侧 | 2px / 9px 留白 | **0 / 0**（HMI 裁掉最左 1px，source 从 1 开始） |
| 缩放 | 无 | **无**，source 与可见 dest 均为 1365，1:1 |

左侧 195px 是 HMI 常驻侧栏，不属于 CarLife 画布，未改动。

### 为什么是 1366（而不是 1365/1364）

- 内容区是 1365 宽，但 **CarLife 只接受偶数分辨率**：1365 会被拒绝；
- 1364 虽然偶数，但会在左侧留下 1px 空隙（HMI 背景 `#363636`，视觉上是黑缝）；
- 1366 让画布比内容区多 1px，由 HMI 视图裁掉最左 1px（实测 `source x=1`），**既无黑缝也不缩放**。

### 原理

HMI 皮肤 `viewhandler.jar` 里只有两个 class 需要改：

| 类 | 方法 | 改动 |
|---|---|---|
| `generated/de/vw/mib/skin/internal/SkinDatapoolUpdaterImpl` | `p()` | `rbC 666→700`、`rbD 1354→1366`（下发给 CarLife 的分辨率） |
| `generated/de/vw/mib/appui/smartphoneintegration/internal/view/Cm_429C__0` | `initNodeWidgets` | 画布 `666×1354 @ (2,28)` → `700×1366 @ (-1,0)` |

- 分辨率链路：`rbC/rbD` → `SmartPhoneIntegrationActivityImpl` → 事件 `1076641894` → `CarLifeDatapool` → SPI `Resolution` → CarLife 引擎。
- 画布位置：`Canvas` 把 displayable 居中放进画布边界；超出视图时由 scissor 裁掉（不是压缩）。
- **只影响 CarLife**：`rbC/rbD` 的读取者只有 `SmartPhoneIntegrationActivityImpl` 的 `2910102` 分支（`ASLCarLifeListenerConstants`）；CarPlay 用 `rbG/rbH` + `Cm_0409`，Android Auto / MirrorLink 各有自己的画布，均未改动。

### 构建（仓库不含厂商二进制）

需要 Python 3.8+（在 3.12 上实测），并自己从车机取出原始 `viewhandler.jar`：

```sh
scp -O id6x:/vw/hmi/Resources/skin1/viewhandler.jar .
python src/patch_viewhandler.py \
  --input viewhandler.jar \
  --output build/viewhandler.carlife1366x700.jar
```

本车基线（安装前车机上的 `viewhandler.jar`，与 `icas3-agl-auto-day-night` 记录的实车候选一致）：

- 输入 `sha256 283ed23a372531d1d2274d459e14b096474dbb717f4a618791bb38148c396460`（10,614,109 B）
- 输出 `sha256 385dbfaf7067ef6ec5c4851cde111beaece70a79d29eab01c3689dde7f80eede`（10,419,968 B）

工具会校验两个 class 的字节码模式；不匹配（换固件/换基线）会拒绝生成，不会盲改。
同时生成 `build/patch-manifest.env`，记录基线与补丁 jar 的 SHA-256/大小；**部署时必须连同它一起上传**，
`apply.sh` / `rollback.sh` 用它校验基线，避免上传不完整、放错文件或 OTA 后仍安装旧补丁。
`--check` 只校验不写文件；`--expect-input-sha256` 可锁定基线。

### 部署、验收、回滚

```sh
# 上传（jar + manifest + 脚本）
ssh id6x 'mkdir -p /lge/app_rw/hmi-carlife-full'
scp -O build/viewhandler.carlife1366x700.jar build/patch-manifest.env \
    scripts/apply.sh scripts/rollback.sh scripts/verify.sh \
    id6x:/lge/app_rw/hmi-carlife-full/

# 安装：校验清单/当前基线，按基线 SHA 备份，原子替换；成功后重启
ssh id6x 'cd /lge/app_rw/hmi-carlife-full && sh apply.sh && reboot'

# CarLife 已连接并切到投屏后验收（逐项比较，任一不符返回非零）
ssh id6x 'cd /lge/app_rw/hmi-carlife-full && sh verify.sh'

# 回滚（拒绝把旧基线备份恢复到新固件上）
ssh id6x 'cd /lge/app_rw/hmi-carlife-full && sh rollback.sh && reboot'
```

旧版把备份存成 `viewhandler.jar.orig`；`apply.sh`/`rollback.sh` 会先校验它的 SHA，
匹配基线才迁移为新命名，不匹配或缺失会直接报错并给出恢复说明。
`verify.sh` 要求 manifest 存在且字段有效；manifest 缺失、字段无效、jar 不可读或 hash 不符都判失败。

验收预期：

```
LayerManagerControl get scene:
  original size       1366 x 700
  destination region  x=195, y=0, w=1365, h=700
  source region       x=1,   y=0, w=1365, h=700

rsi-send get /smartphoneintegration/resolutions/:
  canvasWidthInPx  1366
  canvasHeightInPx 700
  availresCL       1366 x 700
```

### 范围与限制

- 只验证了 **S2995 / HCN1.1.134 / 1560×700 屏**；其他车型、地区、固件版本未验证。
- 本车基线 jar 里已包含 `icas3-agl-auto-day-night` 的修改；本补丁只替换上述两个 class，其余 entry 原样保留。换基线后若字节码模式不同，工具会拒绝，需要重新分析。
- 固件 OTA 后当前 jar 不再等于 manifest 记录的基线，`apply.sh` 会拒绝安装；需要从新基线重新构建（生成新的 manifest 和按基线命名的备份）。旧备份不会被 `rollback.sh` 用在新固件上。
- 顶部居中的“下拉抓手”（约 100×10px）仍浮在最上层，作为下拉入口保留，**不占高度**；本补丁不隐藏它。
- 左侧 1px 是 HMI 主动裁掉（source 从 1 开始），不是黑缝；CarLife 最左一列不可见。
- HMI 带 watchdog/失败处理：坏 jar 可能导致 HMI 启动失败或重启。请保留 SSH 通道、备份与回滚脚本；首次上车先在可回退的停机状态下进行。

### 文档与证据

- [技术分析](docs/ANALYSIS.md)
- [部署与回滚](docs/DEPLOYMENT.md)
- [验证记录](docs/VERIFICATION.md)
- [evidence](evidence/)：bench 截图、实车截图、场景读数

## English

Full-screen CarLife for the Chinese VW ICAS3 head unit (HMI HCN1.1.134, SW S2995, 1560×700 display).

The HMI reserves a `1354×666` canvas at `(2,28)` for CarLife, i.e. 28 px at the top, 6 px at the bottom and 2/9 px at the sides. This patch changes two constants in the skin's `viewhandler.jar`:

- `SkinDatapoolUpdaterImpl.p()`: `rbC 666→700`, `rbD 1354→1366` (the resolution advertised to the CarLife engine);
- `Cm_429C__0.initNodeWidgets` (`CARLIFE_MAIN`): canvas `666×1354 @ (2,28)` → `700×1366 @ (-1,0)`.

CarLife accepts only even widths: 1365 is rejected and 1364 leaves a 1 px dark gap on the left. With 1366 the HMI clips the leftmost pixel (`source x=1`), so the visible area `195…1560` is 1:1 with no blank border and no scaling.

Scope: **CarLife only**. CarPlay (`rbG/rbH`, `Cm_0409`), Android Auto and MirrorLink are untouched. No vendor binaries are included; build from your own `viewhandler.jar` with `src/patch_viewhandler.py`. The build also emits `patch-manifest.env`; `apply.sh`/`rollback.sh` verify the baseline and patched hashes before touching the HMI jar, and backups are keyed by the baseline SHA. Verified on the car on 2026-11-26; see [docs/VERIFICATION.md](docs/VERIFICATION.md).

## 赞赏支持

如果这个项目对你有帮助，欢迎用微信扫码赞赏。谢谢支持！

<img src="docs/assets/wechat-reward.png" width="420" alt="微信赞赏码">
