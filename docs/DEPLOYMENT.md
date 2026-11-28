# 部署、验收与回滚

> 适用：ICAS3 / SW S2995 / HMI HCN1.1.134，1560×700 屏。
> 关键前提：能通过 SSH 以 root 登录车机，并能在出问题时恢复 `/vw/hmi/Resources/skin1/viewhandler.jar`。

## 1. 取原版并构建

```sh
scp -O id6x:/vw/hmi/Resources/skin1/viewhandler.jar .
python src/patch_viewhandler.py --input viewhandler.jar \
  --output build/viewhandler.carlife1366x700.jar
```

输出：

- `build/viewhandler.carlife1366x700.jar`：补丁 jar
- `build/patch-manifest.env`：基线与补丁 jar 的 SHA-256/大小，供 apply/rollback 校验

本车基线：`283ed23a372531d1d2274d459e14b096474dbb717f4a618791bb38148c396460`（10,614,109 B）
期望输出：`385dbfaf7067ef6ec5c4851cde111beaece70a79d29eab01c3689dde7f80eede`（10,419,968 B）

只校验、不生成：

```sh
python src/patch_viewhandler.py --input viewhandler.jar --check
```

如果输入不是本固件的字节码模式，工具会报错退出，不会生成半成品；它还会拒绝条目重名、
缺失 class、或改动集合不是恰好这两个 class 的输入。

## 2. 上车部署

```sh
ssh id6x 'mkdir -p /lge/app_rw/hmi-carlife-full'
scp -O build/viewhandler.carlife1366x700.jar build/patch-manifest.env \
    scripts/apply.sh scripts/rollback.sh scripts/verify.sh \
    id6x:/lge/app_rw/hmi-carlife-full/

ssh id6x 'cd /lge/app_rw/hmi-carlife-full && sh apply.sh && reboot'
```

`apply.sh` 的校验与安装顺序：

1. 读取 `patch-manifest.env`，校验字段格式；
2. 校验待安装 jar 的 SHA-256 与大小 == manifest 的 `PATCHED_*`（上传不完整/放错文件会被拒绝）；
3. 校验当前车机 `viewhandler.jar` 的 SHA-256 与大小 == manifest 的 `BASELINE_*`
   （OTA 或基线变化会拒绝，不会把不兼容的 jar 装上去）；
4. 备份命名为 `viewhandler.jar.orig.<BASELINE_SHA256>`；若已存在则校验其 SHA 后才复用，
   旧基线的备份不会因文件名相同被沿用；
5. 若补丁已安装但新格式备份缺失：校验旧版 `viewhandler.jar.orig` 的 SHA-256，
   匹配基线才迁移为新命名；不匹配或不存在则**报错并给出恢复说明**，不再只警告后成功退出；
6. 写入临时文件、校验 SHA、原子 `mv` 替换（不截断运行中 JVM 可能仍在读取的旧 inode）；
7. `sync` 并提示重启。

已安装同一补丁且备份可用时返回 `ALREADY_PATCHED`（不重复替换）。

## 3. 验收

CarLife 已连接并切到手机投屏后：

```sh
ssh id6x 'cd /lge/app_rw/hmi-carlife-full && sh verify.sh'
```

`verify.sh` 逐项比较，任一不符即返回非零：

1. manifest 存在且字段有效、已安装 `viewhandler.jar` 可读，且 SHA-256 == manifest 的 `PATCHED_SHA256`
   （manifest 缺失、字段无效或 jar 不可读都算失败）；
2. `/smartphoneintegration/resolutions/` 中 `availresCL` 的宽高 == `1366×700`；
3. weston 场景中 CarLife 面：`original 1366×700`、`dest x=195, y=0, w=1365, h=700`、
   `source x=1, y=0, w=1365, h=700`。

全部通过时输出 `VERIFY_OK` 并退出 0；否则输出 `VERIFY_FAILED` 并退出 1。

## 4. 回滚

```sh
ssh id6x 'cd /lge/app_rw/hmi-carlife-full && sh rollback.sh && reboot'
```

`rollback.sh`：

- 只使用与 manifest 基线对应的 `viewhandler.jar.orig.<BASELINE_SHA256>`，并校验其 SHA；
- 新格式备份缺失但旧版 `viewhandler.jar.orig` 存在时，先校验其 SHA；匹配基线才迁移并恢复，
  不匹配则拒绝并提示从固件镜像或已知良好副本恢复；
- 没有可用备份时**报错**并给出恢复说明，不会静默继续；
- 当前 jar 既不是补丁版也不是基线版（例如 OTA 之后）时**拒绝**，避免把旧固件 JAR 恢复到新固件；
- 用临时文件 + 校验 + 原子 `mv` 恢复。

最坏情况：HMI 无法启动（黑屏）。SSH 守护进程独立于 HMI，仍可登录；恢复备份后重启即可。

## 5. 风险与边界

| 风险 | 说明 / 处理 |
|---|---|
| HMI watchdog | 原厂 HMI 带 watchdog/失败处理，坏 jar 可能触发重启；先在可回退状态验证，保留 SSH、备份与回滚脚本 |
| 运行中替换 | 脚本用临时文件 + 校验 + 原子 `mv`，不覆盖运行中的旧 inode；仍建议在停车、可重启时操作 |
| OTA / 基线变化 | 当前 jar 不再等于 manifest 基线时 apply 拒绝；从新基线重新构建会生成新 manifest 与新备份，旧备份不会被 rollback 使用 |
| 上传不完整/放错文件 | apply 先校验补丁 jar 的 SHA-256/大小；不匹配即拒绝 |
| 1px 裁剪 | 1366 宽比内容区多 1px，HMI 裁掉 CarLife 最左一列；可见区域仍 1:1 |
| 顶部抓手 | 约 100×10px 的下拉抓手仍浮在最上层，不占高度；本补丁不移除它 |
| 其他技术 | CarPlay / Android Auto / MirrorLink 未改；不要顺手改 `rbG/rbH`、`Cm_0409` 等 |
| 适配范围 | 只验证 S2995 / HCN1.1.134 / 1560×700；其他车型、地区、分辨率未验证 |
