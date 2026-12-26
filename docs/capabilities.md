# NativeAIPilot 能力目录

在自己的 App 里复用原生查询、自动跑真机回归，或定位多个 SDK 的状态从哪一步开始不一致。Swift 和 Objective-C 可以混用，按需选择入口。

| 我想解决的问题 | 从这里开始 | 能得到什么 |
| --- | --- | --- |
| 给已有服务增加快捷指令或 AI 查询 | [Swift 示例](../examples/QuickStart/Swift/QuickStart.swift) · [Objective-C 示例](../examples/QuickStart/ObjectiveC/main.m) | 注册一次只读方法，用同一份输入输出约定调用。最小示例无需模型或密钥。 |
| 在手机上试用助手和快捷指令 | [Pilot Studio](../examples/AssistantDemo/README.md) | 选择 Swift 或 OC 服务，测试追问、确认和撤权。系统入口只允许查询今天。 |
| 判断点击后 App 是否真的改变 | [真机 QA](agent.md) · [页面操作](agent-ui.md) | 从 Mac 执行操作，等待页面确认，再核对内部字段。 |
| 切换账号后还显示旧内容，问题发生在哪一层 | [多 SDK 示例](../examples/ModuleDemo/README.md) | 一次读取账号、网络、缓存、信息流和播放器的状态，找出最先出现偏差的环节。 |

**版本选择**　[0.1.0-alpha.4](../CHANGELOG.md) 提供五个应用模块、生成器和 19 项 QA 工具。开发分支的 Mac 主机增加 `state.verify`、跨重启核验和人工接管，可沿用 alpha.4 QA 包。开发分支的 `modules.list`、`modules.trace` 和多模块注册还需同步更新 QA 包。下文列出的 22 项工具以开发分支为准。

开发分支另提供 [JUnit 报告](junit.md)、[SDK 作者自检和版本基线](../examples/SDKAuthor/README.md) 与 [真机规模测量](benchmark.md)。这些是本地测试工具，未新增 MCP 权限。

## 在 App 内复用原生查询

开发分支的 [Pilot Studio](../examples/AssistantDemo/README.md) 把同一份营业时间表接到两个入口。离线模型只能提议查询，宿主校验日期、检查权限并等待确认。系统快捷指令由 Swift 适配，可选 Swift 或 OC 实现。两条路径分别注册，切换测试会话后先前的提议失效。应用内试运行与系统派发的验证范围见 [NAP-108 记录](memory/NAP-108.md)。

iOS 15 起，Swift Package Manager 可按产品添加，CocoaPods 可选 `NativeAIPilot/<子模块>`。下表的类型在两种语言中共用。查看 [接入指南](integration.md) 和 [Pod 配置](../NativeAIPilot.podspec)。

| Swift Package / Pod 子模块 | 入口与用途 | 使用边界与证据 |
| --- | --- | --- |
| NAPCore / Core | `NAPPilot` 注册 `NAPCapability`，校验输入输出，按 ID 调用已有的订单查询等只读方法。 | 字段为必填字符串。每次调用重新鉴权，资源归属由宿主校验。[测试](../tests/CoreTests.m) |
| PilotNLU / NLU | `PilotNLU` 用宿主提供的 `NAPRule` 和同义词表离线解析固定句式，得到指令与参数。 | 未识别或多义时不选指令。解析不会触发业务调用。[测试](../tests/LanguageTests.m) |
| PilotSpeech / Speech | `PilotSpeech` 在支持对应语言的 iPhone 上采集一段语音，返回最终转写，可交给 NLU 或助手。 | 每段创建新实例，需麦克风和语音识别授权，依赖设备端识别能力。[接口](../sdk/ios/PilotSpeech/include/PilotSpeech.h) |
| PilotAI / AI | `NAPAssistant` 按策略筛选模型可见的工具，校验参数，支持缺参追问和执行前人工审核。 | 宿主负责确认界面和会话切换时的失效处理。已派发的查询不能撤回。[测试](../tests/AssistantTests.m) |
| PilotChat / Chat | `NAPChatProvider` 通过 HTTPS 接入非流式 Chat Completions 或 Messages 格式，也可自己实现 `NAPModelProvider`。 | 单次接受一次工具调用。由宿主决定可外发内容并提供凭据。[测试](../tests/ChatTests.m)使用本地拦截，不代表已联调线上模型。 |

### 减少手写注册代码

- **Swift**　在方法上方写 `/// @NAP` 声明，启用 `NAPPlugin`，用 `NAPBindings.install` 按入口安装。除工具目录外，还可为声明了 `appIntent` 的方法生成 App Intent。宿主实现 `PilotIntentHost.run`，快捷指令需要 iOS 16 起。[完整示例](../examples/QuickStart/Plugin/PluginDemo.swift)
- **Objective-C**　在独立服务头文件里使用 `NAP_CAPABILITY`，通过 CocoaPods 构建阶段生成 `NAPBindings.h`、服务安装函数和 AI 工具目录。[示例头文件](../examples/PodDemo/EchoService.h) · [生成测试](../tests/PodGeneration.sh)
- **已有构建流水线**　[完整生成脚本](../scripts/generate.sh)可生成注册头文件、工具描述和 Swift App Intents。按 `app`、`ai`、`appIntent` 分开安装，避免将所有 App 内能力默认提供给模型。实际 Siri 和语音体验仍需单独验收。

## 真机 QA 与故障诊断

仅把 Swift Package 的 **PilotDebug** 加到自有独立 QA 目标。真机需同时开启 `DEBUG` 与 `NAP_DEVICE_QA`，包括依赖的包目标。将解锁且已配对的 iPhone 用 USB 连接到 Mac，保持 App 在前台且只有一个活动主窗口。CLI 和 MCP 共用 `nap host`。按[真机步骤](agent.md)完成签名、构建和配对，普通终端即可运行，无需模型服务。

| 能力 | Swift | Objective-C |
| --- | --- | --- |
| 限定可读对象和字段 | `PilotRuntimeObject` 和 `PilotDebugSession(observing:authorize:)` | `NAPPilotRuntimeObject` 和 `NAPPilotDebugSession` 的 `initObserving:authorize:` |
| 开放页面动作 | UIKit 用 `PilotSurface`，SwiftUI 用 `PilotLayout` 和 `PilotNode`。见 [Demo.swift](../examples/AgentDemo/Demo.swift)。 | UIKit 用 `NAPPilotSurface` 和 `initWithSurface:authorize:revision:`。见 [ObjectiveCDemo.m](../examples/AgentDemo/ObjectiveCDemo.m)。 |
| 多模块注册，开发分支 | `PilotModule`、`PilotModules` 和 `PilotDebugSession(modules:authorize:page:)` | `NAPPilotModule`、`NAPPilotModules` 和 `initWithModules:authorize:`。需要 UIKit 操作时用 `initWithModules:authorize:allowedControls:revision:`。 |
| [模块事件追踪](module-trace.md) | `record(module:event:correlation:)` 和 `PilotModuleEvent` | `recordModule:event:correlation:` 和 `NAPPilotModuleEvent` |

### QA 自动化示例

在[多模块示例](../examples/ModuleDemo/README.md)的 Swift 或 Objective-C 交互模式中先点「重置」，确保状态与待操作按钮都在屏幕内。运行 `nap target.list`，把下面的 `SESSION` 换成完整会话 ID。测试会先确认故障可以复现，再触发修复并验证内部状态。

```sh
(
set -e
nap capabilities.list '{"target":"SESSION"}'
nap ui.batch '{"target":"SESSION","steps":[
  {"when":"全部同步","action":"ui.click","nodeId":"simulateStaleCache","expect":"缓存未同步"}
]}'
nap state.verify '{"target":"SESSION","expect":{"account.generation":2,"cache.generation":1,"network.requests":1}}'
nap ui.batch '{"target":"SESSION","steps":[
  {"when":"缓存未同步","action":"ui.click","nodeId":"repair","expect":"全部同步"}
]}'
nap state.verify '{"target":"SESSION","expect":{"account.generation":2,"network.generation":2,"cache.generation":2,"feed.generation":2,"player.generation":2,"network.requests":2},"stableMs":120}'
)
```

在自己的项目中，`ui.batch` 需要明确提供页面动作和前后标签。只读会话可单独用 `state.verify` 核对批准的状态。

使用 [audit.py](../tools/nap/audit.py) 可按配置重复检查并生成脱敏报告。**每个阶段都会终止并重新启动指定 QA 包**，重新配对，失败即停止。报告仅记录轮次、步骤、耗时和错误类别，失败字段用序号定位。故障注入与通过条件由测试宿主提供。[Swift 配置](../tests/audit/swift.json) · [Objective-C 配置](../tests/audit/objc.json) · [验收记录](memory/NAP-104.md)

### 多 SDK 故障诊断示例

在[模拟信息流 App](../examples/ModuleDemo/README.md) 里重置后选择「模拟缓存故障」。这里的 `generation` 是测试数据的代次，便于发现新旧数据混用。它不包含真实账号标识。

| 观察项 | 初始 | 模拟故障 | 刷新修复后 |
| --- | ---: | ---: | ---: |
| 账号和网络的代次 | 1 | 2 | 2 |
| 缓存、信息流、播放器的代次 | 1 | 1 | 2 |
| 模拟网络累计请求次数 | 1 | 1 | 2 |
| 缓存累计命中次数 | 0 | 1 | 1 |

网络层已选中新代次，旧缓存命中后请求数没变，下游仍播放旧内容。优先检查缓存复用条件。执行「刷新修复」后核对五个代次是否一致、请求是否只增加一次。[模拟逻辑](../examples/ModuleDemo/Mocks/Sources/StreamMocks/StreamLab.swift) · [场景断言](../examples/ModuleDemo/Mocks/Tests/StreamMocksTests/StreamLabTests.swift) · [验证记录](memory/NAP-105.md)

再点「播放器漏更新」，推荐刷新了，只有播放器停在旧代次。用 [`modules.trace`](module-trace.md) 查询操作前后的快照，核对 `player.skipped` 和变化字段。修复时只需同步播放器，不增加网络请求。[双故障真机记录](memory/NAP-107.md)

诊断时可先用 `nap modules.list '{"target":"SESSION"}'` 检查可见模块和版本，再用 `nap state.read '{"target":"SESSION"}'` 核对这些字段。若只关心一项，用 `nap runtime.read '{"target":"SESSION","objectId":"cache","property":"hits"}'` 读取缓存命中次数。

[Swift 注册代码](../examples/ModuleDemo/ModuleDemo.swift)和 [Objective-C 适配器](../examples/ModuleDemo/Adapters.m)显式声明 ID、版本、依赖和字段。见 [OC 页面接入](../examples/ModuleDemo/OCPanel.m)。宿主用 `allowing` 选择本次可见模块，按请求授权。重复 ID、未知依赖和循环依赖会被拒绝。隐藏模块也从依赖清单中移除。宿主需保持对象存活，使用无副作用的 getter。联合读取在主线程依次采样，缺失声明字段时失败，不保证跨线程事务一致性。[声明校验](../sdk/ios/PilotDebug/Modules.swift) · [读取实现](../sdk/ios/PilotDebug/Runtime.swift)

### 接口升级前检查

[SDK 作者自检](../examples/SDKAuthor/README.md) 可以在 Mac 上把同一会话的目录与类型清单合并成契约。开启 `--contract` 后，字段改型或移除标为 breaking，版本与依赖变化需复核，单纯新增字段或模块视为兼容。读取受限、类型未知或会话不一致时拒绝生成成功结果。它覆盖 Swift 和 OC 公开字段的运行时类型，不判断二进制兼容性。

## CLI 和 MCP 的 22 项工具

`nap mcp` 的 `tools/list` 列出主机支持的工具，手机端实际授权以本次会话为准。CLI 用 `nap 方法名 'JSON 参数'`。除 `target.list` 外建议始终传完整的 `target` 会话 ID。表中「开发」表示 alpha.4 尚未提供该工具。

| 方法 | 适合做什么 | 关键约束 |
| --- | --- | --- |
| `target.list` | 列出已配对实例，找到指定应用。 | 相同别名可能对应多个实例。 |
| `capabilities.list` | 检查当前授权的方法和活动窗口数量。 | 权限可随宿主状态变化。 |
| [`modules.trace`](module-trace.md)（开发） | 关联两个状态快照之间的模块事件，列出字段名差异、缺失记录和待查模块。 | 要求准确会话、两张有序快照、模块和状态读取权限及单独追踪授权。 |
| `modules.list`（开发） | 按 ID 查看版本、可见依赖和声明字段，不读取字段值。 | 要求准确会话 ID、模块注册及 `modules.list` 和 `runtime.inspect` 两项授权。 |
| `runtime.inspect` | 发现已注册对象当前可读的叶子路径和类型。 | Swift 可观察存储属性及枚举关联值，复杂计算属性需提供投影。 |
| `runtime.read` | 读取一个对象的一条确切路径。 | OC 支持指定属性 getter。嵌套模型可投影为字典或数组。 |
| `state.read` | 在一次请求中取得宿主批准的状态。 | 返回整个获准对象，应在宿主端缩小范围。 |
| `state.snapshot` | 为一次操作保存前后对照的基线。 | 同一会话和窗口只保留最近 16 份，单份最多 32 KiB。 |
| `state.diff` | 比较两份状态快照，找出新增、删除、修改的顶层键。 | 重启或重新配对后旧 ID 失效。 |
| `state.verify`（开发） | 核对 1 至 32 个字段同时匹配，可指定持续时间。 | 主机轮询 `state.read`，采样间的瞬时变化可能漏掉。 |
| `ui.tree` | 获取页面节点、可用状态和操作快照。 | 只覆盖宿主开放的页面。 |
| `ui.wait` | 等待指定 ID、角色、标签或状态匹配。 | 要求唯一匹配，超时停止等待。 |
| `ui.click` | 触发一个已开放按钮。 | 需当前快照与节点 ID。派发回执不保证业务成功。 |
| `ui.input` | 替换获准输入框的单行测试文本。 | UIKit 适配器不开放密码框，禁止提交敏感数据。 |
| `ui.scroll` | 在指定滚动容器里上下翻页。 | 当前支持纵向 `up` 或 `down`。 |
| `ui.back` | 触发宿主指定的返回控件。 | 由 App 定义返回行为。 |
| `ui.screenshot` | 读取已脱敏的 PNG，复核遮挡或裁切。 | 需另行授权窗口并配置遮罩。纯语义页面不可截图。 |
| `ui.watch` | 启动或停止页面变化订阅。 | 依赖 USB 长连接。 |
| `ui.next` | 等待订阅序号更新，再决定是否重新读取。 | 通知会合并，不能用来统计业务请求次数。 |
| `ui.delta` | 增量更新页面树和可选图片补丁。 | 基线失效后按完整结果重建，图片还需截图权限。 |
| `ui.batch` | 按给定顺序执行动作，每步检查前提和结果。 | 最多 8 步，核验失败即停止。 |
| `agent.run` | 从给定的候选步骤选取到目标标签的路径。 | 路径有歧义或不可达时停止，范围限于提供的动作。 |

**本机控制**　在开发分支可通过 CLI 调用 `nap pause` 和 `nap resume`，参数同为 `'{"target":"SESSION"}'`。暂停阻止后续动作，保留授权读取。恢复后重新获取快照并另行启动计划。动作结果未知时先核查状态，不自动重放。彻底结束会话用 `nap revoke`。这些控制命令不在 MCP 清单中。[操作说明](agent-audit.md)

**验证范围**　[工具定义](../tools/nap/src/main.rs) · [页面与截图](memory/NAP-101-UI.md) · [运行时和配对](memory/NAP-102.md) · [实时执行与延迟](memory/NAP-103.md)。当前示例覆盖显式接入的自有 QA App。开放式自主探索、跨应用操作和自动根因判定不属于当前交付范围。[合成规模数据](memory/NAP-106.md) 覆盖 10、50、100 个模块，真实 SDK 的长期性能仍需接入方自行验证。
