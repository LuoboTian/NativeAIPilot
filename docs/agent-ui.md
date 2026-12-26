# iPhone 页面操作与脱敏截图

仅用于显式开启 `DEBUG` 和 `NAP_DEVICE_QA` 的独立 iOS 测试构建。先按 [真机接入说明](agent.md) 启动 nap 和有线桥接。使用合成数据，保持 App 在前台且只有一个活动主窗口。

## 选择观察范围

选择一个经过审核的 UIKit 容器，背景不透明，并设置 `clipsToBounds = true`。授权范围包括容器中未被排除的标签文字、按钮标题、控件标识与可见像素。为敏感区域设置固定的 `accessibilityIdentifier`，在 `masked` 中列出，并确保该区域裁剪子视图。敏感信息不得写入节点 ID、revision、公开的标签或回调结果。

- 自动发现按钮、标签、纵向滚动容器和显式批准的单行输入框。未命名的节点按视图层级生成临时 ID，结构变化后重新查询。
- `inputs` 只放通过审核的非敏感测试输入框。密码框、带内容类型的输入框和多行文本框不可输入。输入框的内容不出现在页面树中，截图始终遮盖输入框。
- `back` 指定一个由业务实现返回逻辑的按钮。滚动改变 UIScrollView 的纵向偏移，点击和返回派发 touchUpInside，输入替换文本并派发 editingChanged。均为应用内语义操作，不模拟系统手势、键盘组合输入或系统授权弹窗。
- `allowCapture` 需核对具体窗口，默认不允许截图。权限和 revision 回调应为无副作用的同步读取。视图绑定或业务动作变化时递增 revision。界面离开授权范围时停止会话。

## Swift

在主线程创建会话。示例中的 `container`、`approvedWindow`、`canPerform` 和 `revision` 由宿主提供。只在 QA 构建中导入 PilotDebug。

```swift
let surface = PilotSurface(
    container: container, masked: ["private"], inputs: ["query"], back: "back",
    allowCapture: { [weak approvedWindow] in $0 === approvedWindow })
let session = PilotDebugSession(authorize: canPerform) { window in
    surface.page(in: window, revision: revision())
}
try await session.connect()
```

SwiftUI 可在页面模型中保留一个 `PilotLayout`，对已批准的视图使用 `.background(layout.anchor(node.id))`，在页面闭包中返回 `layout.page(in: window, revision: revision(), nodes: nodes)`。通过公开的 UIViewRepresentable 锚点测量窗口坐标，动作由宿主提供。可用 `PilotNode` 的 `operation` 初始化方法提供 input、scroll 和 back 回调。纯语义页面没有截图权限。若需要可截图区域，使用受控的 UIKit 容器。参见 [Swift 示例](../examples/AgentDemo/Demo.swift)。

## Objective-C

在 .m 中使用 `@import PilotDebug;`，宿主持有会话。两种语言共享同一套发现、动作、截图和协议实现。

```objc
__weak UIWindow *approved = container.window;
NAPPilotSurface *surface = [[NAPPilotSurface alloc]
    initWithContainer:container masked:[NSSet setWithObject:@"private"]
    inputs:[NSSet setWithObject:@"query"] back:@"back"
    allowCapture:^BOOL(UIWindow *window) { return window == approved; }];
self.session = [[NAPPilotDebugSession alloc] initWithSurface:surface
    authorize:canPerform revision:revision];
[self.session start];
```

完整调用见 [ObjectiveCDemo.m](../examples/AgentDemo/ObjectiveCDemo.m)。默认只读 Runtime 会话不开放页面能力。

## CLI 与 MCP

启动桥接时使用 `DEVICECTL_CHILD_NAP_SURFACE=swift` 或 `DEVICECTL_CHILD_NAP_SURFACE=objc` 选择示例。用桥接返回的完整会话 ID 替换 SESSION。所有操作还须有 ui.tree 权限。

| 方法 | 除 target 外的必填参数 | 返回或效果 |
| --- | --- | --- |
| ui.tree | 无 | 当前 snapshotId、revision、window 和 nodes |
| ui.wait | 至少一个精确选择条件 | 唯一匹配时返回新快照 |
| ui.click | snapshotId、nodeId | 可操作按钮 |
| ui.input | snapshotId、nodeId、text | 非空单行测试文本，最多 128 个 Unicode 标量，禁止控制字符 |
| ui.scroll | snapshotId、nodeId、direction | down 或 up，每次滚动视口高度的 90% |
| ui.back | snapshotId、nodeId | 已注册的返回按钮 |
| ui.screenshot | snapshotId | 当前快照对应的脱敏 PNG 与比例 |

```sh
nap ui.tree '{"target":"SESSION"}'
nap ui.screenshot '{"target":"SESSION","snapshotId":"CURRENT"}' | jq 'del(.png)'
nap ui.input '{"target":"SESSION","snapshotId":"CURRENT","nodeId":"query","text":"blue"}'
nap ui.wait '{"target":"SESSION","label":"Filter applied"}'
```

查看节点的 action、enabled 和 frame。坐标以窗口左上角为原点，单位为点，乘以 scale 得图像像素坐标。输入请使用合成数据，CLI 参数可能被终端历史记录。每次操作后获取新快照，核对页面或独立业务状态。旧快照会返回 staleSnapshot。重复 ID 返回 ambiguousNode。中心点被挡、方向到达边界或操作类型不符会返回 notActionable。收到 outcomeUnknown 时先重新观察，禁止自动重放。

## 截图边界

只渲染已审核容器。外部为黑色，遮盖区域扩展 2 点。窗口未授权返回 denied。未知视图、未裁剪的敏感区域、动画或可疑覆盖等导致无法确认时返回 unsafeCapture。宿主必须审核容器及其绘制内容，SDK 不对自绘像素做 OCR 或自动识别隐私。

CLI 的 png 为 Base64。MCP 返回文字元数据和 image/png 图片块。优先每点 1 像素，超限尝试 0.5，仍超过 128 KiB 返回 imageTooLarge。单张截图不进入历史快照。USB 长连接直接传输脱敏图片。[增量模式](agent-live.md)按需在内存保留一帧脱敏基线。显式选择文件桥时，桥接读取后删除 Mac 临时回复。设备端使用文件保护，下一条请求、会话结束或运行中约 10 秒后清理。挂起或强制退出可能延迟清理。接收端自行控制日志和图片留存。

## 真机复测

在已安装对应签名版本的原机运行 `python3 -u tests/agent_device.py --device "$NAP_DEVICE" --surface`。省略 --surface 同时运行完整 Swift 和 OC 回归。检查器使用 macOS CoreGraphics 在内存解码合成 PNG，核对控件实际颜色、遮盖区域和输出尺寸。
