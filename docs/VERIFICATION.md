# 验证记录

> 日期：2026-11-26 ｜ 车机：ICAS3 / SW S2995 / HMI HCN1.1.134 ｜ 屏：1560×700
> 本页记录实际做过的检查与结果；未做过的项明确列为限制。

## 1. 本地 HMI bench（不接车）

使用 `icas3-hmi-bench`（QEMU ARM64 + 本车同版本 root/HMI 镜像，只读挂载）验证补丁 jar 不会破坏 HMI 启动：

| 项 | 结果 |
|---|---|
| 注入方式 | initramfs 内绑定挂载覆盖 `/vw/hmi/Resources/skin1/viewhandler.jar` |
| 绑定确认 | `PATCHED_VIEWHANDLER_BOUND=10419964`（补丁 jar 大小；原 10,614,109） |
| 皮肤加载 | `send STARTUP_SKIN_READY`，无 `ClassFormatError` / `NoClassDefFoundError` |
| 界面渲染 | 原厂欢迎页、主页正常显示（`evidence/bench-welcome-patched.png`、`evidence/bench-home-patched.png`） |
| 输入 | 通过 bench 指针通道点击“使用离线账号”，页面切换正常 |
| 稳定性 | 连续运行 300s 以上无崩溃，超时后干净退出（`hmi_exit_status=143`） |

限制：bench 没有真实 CarLife 会话，只证明“HMI 能带补丁启动并渲染”，未覆盖 CarLife 画面。

## 2. 实车迭代（2026-11-26）

每次均为：替换 `/vw/hmi/Resources/skin1/viewhandler.jar` → 重启 → 连 CarLife → 读场景/分辨率。

### 2.1 第一版：只改高度（1354×700）

- `rbC=700`，画布 `1354×700 @ (2,0)`
- 场景：`original 1354×700`，dest `(197,0,1354,700)`
- 结果：上下白边消失；左侧 2px、右侧 9px 仍在。
- 结论：继续把宽度也改到 1365。

### 2.2 第二版：1365×700

- `rbD=1365`，画布 `1365×700 @ (0,0)`
- 场景：`original 1365×700`，dest `(195,0,1365,700)`；分辨率 `1365×700`
- 结果：左右白边消失；但用户实测 **CarLife 不接受奇数宽度 1365**，不能作为最终方案。
- 截图（满宽视觉参考）：`evidence/on-car-1365x700-fullwidth.png`

### 2.3 第三版：1364×700（左侧留 1px）

- `rbD=1364`，画布 `1364×700 @ (1,0)`
- 场景：`original 1364×700`，dest `(196,0,1364,700)`
- 结果：左右无白边，但 x=195 露出 1px HMI 背景（`#363636`，视觉上是黑缝），被否决。
- 截图已按审核要求从仓库移除。

### 2.4 最终版：1366×700（HMI 裁左侧 1px）

- `rbD=1366`，画布 `1366×700 @ (-1,0)`
- 场景（实测）：

```
original size       1366 x 700
destination region  x=195, y=0, w=1365, h=700
source region       x=1,   y=0, w=1365, h=700
```

- 分辨率：

```
canvasWidthInPx  1366
canvasHeightInPx 700
availresCL       1366 x 700
```

- 结果：无黑缝、无白边、无缩放；可见区域 195…1560 与 CarLife 画面 1:1（最左 1px 被 HMI 裁掉）。
- 截图：最终版切到投屏时未能抓到干净截图（采集时 `screenOwner=native`，画面为黑）；
  几何以上面的场景读数为准。

## 3. 构建可复现性

```sh
python src/patch_viewhandler.py --input viewhandler.jar --output build/viewhandler.carlife1366x700.jar
```

| 项 | SHA-256 | 字节 |
|---|---|---|
| 输入（本车基线） | `283ed23a372531d1d2274d459e14b096474dbb717f4a618791bb38148c396460` | 10,614,109 |
| 输出 | `385dbfaf7067ef6ec5c4851cde111beaece70a79d29eab01c3689dde7f80eede` | 10,419,968 |

工具校验：2838 个 entry 中只有两个 class 变化，无签名文件；输出 zip 完整性通过。
新工具同时生成 `build/patch-manifest.env`（BASELINE/PATCHED 的 SHA-256 与字节数），供 apply/rollback 校验。

## 4. 审核意见修复验证（2026-11-28，public-pending）

| 意见 | 修改 | 本地验证 |
|---|---|---|
| P1 apply 未核对待安装文件与当前基线 | `apply.sh` 读取 `patch-manifest.env`：先校验补丁 jar 的 SHA-256/大小 == `PATCHED_*`，再校验当前 `viewhandler.jar` == `BASELINE_*`；任一不符即拒绝 | 已在 MSYS2 模拟 `/lge`、`/vw` 下做端到端测试（apply、OTA 拒绝等见第 5 节） |
| P1 旧备份跨升级继续使用 | 备份命名 `viewhandler.jar.orig.<BASELINE_SHA256>`，复用前校验 SHA；`rollback.sh` 只认 manifest 基线，当前 jar 不是补丁版/基线版（如 OTA 后）时拒绝 | 同上；旧备份迁移另见第 5 节 |
| P2 verify 未真正判定 | `verify.sh` 分别校验：已安装 jar 的 SHA、`availresCL == 1366×700`、场景中 CarLife 面 `original 1366×700 / dest 195,0,1365,700 / source 1,0,1365,700`；任一失败 `VERIFY_FAILED` 并退出 1 | awk 解析与完整通过/失败路径已在模拟环境测试（第 5 节） |
| P2 构建依赖条目顺序 | 改为校验“变化集合 == {两个 class} 且数量 == 2”，并校验输出条目列表与输入一致；不再比较列表顺序 | **已测**：把两个 class 在 jar 中交换顺序后重新构建成功，仍只有两个 class 变化；缺 class、条目重名的 jar 均被拒绝（exit 2） |

构建输出 SHA-256 未变：`385dbfaf7067ef6ec5c4851cde111beaece70a79d29eab01c3689dde7f80eede`（10,419,968 B）。

## 5. 第二轮审核修复（2026-11-28，public-pending）

| 意见 | 修改 | 验证 |
|---|---|---|
| P1 旧版备份无法用于新版回滚 | `apply.sh` 在“已安装补丁但新格式备份缺失”时校验旧 `viewhandler.jar.orig`：SHA 匹配基线才原子迁移为新命名；不匹配或不存在则报错并给出恢复说明（不再只警告后成功退出）。`rollback.sh` 同样识别旧备份并校验/迁移；无可用备份直接报错 | **已测**：legacy 匹配→迁移、错配→拒绝、无备份→报错；详见 `evidence/shell-tests.txt` |
| P2 manifest 缺失时验收仍可能通过 | `verify.sh` 把 manifest 缺失、字段无效、jar 不可读、hash 不符都记为 FAIL；只有全部通过才 `VERIFY_OK` / exit 0 | **已测**：manifest 缺失、分辨率错、场景错均 `VERIFY_FAILED` + exit 1；恢复后 `VERIFY_OK`，详见同文件 |

按用户要求移除：`evidence/on-car-1364x700-leftgap.png`（带地图的截图）与仓库根 `AGENTS.md`。

## 6. 未覆盖 / 限制

- 最终 1366×700 版本**没有**一张干净的车机投屏截图（采集时车机在 native 页）。
- 未验证长时间运行、反复切换 CarLife/CarPlay、CarPlay/Android Auto/MirrorLink 的回归。
- 未验证其他车型、地区、固件版本、其他屏幕分辨率。
- 顶部下拉抓手仍存在（浮层，不占高度），本补丁未处理。
- `apply.sh`/`rollback.sh`/`verify.sh` 已在 MSYS2 模拟 `/lge`、`/vw` 下做端到端测试（13/13 通过，`sh -n` 通过）；尚未在真实车机 busybox 上执行，测试中的 `sync` 为 no-op、`sha256sum` 由 certutil 代算。

