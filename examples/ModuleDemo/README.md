# ModuleDemo · 一次切号，五个 SDK

一个离线的模拟短视频 App。点击「模拟缓存故障」，账号已切换，预览却停在上一个账号的内容。点击「刷新修复」，五个模块重新同步。所有画面为本地静态插画，账号、请求和播放均为模拟数据。无需后端、AI 密钥或第三方 SDK。

**Try it in English** — Open `ModuleDemo.xcodeproj` in Xcode and run a signed build on your iPhone. Tap **模拟缓存故障** (reuse stale content), compare the five generations, then tap **刷新修复** (refresh). The app works offline. Run the mock package tests on a Mac with `swift test --package-path examples/ModuleDemo/Mocks` from the repo root.

## 从哪里开始

| 环境 | 运行方式 |
| --- | --- |
| 只有 Mac | 在仓库根执行 `swift test --package-path examples/ModuleDemo/Mocks`。运行 3 条模型测试，不需要手机或签名 |
| Xcode + iPhone | 打开 [ModuleDemo.xcodeproj](ModuleDemo.xcodeproj)，选择 ModuleDemo、开发团队和自己的 iPhone，运行后手动点四个按钮。普通 Debug 不接收外部命令 |
| 本机或 GitHub CI | 在仓库根执行 `./scripts/test-modules.sh --build-only`。验证模拟逻辑、模块图、普通 Debug 与 Release 隔离及 QA 编译，无需签名 |
| 自动化 QA | 按下方命令使用已配对的真机，自动跑 SwiftUI、Objective-C/UIKit 和受限会话 |

## 用故障做回归

从「重置」开始读每一行。代次是从 1 开始的整数，不代表用户 ID。

| 操作 | 账号 / 网络 | 缓存 / 推荐 / 播放器 | 累计请求 | 缓存命中 |
| --- | --- | --- | ---: | ---: |
| 重置 | 1 / 1 | 1 / 1 / 1 | 1 | 0 |
| 切换账号 | 2 / 2 | 2 / 2 / 2 | 2 | 0 |
| 模拟缓存故障 | 3 / 3 | 2 / 2 / 2 | 2 | 1 |
| 刷新修复 | 3 / 3 | 3 / 3 / 3 | 3 | 1 |
| 再次请求已达成的目标 | 3 / 3 | 3 / 3 / 3 | 3 | 1 |

缓存是第一个跟不上新代次的环节。页面仍在播放，检查请求计数可以进一步发现本次没有重新拉取。这个结论来自已知的模拟逻辑，真实工程还需要独立排查。

五个 [SwiftPM 组件](Mocks/Package.swift) 不依赖 NativeAIPilot。账号、推荐和播放器用 Swift，网络与缓存用 Objective-C。[StreamLab](Mocks/Sources/StreamMocks/StreamLab.swift) 驱动业务。适配器只声明允许观察的内容。下图表示本例的数据流，`modules.list` 用反方向的 dependencies 列举上游。

```mermaid
flowchart LR
  A[AccountSDK] --> N[NetworkSDK]
  N --> C[CacheSDK]
  C --> F[FeedSDK]
  N --> F
  F --> P[PlayerSDK]
```

## 扩展测试

- [JUnit 报告](../../docs/junit.md) 用 `NAP_JUNIT=.build/new-report.xml` 为下方真机命令指定尚不存在的输出文件。
- [SDK 作者模板](../SDKAuthor/README.md) 用 Swift 和 OC 两个独立组件验证声明与实际字段并对照版本基线。
- [同机规模测试和物理拔线](../../docs/benchmark.md) 比较 10、50、100 个合成模块。此操作会替换样例，请和日常回归串行运行。

## 一条命令跑真机

仅开发分支提供。使用同一次 checkout 的主机与 SDK。要求 Mac、Xcode、Rust、Python 3.9+ 和 `websockets>=15,<16`。iPhone 已完成配对、开启开发者模式、USB 连接、解锁，保持前台。使用有权限的开发团队和可用的开发描述文件。下列命令会安装并重复启动独立的 `org.nativeaipilot.ModuleDemo`，不会操作其他应用。

```sh
git clone --branch develop https://github.com/LuoboTian/NativeAIPilot.git
cd NativeAIPilot
python3 -m venv .build/venv
source .build/venv/bin/activate
python3 -m pip install 'websockets>=15,<16'
xcrun devicectl list devices
export NAP_DEVICE='YOUR_COREDEVICE_IDENTIFIER'
export DEVELOPMENT_TEAM='YOUR_TEAM_ID'
NAP_ROUNDS=10 ./scripts/test-modules.sh --device
```

[自动化脚本](../../tests/module_device.py) 使用独立的临时主机，逐项检查模块目录、运行时类型、联合快照、差异、修复和重置。受限会话只看到 feed 和 player，隐藏依赖和字段均不可读取。失败返回非零退出码。GitHub 托管构建只跑无签名检查，真机测试单独执行。

## 接入自己的 QA App

使用 SPM 的 PilotDebug，真机 QA 目标及其包依赖同时开启 DEBUG 和 NAP_DEVICE_QA。一个 SDK 暴露一个长期存活的安全测试对象。模块弱引用对象，由宿主持有。下面用单模块展示默认只读接入。宿主在主线程运行并保留会话，退出时调用 stop。

### Swift

```swift
import PilotDebug

@MainActor
func diagnostics(player: AnyObject) throws -> PilotDebugSession {
    let module = PilotModule(id: "player", version: "1.0.0",
                             object: player, fields: ["generation", "playing"])
    let catalog = try PilotModules([module], allowing: ["player"])
    let read: Set<String> = ["capabilities.list", "modules.list", "runtime.inspect",
                             "runtime.read", "state.read", "state.snapshot", "state.diff"]
    return PilotDebugSession(modules: catalog, authorize: read.contains)
}
// 在已有异步任务中调用 try await session.connect()
```

### Objective-C

```objc
@import PilotDebug;

static NAPPilotDebugSession *Diagnostics(NSObject *cache, NSError **error) {
    NAPPilotModule *module = [[NAPPilotModule alloc]
        initWithID:@"cache" version:@"1.0.0" dependencies:@[] object:cache
        fields:[NSSet setWithArray:@[@"generation", @"hits"]]];
    NAPPilotModules *catalog = [[NAPPilotModules alloc] initWithModules:@[module]
        allowing:[NSSet setWithObject:@"cache"] error:error];
    if (!catalog) return nil;
    NSSet *read = [NSSet setWithArray:@[@"capabilities.list", @"modules.list",
        @"runtime.inspect", @"runtime.read", @"state.read", @"state.snapshot", @"state.diff"]];
    return [[NAPPilotDebugSession alloc] initWithModules:catalog authorize:^BOOL(NSString *name) {
        return [read containsObject:name];
    }];
}
// 宿主持有返回的 session 后调用 [session start]
```

完整交互实现见 [Swift 注册与页面动作](ModuleDemo.swift)、[OC 模块适配器](Adapters.m) 和 [OC 会话与按钮](OCPanel.m)。两个入口共享同一组模拟对象。手动运行时默认 SwiftUI，签名 QA 版本可通过下面的桥接命令选择 objc 或 limited。

## 从 Mac 查看

自动回归退出后，使用已安装的 QA 版本。先启动 `nap host`，另一个终端运行桥接，在第三个终端调用工具。每个终端确保同一份 nap 在 PATH 内，默认位于 `tools/nap/target/debug`。桥接会重启示例并打印本次 SESSION。

```sh
DEVICECTL_CHILD_NAP_MODULE_MODE=objc python3 tools/nap/device.py \
  --device "$NAP_DEVICE" --bundle org.nativeaipilot.ModuleDemo
```

```sh
nap modules.list '{"target":"SESSION"}'
nap runtime.inspect '{"target":"SESSION"}'
nap state.snapshot '{"target":"SESSION"}'
nap revoke '{"target":"SESSION"}'
```

- 目录列出声明的 ID、版本、获准依赖和字段名。ID 为单段 ASCII 字母数字、连字符或下划线，不能以下划线开头。版本是宿主声明的简短标签。图中 ID 必须唯一，依赖必须存在且无环。allowing 在创建时固定，权限收紧时应结束会话并重建。
- 目录描述声明，运行时反映当前可读字段。每次联合读取在主线程依次采集，不保证跨后台线程的事务一致性。声明字段缺失、对象失效或读取失败时拒绝整份快照。务必使用低开销、无副作用的 getter 和非敏感值。
- 上限为 128 个模块，每个最多 32 个叶子字段、16 个依赖，全图最多 512 个字段，状态总量 32 KiB。上限是保护条件，实际五组件测试见 [验收记录](../../docs/memory/NAP-105.md)。查看 [21 项工具及 QA 命令](../../docs/capabilities.md)。
