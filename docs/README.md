# NativeAIPilot 项目文档

- [产品路线图](../ROADMAP.md) · [能力目录与 22 项工具](capabilities.md) · [多 SDK 接入示例](../examples/ModuleDemo/README.md)
- [NAP-107 · 跨 SDK 诊断和接口契约](specs/NAP-107.md) · [事件追踪](module-trace.md) · [兼容性检查](../examples/SDKAuthor/README.md) · [真机记录](memory/NAP-107.md)
- [NAP-106 · 开源接入、规模与物理重连](specs/NAP-106.md) · [真机数据](memory/NAP-106.md)
- [JUnit 报告](junit.md) · [SDK 作者自检](../examples/SDKAuthor/README.md) · [真机压测复现](benchmark.md)
- [NAP-105 · 多组件诊断与自动回归](specs/NAP-105.md) · [真机记录](memory/NAP-105.md)
- [GitFlow 分支与发布规范](../CONTRIBUTING.md)
- [SDK 接入](integration.md) 和 [Agent 调试与复现步骤](agent.md)
- [NAP-104 · 只读业务验收与人工接管](specs/NAP-104.md) · [接入说明](agent-audit.md) · [真机记录](memory/NAP-104.md)
- [NAP-103 · iPhone 应用内实时 Agent](specs/NAP-103.md)
- [NAP-103 · 真机回归与同包延迟对比](memory/NAP-103.md)
- [实时通道、增量观察与目标执行](agent-live.md)
- [页面接入、操作与脱敏截图](agent-ui.md)
- [NAP-102 · P0 Swift 与 Objective-C 统一 Runtime](specs/NAP-102.md)
- [NAP-101 · QA 自主验收规划](specs/NAP-101.md)
- [NAP-102 · iPhone 15 Plus 验收和枚举问题排查](memory/NAP-102.md)
- [NAP-101-T04、T05 · 页面和截图真机验收](memory/NAP-101-UI.md)
- [NAP-101-T06 · 物理拔线和重新配对](memory/NAP-102.md#usb)
- [NAP-102-T05 · Objective-C 真机验收](memory/NAP-102.md#objc)
- [NAP-101 · 首批验证记录](memory/NAP-101.md)
- [工单与依赖](tickets/)

在仓库根目录运行 `agent-studio init --codex` 和 `agent-studio start --control --open`。若使用相邻的 Agent Studio 源码，将命令中的 `agent-studio` 换为 `node ../agent-studio/cli.cjs`。控制台链接仅供本机使用。
