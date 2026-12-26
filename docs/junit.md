# 在 CI 里区分用例失败、设备故障和跳过

开发分支的三个 Python 入口支持 `--junit PATH`。Swift 和 Objective-C 共用同一份报告格式，CI 读取 JUnit XML 即可，无需解析终端日志。XML 在 Mac 端生成，报告功能不要求改动手机 SDK。

## 先离线检查

从仓库根目录运行。以下命令不安装 App、不启动桥接，也不访问设备。

```sh
python3 tests/test_audit.py
mkdir -p .build
reports="$(mktemp -d .build/junit.XXXXXXXX)"
python3 tests/module_device.py --skip --junit "$reports/skipped.xml"
```

最后一条会出现三条 `skipped`。只有明确指定 `--skip --junit PATH` 才会主动跳过整套计划。跳过 [audit](agent-audit.md) 时仍需指定 `--spec`，以便校验配置并生成正确的用例数。设备缺失或断线不会自动转成主动跳过。

## 运行 Swift 和 Objective-C 多模块回归

请先按 [ModuleDemo 说明](../examples/ModuleDemo/README.md) 安装签名的 QA 包，构建同版本 nap，设置 `NAP_DEVICE` 并连接指定 iPhone。以下命令会重新启动已安装的 ModuleDemo。

```sh
reports="$(mktemp -d .build/junit.XXXXXXXX)"
python3 tests/module_device.py --device "$NAP_DEVICE" --rounds 3 \
  --junit "$reports/modules.xml"
```

报告中每轮各有一个 `ModuleDemo.swift` 和 `ModuleDemo.objc` 用例，覆盖切号、旧缓存复用、播放器漏更新、[事件追踪](module-trace.md)、修复、重复请求保护和重置。最后单独检查一次 `ModuleDemo.limited` 的只读权限。三轮共七条用例。每种语言首次连接的耗时计入首轮，追踪容量、撤销与离线核对计入末轮。

## 运行助手和快捷操作的进程内检查

按 [Pilot Studio 指南](../examples/AssistantDemo/README.md) 准备签名和设备。设置 `NAP_JUNIT` 后运行构建脚本会安装独立示例并执行 [助手测试](../tests/assistant_device.py)。

```sh
mkdir -p .build
reports="$(mktemp -d .build/junit.XXXXXXXX)"
NAP_JUNIT="$reports/assistant.xml" ./scripts/test-assistant.sh --device
```

每种语言有 10 个阶段，依次检查读取范围、追问和拒绝、异常提议、取消、今天、明天、服务失败、切号、撤权、进程内运行与会话回收。首项包含测试模式隔离预检。系统实际派发和锁屏验证另行记录，不计入这 20 项。

## 跨重启核对内部状态

下例针对已安装的独立 [AgentDemo QA 包](agent.md)。**每个阶段都会终止并重启指定 bundle**。可同时保留 JSON 和 JUnit，二者必须使用不同的新路径。若使用自定义构建目录，通过 `--nap` 指向对应二进制。

```sh
reports="$(mktemp -d .build/junit.XXXXXXXX)"
DEVICECTL_CHILD_NAP_OBSERVE=1 python3 tools/nap/audit.py \
  --nap tools/nap/target/debug/nap --device "$NAP_DEVICE" --bundle org.nativeaipilot.AgentDemo \
  --rounds 2 --spec tests/audit/swift.json \
  --report "$reports/swift.json" --junit "$reports/swift.xml"

DEVICECTL_CHILD_NAP_OBJC=observe python3 tools/nap/audit.py \
  --nap tools/nap/target/debug/nap --device "$NAP_DEVICE" --bundle org.nativeaipilot.AgentDemo \
  --rounds 2 --spec tests/audit/objc.json \
  --report "$reports/objc.json" --junit "$reports/objc.xml"
```

每个阶段对应一个 `audit.check` 用例。名称 `round-2.step-1` 表示第 2 轮的第 1 个阶段。报告不包含自定义阶段名。两个示例各有 2 个阶段，运行 2 轮各产出 4 条用例。接入其他 QA 包时由宿主提供配置和启动条件。

用 [AgentDemo 报告回归](../tests/audit_device.py) 可一次复测这两套语言入口的四种结果。它依次重启独立的 AgentDemo，在一次长断言期间撤销当次测试会话，再检查正常匹配、故意不匹配和主动跳过。脚本会核对进程退出码、XML 计数、权限和脱敏，并在结束后清理临时报告。自定义构建目录时通过 `NAP_TEST_BINARY` 指定 nap。

```sh
python3 tests/audit_device.py --device "$NAP_DEVICE"
```

## 解读结果

| JUnit 用例 | 使用 `--junit` 时的进程退出码 | 含义 |
| --- | --- | --- |
| `testcase` 无子元素 | 0 | 已执行并通过 |
| `failure` | 1 | 断言失败，包括字段不符或未保持预期状态 |
| `error` | 2 | 运行条件异常，如配对失败、断线、读超时或主机不可用 |
| `skipped` | 主动跳过整套为 0 | 未执行。若因前序错误停止，进程保留原来的 1 或 2 |

- 失败立即停止。后续用例标为跳过，不重放已派发的动作。CI 应始终收集报告并保留原进程退出码。要求真机必跑的流水线还应确认存在实际执行的用例。
- XML 只写固定套件与模式名、轮次、阶段序号、耗时（秒）、计数和固定分类。不会复制异常原文、字段名和值、设备或会话标识。需要定位字段时，结合 [JSON 报告](agent-audit.md) 中从 1 开始的字段序号核对本地配置。
- 输出文件由当前用户独占新建，权限为 `0600`。参数不合法、配置错误或目标路径已存在时，进程退出 2，不会启动测试，不保证生成 XML。未传 `--junit` 时，原有 audit JSON 流程仍对未通过的检查返回 1。

[报告实现](../tools/nap/nap_junit.py) · [离线回归](../tests/test_audit.py) · [多模块真机用例](../tests/module_device.py)

## 合并到本地构建步骤

完成 [ModuleDemo 签名配置](../examples/ModuleDemo/README.md) 后可一并构建、安装、执行和出报告。先确认已有执行脚本的环境变量 NAP_DEVICE 和 DEVELOPMENT_TEAM。

```sh
mkdir -p .build
reports="$(mktemp -d .build/junit.XXXXXXXX)"
NAP_JUNIT="$reports/modules.xml" NAP_ROUNDS=10 ./scripts/test-modules.sh --device
```

10 轮双入口及 1 条受限授权检查合计 21 条。只有进入 Python 测试后才生成 XML，构建或安装失败由脚本退出状态反馈。GitHub 托管检查只执行离线测试和无签名构建，不要求上传签名或连接设备。
