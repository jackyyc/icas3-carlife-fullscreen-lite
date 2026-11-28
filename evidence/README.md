# Evidence

| 文件 | 内容 | 状态 |
|---|---|---|
| `bench-welcome-patched.png` | HMI bench（QEMU）加载补丁 jar 后的原厂欢迎页 | 2026-11-26，已通过 |
| `bench-home-patched.png` | 同一轮 bench 的原厂主页 | 2026-11-26，已通过 |
| `on-car-1365x700-fullwidth.png` | 1365×700 中间版本：左右白边已消失；**CarLife 不接受奇数宽，未采用** | 视觉参考，非最终版 |
| `scene-1366-left.txt` | 最终 1366×700（左裁 1px）版本的场景/分辨率读数 | 最终版，实车只读采集 |
| `bench-log-excerpt.txt` | bench 启动日志中与补丁注入/皮肤加载相关的行 | 2026-11-26 |
| `patch-tool-tests.txt` | 构建工具测试：标准构建、条目顺序交换、缺 class/重名拒绝 | 2026-11-28 |
| `shell-tests.txt` | apply/rollback/verify 在 MSYS2 模拟 `/lge`、`/vw` 下的端到端测试（13/13） | 2026-11-28 |

最终 1366×700 版本切到 CarLife 投屏时没有抓到干净截图（采集时 `screenOwner=native`，画面为黑）；
其几何以 `scene-1366-left.txt` 为准。1365/1364 两张图仅用于展示迭代过程。
