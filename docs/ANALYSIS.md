# 技术分析：CarLife 画布为什么是 1354×666

> 对象：ICAS3 / SW S2995 / HMI HCN1.1.134，ID.6 X 中国版，1560×700 主屏
> 结论均来自车机现场读数与 `/vw/hmi` 反编译；标注 (S) 为实测/二进制证据。

## 1. 显示与内容区

`weston-info` 与 `LayerManagerControl get scene` (S)：

| 项 | 值 |
|---|---|
| 主屏输出 | 1560×700 |
| 左侧常驻侧栏 | x=0…194（195px） |
| 内容区 | x=195…1559，1365×700 |
| HMI 主面（JVM） | 1560×700 @ (0,0) |
| CarLife 面（carlife 进程） | 修改前 1354×666 |

## 2. HMI 侧的画布来源

### 2.1 视图与脚本

`viewhandler.jar` → `generated/de/vw/mib/appui/smartphoneintegration/internal/view/Cm_429C__0`
的 view name 是 `CARLIFE_MAIN`。其 Canvas 由脚本函数 #6 计算，入参写死在视图 class 里：

```
700, 1365, 580, 1029, 666, 1354, 2, 28, 576, 1025, 2, 2
```

全屏分支（第一个入参 == 0）输出：

```
view    = 1365 × 700
canvas  = 1354 × 666 @ (2, 28)
```

即：**顶部 28px、左侧 2px、右侧 9px、底部 6px**（28 + 666 + 6 = 700；2 + 1354 + 9 = 1365）。
CarPlay 的 `Cm_0409__0`（`CARPLAY_MAIN`）用同一套尺寸：`{2,171,2}` / `{2,62,28}`、`1354×666`。

### 2.2 分辨率来源

`MIBHMI-STD-HCN1.1.134-bin.jar` → `SmartPhoneIntegrationActivityImpl`：

```java
if (globalAslBoolean(2910102)) {              // 2910102 = CarLife 模型（ASLCarLifeListenerConstants）
    localHmiInt(2000000075) = localSkinInt(rbC);   // 666
    localHmiInt(2000000076) = localSkinInt(rbD);   // 1354
    event.int0 = width; event.int1 = height;
    triggerObserver(1076641894);              // SET_CANVAS_DIMENSION_FULL_SCREEN
    ...
}
if (globalAslBoolean(2910093)) {              // CarPlay 模型
    rbG / rbH → 1076641883                    // CarPlay 全屏
}
```

`rbC/rbD` 在皮肤编译产物 `SkinDatapoolUpdaterImpl.p()` 里写死（本车实际生效）：

```
rbC = 666, rbD = 1354     // CarLife 全屏
rbE = 576, rbF = 1025     // CarLife XL 卡片
rbG = 666, rbH = 1354     // CarPlay 全屏
```

事件 1076641894 由 `CarLifeEventHandler` 接收，写入 `CarLifeDatapool`；随后
`CarLifeRsiAccessor` 用 `getPixelDimsions` 的结果乘以画布尺寸创建 SPI `Resolution`
（本车 d2=d3=1.0，结果就是 1354×666），再经 SPI/KIPC 下发给 CarLife 引擎。
引擎按该分辨率创建 weston 面并通知手机。

### 2.3 画布位置与裁剪

`de.vw.mib.widgets.Canvas.validateDisplayableViewport`：

- displayable 的 dest 以 Canvas 的绝对矩形为基准**居中**；
- 超出视图/裁剪区的部分用 scissor 裁剪 dest 并同步裁 source —— **是裁掉，不是缩放**；
- 只有“displayable 尺寸 > canvas 尺寸”时才会走 aspect-fit 缩放。

因此 canvas 与 CarLife 分辨率一致时，画面严格 1:1；多出的部分被裁。

## 3. 为什么是 1354×666 / 34px

- 1354×666 是 Apple CarPlay 机型表里 ID.4 X / ID.6 CROZZ 的 CarPlay 画布尺寸；VW 把这块“CarPlay 画布”复用到 CarLife。
- 屏是 1560×700，左侧 195px 侧栏 + 1354 宽画布 + 9px 右侧余量；高度 28px 顶部 + 666 + 6px 底部。
- 用户看到的“34px”= 700−666；实际分布是 **顶部 28 + 底部 6**。
- 顶部 28px 里是 HMI 的“下拉页面入口”抓手；它不占 CarLife 的内容，但 CarLife 画布被固定在这个尺寸，所以看起来被占用。

## 4. 只影响 CarLife 的证据

对全部 HMI jar（`MIBHMI-STD`、`MIBHMI-DSI`、`MIBHMI-SPI`、`MIBTestDebug` + 皮肤 `viewhandler.jar`）做字段引用扫描：

- `rbC`/`rbD` 的读取者只有 `SmartPhoneIntegrationActivityImpl`，位于 `2910102` 分支；
  `2910102` 定义于 `ASLCarLifeListenerConstants` / `CarLifeModelInformer`。
- CarPlay 走 `2910093` 分支，用 `rbG/rbH`（未改）和 `Cm_0409`（未改）。
- Android Auto / MirrorLink 有各自的画布字段和视图，均未改。
- 运行时面由各自引擎/进程创建；CarLife 面属于 `carlife` 进程，CarPlay 另有自己的会话与面。

因此本补丁功能上**只对 CarLife 生效**；替换的虽是与全 HMI 共享的 `viewhandler.jar`，但改动的常量只有 CarLife 路径会读。

## 5. 宽度取舍（实测迭代）

| 方案 | 结果 |
|---|---|
| 1354×700 | 上下留白清零；左 2px / 右 9px 白色留白 |
| 1365×700 | **CarLife 不接受奇数宽**（引擎/手机侧约束） |
| 1364×700 | 偶数、可接受；但左侧 1px 空隙露出 HMI 背景 `#363636`，视觉上是黑缝 |
| **1366×700（左裁）** | 画布比内容区多 1px，HMI 裁掉最左 1px（`source x=1`）；可见区域 195…1560 严格 1:1，无黑缝、无白边 |
| 1366×700（右裁） | 画布 x=0，右侧 1px 出屏；同样 1:1、无黑缝（未采用，保留为备选） |

最终采用 **1366×700 + 画布 x=-1**：右侧贴边，左侧多出的 1px 被 HMI 裁掉（实测 `source x=1`），
代价是 CarLife 最左一列不可见，但没有任何黑缝或缩放。

## 6. 关键文件/符号索引

| 内容 | 位置 |
|---|---|
| 皮肤视图 | `viewhandler.jar` → `generated/de/vw/mib/appui/smartphoneintegration/internal/view/Cm_429C__0` |
| 皮肤常量 | `viewhandler.jar` → `generated/de/vw/mib/skin/internal/SkinDatapoolUpdaterImpl` |
| 分辨率事件 | `SmartPhoneIntegrationActivityImpl`，事件 `1076641894`（CarLife） |
| 事件接收 | `de/vw/mib/asl/internal/rsi/carlife/CarLifeEventHandler` |
| SPI 分辨率创建 | `CarLifeRsiAccessor` → `createResolution` |
| 画布裁剪逻辑 | `de/vw/mib/widgets/Canvas.validateDisplayableViewport` |
