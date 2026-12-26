# 规模测量与 USB 恢复

这里只测合成样例。参阅 [iPhone 15 Plus 的对照结果](memory/NAP-106.md)。脚本依赖已配对的 iPhone、Xcode、Rust、Python 3.9+ 和 websockets 15。先按 [ModuleDemo](../examples/ModuleDemo/README.md) 准备开发签名、NAP_DEVICE 和 DEVELOPMENT_TEAM。使用 CoreDevice 标识，不使用模糊设备名。

## 同机基线和 QA 版本

从仓库根目录执行。

```sh
NAP_RUNS=3 NAP_SAMPLES=40 ./scripts/benchmark-modules.sh --device
```

该命令在同一设备依次安装两份独立的 `org.nativeaipilot.ModuleDemo`，会替换已有样例并重复启动。两份均为 Debug，只有对照中的 QA 版本打开 NAP_DEVICE_QA。普通版不建立连接，主机只按当次随机文件名取回测量记录。单独传 `--build-only` 可无签名编译两份构建。

- 两份构建都显式打开 NAP_BENCHMARK。测量页只在三个启动参数通过校验时启用。记录写入示例的临时目录，内容限于语言、模块数量、QA 开关、耗时和内存，主机输出汇总值。正常 QA 接入和发行包无需此开关。
- 以同一组 Swift 存储属性或 Objective-C 属性建立 10、50、100 个对象。每个对象公开一项整数和一项布尔值。QA 版本为每个对象创建一个模块声明，同组共享一个会话。类型、字段和个数在每次快照都会复核。
- 启动耗时从应用创建测量对象开始，截止 SwiftUI 首次 onAppear。包含 QA 目录验证和会话对象构造，不包含进程装载、首帧实际显示、配对或模型推理。每组多次重启取中位数。
- 首次出现时读取 TASK_VM_INFO 的 phys_footprint，取中位数。峰值用 ledger_phys_footprint_peak，取多次启动中的最大值。基线只覆盖到首次出现，QA 覆盖到会话结束，两种峰值的观察窗口不同。比较初始开销时使用同一时刻的内存列。
- 每个 QA 进程通过 MCP 预热 3 次，再测 20 至 200 次 state.snapshot。计时从 Mac 发起请求到完成响应解析，包含 USB 传输。汇总各次启动的有效样本，P50 取中位数，P95 取向上取整的第 95 百分位。普通构建不提供状态读取。
- 前台窗口暂时失效时丢弃该次采样组，在同一进程恢复后最多整组重采一次。连续失效、断线或返回不完整立即停止。
- 另用 100 个模块各增加 400 字节合成字段，验证超过 32 KiB 只返回 invalidState，单字段仍可读。撤销后旧会话应显示 offline。脚本不会把断线、超限或部分字段当成有效快照。

## 物理拔线复测

先运行 [ModuleDemo 自动化](../examples/ModuleDemo/README.md) 安装独立 QA 版本。以下命令接受默认的 nap 构建路径，也可设置 NAP_TEST_BINARY 指向对应主机二进制。

```sh
python3 -u tests/module_cable.py --device "$NAP_DEVICE"
```

1. 看到 READY 后，从正在读取混合状态的 SwiftUI 会话拔出设备。保持断开直到出现 Reconnect 提示。
2. 先解锁同一台手机再插回。脚本核对 USB 在位状态，重新启动 OC/UIKit 入口。旧会话请求应返回 offline，新会话拒绝旧 UI 快照和状态快照。
3. 确认初始计数未变，只有新动作能让请求数增加 1。最后撤销新会话。脚本不重试状态不明的写入。

该用例在连续读取期间拔线。最后一次调用耗时只描述该请求，不等于手动拔线到检测离线的延迟。丢失写回执的情形另由 [主机测试](../tools/nap/src/host.rs) 验证。
