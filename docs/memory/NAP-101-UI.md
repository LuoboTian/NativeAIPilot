# NAP-101-T04 与 T05 页面操作及截图验收

2026-12-26 在原 iPhone 15 Plus（iOS 18.5）上验证。沿用开发签名，经 USB 启动独立 AgentDemo 的合成页面。未运行模拟器，未操作业务 App 或用户账户。

## 页面发现和操作

Swift 和 Objective-C 分别创建 PilotSurface 和 NAPPilotSurface，指向同一个合成 UIKit 面板。两个入口分别通过 CLI 与 MCP 运行相同的断言。

- 自动发现无标识标题、按钮、批准输入框和滚动列表。页面返回窗口坐标和动作。普通输入框只返回空标签。密码框即使误列进批准集合也不可输入。敏感标签和密码内容未出现在树里。
- 灰色遮挡层不拦截触摸，覆盖的按钮仍被标为禁用，点击返回 notActionable。同一页面出现重复标识时返回 ambiguousNode。
- 输入合成文本后标题更新，滚动后第 0 行消失、第 3 行可见，回滚后第 0 行重新可见。点击确认、激活返回按钮后分别验证标题变化。每次重放旧操作返回 staleSnapshot。
- SwiftUI 使用宿主注册的语义和布局锚点。真机读到编辑按钮的非零宽度。未授权 SwiftUI 截图时返回 denied。

## 脱敏截图

- 两个入口各检查输入前后两张 PNG，覆盖 CLI Base64 和 MCP 图片块，尺寸均为 430 × 932 像素，scale 为 1。输入前为 18,754 字节，输入后为 18,599 字节。检查器在内存中解码，未保留图片。
- 按节点窗口坐标确认按钮像素为蓝色，容器外采样点为黑色。逐像素检查输入框、密码框及指定敏感标签，整个区域均为黑色。已失效页面快照不能用于截图。
- 窗口拒绝授权返回 denied，存在未分类的 UIImageView 时返回 unsafeCapture，两个响应均无图像。
- PNG 上限 128 KiB，先尝试原点数分辨率，再尝试 0.5 倍。本轮合成图片无需降采样。未触发超限拒绝分支。文件清理策略和接收端留存边界见 [接入说明](../agent-ui.md)。

## 验证入口

完整回归使用下列命令。只测页面用例时增加 --surface 参数。

```sh
python3 -u tests/agent_device.py --device "$NAP_DEVICE"
```

- [页面用例](../../tests/agent_surface.py) 和 [像素检查](../../tests/CheckCapture.swift)
- 本机构建目录保留文本日志 `.build/nap101-ui-regression.log`。QA Debug 动态库 SHA-256 前 16 位为 `5f50701e360fef80`，设备 Release 主程序为 `a006d76f874bb2ee`。
- 通过签名检查。QA 包可检出新增标记，普通设备 Debug 和显式开启 NAP_DEVICE_QA 的 Release 未检出。Rust 三项测试、格式和 Clippy 通过。文档中的 Swift 与 Objective-C 入口都通过 iPhoneOS SDK 编译器检查。

完整真机回归于 09:58 至 10:07（北京时间）结束，退出码 0。Swift 混合模型和 Objective-C 模型分别完成 10 轮，均为 MCP 5 轮、CLI 5 轮。枚举关联值、差异、撤销恢复、异常 getter、权限、UIKit 操作、会话失效、重启及桥接进程断开均通过。本轮未重复物理拔线，记录见 [T06](NAP-102.md#usb)。

## 有线 MCP 耗时

同一签名产物额外运行 5 轮。每轮从常驻 MCP 客户端读取树、取图、点击 confirm、等待唯一标题 Confirmed、执行 back。每次调用在写入前启动单调计时器，读取完整 JSON 回复后停止。点击确认时间为每轮点击及随后等待标题的总耗时，取 5 轮中位数。

| 阶段 | 中位耗时 |
| --- | ---: |
| ui.tree | 1.265 秒 |
| ui.screenshot | 1.289 秒 |
| ui.click | 1.318 秒 |
| ui.wait | 1.260 秒 |
| 点击至确认标题 | 2.578 秒 |
| ui.back | 1.250 秒 |

仅代表这台设备、本机 devicectl 文件桥和合成页面，不含模型推理、语音或会话启动时间。原始数字保存在本机 `.build/nap101-latency.log`。测量后撤销测试会话。
