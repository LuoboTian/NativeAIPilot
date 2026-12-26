# 独立 QA 包的只读断言和人工接管

本轮改动在 Mac 端。已经接入 PilotDebug alpha.4 的 Swift 或 Objective-C QA 包可以沿用原 SDK 和签名。需要从本分支编译新版 nap，并让 CLI、MCP 和 host 使用同一份二进制。准备工作见 [真机接入](agent.md)。

## 在现有会话中核对状态

从 `nap target.list` 选择明确的 sessionId。工具只调用已授权的 `state.read`。它会收到该接口返回的完整白名单对象，预期字段仅用于本地比较。应用应只提供允许离开设备的非敏感枚举、布尔和计数。不要把身份标识、令牌、密码或自由文本放入状态、命令行或配置。

```sh
cargo build --locked --manifest-path tools/nap/Cargo.toml
export PATH="$PWD/tools/nap/target/debug:$PATH"
nap state.verify '{"target":"SESSION","expect":{"cart.phase":"empty","cart.receipt.count":0,"cart.receipt.hasItems":false},"stableMs":120,"timeoutMs":3000}'
```

MCP 的 `state.verify` 使用相同参数。它是主机工具，手机端的 `capabilities.list` 仍按 `state.read` 授权。字段名是扁平键，点号属于键名。每次读取都要同时满足 1 至 32 个条件。预期值支持 null、布尔、0 到 2147483647 的整数和以英文字母开头的短枚举，枚举最多 64 个英文字母、数字、下划线或连字符。缺失和 null、布尔和数字分别比较。

默认匹配一次即通过。可设置 `stableMs` 为 0 至 5000，须小于 `timeoutMs`，后者默认 3000，上限 10000。约每 50 毫秒采样，匹配中断后重新计时。采样之间的瞬时变化可能漏掉，核对次数需要宿主提供累计值。成功仅返回 verified、样本数和耗时。失败区分 stateMismatch、notStable、readTimeout、denied 和 offline 等，差异仅回传请求中的字段名及 missing、wrongType 或 mismatch。

## 跨重启核对

`audit.py` 启动独立、临时的 nap host。**每个阶段都会终止并重新启动指定设备上对应 bundle 的现有进程**。只对自有独立 QA 包运行。它不会安装应用、抹除应用数据、自动操作页面或注入业务故障。仅需断言当前会话时使用上一节命令。

```sh
DEVICECTL_CHILD_NAP_OBSERVE=1 python3 tools/nap/audit.py \
  --device "$NAP_DEVICE" --bundle org.nativeaipilot.AgentDemo \
  --spec tests/audit/swift.json --rounds 10 --report .build/swift-audit.json

DEVICECTL_CHILD_NAP_OBJC=observe python3 tools/nap/audit.py \
  --device "$NAP_DEVICE" --bundle org.nativeaipilot.AgentDemo \
  --spec tests/audit/objc.json --rounds 10 --report .build/objc-audit.json
```

以上环境开关仅供合成样例使用。接入方按 [Swift 示例](../tests/audit/swift.json) 或 [OC 示例](../tests/audit/objc.json) 自行定义 1 至 16 个阶段，每个阶段提供 name 和 expect，可选 stableMs 和 timeoutMs。所有阶段先通过格式检查。轮次范围为 1 至 100，每轮生成新的随机 `NAP_QA_ROUND`，同轮各次启动共享该值。`NAP_QA_STEP` 取自 name，使用英文字母开头、最多 32 位的字母数字或下划线、连字符。宿主可选择识别这两个启动变量。跨重启由各阶段分别与配置对照，无需把首次启动的原始状态持久化。

每个阶段使用新会话，结束时撤销并确认旧会话离线。上述仅输出 JSON 的命令在检查未通过时停止并返回 1。报告只列出轮次、阶段序号、总耗时和错误，失败字段按配置中的顺序从 1 编号。报告路径需尚不存在，文件仅当前用户可读写。每次重跑使用新文件名。

在 CI 使用 [`--junit PATH`](junit.md) 时，断言失败返回 1，断线等运行错误返回 2。可以同时保留 JSON 和 JUnit 两份报告。

## 本机人工接管

```sh
nap pause '{"target":"SESSION"}'
nap resume '{"target":"SESSION"}'
nap ui.tree '{"target":"SESSION"}'
```

暂停和恢复仅通过本机 CLI 开放，不能从 MCP 调用。暂停期间授权读取继续可用，动作返回 paused。在途动作可能已经执行，核对回执和当前界面后再决定下一步。快速暂停又恢复也会中断旧计划。恢复后重新获取页面快照，旧快照和暂停期间的快照返回 refreshRequired。新计划自行读取新页面。暂停只作用于指定会话，需要彻底断开时使用 `nap revoke`。本机能够执行 shell 命令的用户仍能恢复会话。
