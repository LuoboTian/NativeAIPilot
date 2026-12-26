# NativeAIPilot 路线图

目标是让个人开发者能在一个页面试用，让大型 App 的组件团队能独立声明能力并一起验证。核心 SDK 不依赖某个宿主、模型服务或测试平台。接入者可以只选一条路线。

| 方向 | 现在能做什么 | 下一项可验收的交付 |
| --- | --- | --- |
| QA 自动化 | 通过 CLI / MCP 操作页面、检查内部字段、跨重启复测并生成 JUnit 报告 | 为失败步骤关联脱敏差异，标出可复现路径 |
| 跨 SDK 故障诊断 | 用 [模块事件追踪](docs/module-trace.md) 对照两张快照，查看各环节的操作顺序和缺失记录 | 把发生偏差的步骤和事件摘要关联到 QA 失败报告，保留证据缺失提示 |
| 应用内 AI 助手 | [Pilot Studio](examples/AssistantDemo/README.md) 让 Swift 与 OC 服务接受模拟提议，支持追问、确认、拒绝、取消和切换会话 | 用可替换的模型适配器对照离线示例，检查超时和迟到回调能否绕过撤权 |
| 系统快捷操作 | [今日开放时间](examples/AssistantDemo/StudioIntent.swift) 由 Swift App Intent 调用选定的 Swift 或 OC 服务，执行时核对授权 | 在设备上分别检查系统实际派发、锁屏保护和冷启动行为 |
| SDK 开发者工具 | 声明式注册、代码生成、Swift 和 OC 自测模板、[运行时类型兼容性检查](examples/SDKAuthor/README.md)与升级建议 | 评估通过显式声明检查可选类型与枚举分支，避免凭一次取值推测完整类型 |

## 交付顺序

| 里程碑 | 范围 | 验收方式 |
| --- | --- | --- |
| 已发布 · 0.1.0-alpha.4 | [原生能力注册](docs/integration.md)、[授权真机操作与实时通道](docs/agent-live.md) | 现有 tag 保持不变，固定依赖的项目可继续使用 |
| 开发分支 · NAP-104 和 NAP-105 | [状态断言和接管](docs/agent-audit.md)、[五个模拟 SDK](examples/ModuleDemo/README.md)、两种语言的自动回归和模块目录 | 新主机可核对原 alpha.4 白名单状态。多模块功能需使用同一开发提交构建 App 和主机。尚未发版 |
| 开发分支 · NAP-106 | [QA 报告](docs/junit.md)、[接入自检](examples/SDKAuthor/README.md)、[规模与物理断连](docs/benchmark.md) | [对照结果](docs/memory/NAP-106.md) 覆盖 10、50、100 个合成模块，版本变化、快照超限和 USB 重连。尚未发版 |
| 开发分支 · [NAP-107](docs/specs/NAP-107.md) | [跨 SDK 诊断](docs/module-trace.md)、[字段类型兼容性检查和升级指引](examples/SDKAuthor/README.md) | [真机记录](docs/memory/NAP-107.md) 覆盖两种故障的事件顺序、请求次数和接口变化。尚未发版 |
| 开发分支 · [NAP-108](docs/specs/NAP-108.md) | [离线助手和快捷操作](examples/AssistantDemo/README.md) | [真机记录](docs/memory/NAP-108.md) 覆盖 Swift 与 OC 的助手操作、权限和进程内试运行。系统派发及锁屏待验收。尚未发版 |

方向按实际反馈调整，不承诺发版日期。合成对象的规模测量和 128 节点图校验都不能代替大型工程性能评估。

## 如何参与

- 先看 [能力目录](docs/capabilities.md)，从 [QuickStart](examples/QuickStart) 或 [ModuleDemo](examples/ModuleDemo) 开始。未发布功能建议固定测试过的提交。
- [提交问题或场景](https://github.com/LuoboTian/NativeAIPilot/issues)，说明 Swift 或 OC、系统和工具版本、最小脱敏复现、预期与实际结果。请勿粘贴凭据、设备标识、真实账户或应用容器文件。
- 按 [GitFlow](CONTRIBUTING.md) 从 develop 建功能分支。通用功能给出两种语言的接入方法和测试，场景逻辑放在 examples。无法验证的平台需明确列出。
