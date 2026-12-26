# 跨 SDK 故障诊断

同样是切号后仍显示旧画面，修复方法可能不同。[ModuleDemo](../examples/ModuleDemo/README.md) 用两种故障演示如何缩小排查范围。SwiftUI 和 Objective-C/UIKit 使用同一套 CLI、MCP 和检查步骤。

| 从重置状态触发 | 两张快照之间观察到的事实 | 建议先检查 | 修复后应验证 |
| --- | --- | --- | --- |
| 模拟缓存故障 | `cache.reused`，缓存命中增加，网络请求未增加，推荐代次仍旧 | 缓存键和失效条件 | 请求增加一次，缓存、推荐和播放器追上当前代次 |
| 播放器漏更新 | `player.skipped`，缓存和推荐代次已更新，播放器代次未变 | 播放器消费更新的条件 | 仅播放器代次变化，网络请求数保持不变 |

## 从已有 QA 会话查询

在同一开发版本构建 App 和 Mac 主机。先按 [示例说明](../examples/ModuleDemo/README.md) 在原生 QA 包启动 `swift` 或 `objc` 会话。用 `nap target.list` 选择准确的会话 ID，设为环境变量 SESSION。以下示例在 Mac 端用 Python 连接 CLI，两次快照之间只点击一次「播放器漏更新」。请先在手机上重置。此操作只适用于示例。

```sh
python3 - "$SESSION" <<'PYTHON'
import json, subprocess, sys
def call(method, **args):
    payload = json.dumps(dict(target=sys.argv[1], **args))
    result = subprocess.run(["nap", method, payload], capture_output=True)
    if result.returncode:
        raise SystemExit(method + " failed")
    return json.loads(result.stdout)

before = call("state.snapshot")["snapshotId"]
call("ui.batch", steps=[{"when": "全部同步", "action": "ui.click",
                          "nodeId": "simulateStalePlayer", "expect": "播放器未同步"}])
after = call("state.snapshot")["snapshotId"]
trace = call("modules.trace", beforeId=before, afterId=after)
for key in ("coverage", "events", "changed", "added", "removed", "modulesWithoutEvents", "reviewModules"):
    print(key, trace[key])
PYTHON
```

在只读接入中，也可以由测试人员在两次快照间手动操作。直接调用 `nap modules.trace '{"target":"SESSION","beforeId":"BEFORE","afterId":"AFTER"}'` 时替换三个占位符。MCP 调用使用相同参数。两个快照 ID 来自 `state.snapshot`，不能使用 UI 快照。状态快照本身包含授权值，诊断结果仅列出字段名和事件。上例只向终端输出诊断内容，省略了传输层标识。

## 让自己的 SDK 上报事件

先按 [多模块注册示例](../examples/ModuleDemo/README.md) 创建只读会话。给现有授权集合加上 `modules.trace`，同时保留 `modules.list`、`runtime.inspect`、`runtime.read`、`state.read`、`state.snapshot`、`state.diff`。不需要授权 UI。先取第一张状态快照，再开始操作。在主线程将同一个随机 UUID 传给此次操作的各模块。每次新操作单独生成 UUID，不复用账户、请求或设备标识。

Swift 在实际发生相应动作时调用 [PilotDebugSession](../sdk/ios/PilotDebug/PilotDebug.swift)。

```swift
let flow = UUID()
session.record(module: "cache", event: .reused, correlation: flow)
session.record(module: "feed", event: .updated, correlation: flow)
```

Objective-C 在 [NAPPilotDebugSession](../sdk/ios/PilotDebug/ObjectiveC.swift) 上使用同样的四种事件类型。

```objc
NSUUID *flow = [NSUUID UUID];
[session recordModule:@"feed" event:NAPPilotModuleEventUpdated correlation:flow];
[session recordModule:@"player" event:NAPPilotModuleEventSkipped correlation:flow];
```

只允许登记模块的 `updated`、`reused`、`skipped` 和 `failed`。没有正文、参数字典或异常字符串。未配对、未授权、未取起始快照、窗口失效或模块不可见时，记录返回 false。建议在 QA 适配器中弱引用会话。Swift 与 OC 的接入见 [ModuleDemo.swift](../examples/ModuleDemo/ModuleDemo.swift) 和 [OCPanel.m](../examples/ModuleDemo/OCPanel.m)。

## 如何判断证据是否充分

`events` 按主线程收到的顺序列出，事件只包含模块、类型和本次查询从 1 开始的 `flow`。同一操作的回调可以交错，跨查询的编号没有可比性。SDK 不导出原始 UUID。用 `changed`、`added`、`removed` 核对首尾字段名，另用 `state.verify` 断言具体期望。

| coverage | 含义 |
| --- | --- |
| observed | 有事件，所有发生字段变化的模块都至少记录了一条事件。仍有可能漏报中间步骤 |
| missing | 两次快照之间没有记录到事件。检查是否接入了记录调用 |
| partial | 有事件，但部分发生字段变化的模块没有对应事件。查看 modulesWithoutEvents |
| truncated | 本次区间的部分或全部事件已淘汰。缩短复现区间后重采 |

`reviewModules` 列出记录过复用、跳过或失败的模块，正常缓存命中也可能入列。它提供排查线索，无法单独证明因果。主动撤权、窗口切换和会话结束会使追踪失效。内存最多保留 16 张快照和最近 64 条事件。查询必须在同一会话、同一窗口，按时间顺序提供两张不同且仍有效的快照。失效、逆序和跨会话快照返回 `staleSnapshot`，权限不足返回 `denied`。
