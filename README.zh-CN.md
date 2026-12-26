# NativeAIPilot

[English](README.md) · [详细接入指南](docs/integration.md) · [版本记录](CHANGELOG.md) · [MIT 许可证](LICENSE) · [GitFlow 分支规范](CONTRIBUTING.md)

将 App 已有的只读方法注册为原生能力，让按钮、快捷指令和 AI 助手复用同一套业务逻辑。
宿主决定向各入口公开哪些能力，在执行前检查权限，并控制结果如何展示。

**0.1.0-alpha.4** · 支持 Swift 和 Objective-C · iOS 15 起 · Swift Package Manager 另支持 macOS 12 起

[外部 Agent 调试示例](docs/agent.md) 支持 SwiftUI 和 UIKit，可在配对的 iPhone 上一次注册 Swift 与 Objective-C 混合模型，通过 CLI 和 MCP 读取属性并对比状态快照。支持[直接从 Objective-C 注册](docs/agent.md#objective-c)。支持[页面发现、操作和脱敏截图](docs/agent-ui.md)。新增 [USB 实时通道、页面增量和目标执行](docs/agent-live.md)。调试模块仅通过 Swift Package Manager 提供，限独立 QA 构建。

## 先运行一个最小示例

用 Xcode 打开 [QuickStart.xcodeproj](examples/QuickStart/QuickStart.xcodeproj)，
选择 [SwiftDemo](examples/QuickStart/Swift/QuickStart.swift) 或
[ObjectiveCDemo](examples/QuickStart/ObjectiveC/main.m)，运行到 iPhone 模拟器。
修改输入内容，点击 **Run demo.echo**，页面会显示原生方法返回的文字。

两个示例只依赖本地 NAPCore，无需配置模型、密钥、Rust 或 Python。

## 在自己的 App 中接入

在 Xcode 选择 **File → Add Package Dependencies**，输入
`https://github.com/LuoboTian/NativeAIPilot.git`，选择 **Exact Version**，
填入 `0.1.0-alpha.4`。手动注册只需勾选 **NAPCore**，其余模块按需添加。

| Swift Package 产品 | CocoaPods 子模块 | 用途 |
| --- | --- | --- |
| PilotDebug | — | 真机 QA、页面操作与状态观测，仅限测试目标 |
| NAPCore | Core | 注册能力、校验参数、授权、执行 |
| PilotNLU | NLU | 使用宿主定义的词表和规则离线解析文字 |
| PilotSpeech | Speech | 在支持设备端识别的 iOS 设备上采集并转写语音 |
| PilotAI | AI | 过滤工具、核验模型提议、请求用户确认 |
| PilotChat | Chat | 对接非流式 Chat Completions 或 Messages 接口 |

使用 CocoaPods 时，将以下内容写入 Podfile 的 App target，运行 `pod install`。
本版从 Git 标签分发。需要整包时把 `NativeAIPilot/Core` 换成 `NativeAIPilot`。

```ruby
pod 'NativeAIPilot/Core',
    :git => 'https://github.com/LuoboTian/NativeAIPilot.git',
    :tag => '0.1.0-alpha.4'
```

### Objective-C 示例

```objc
@import NAPCore; // CocoaPods 使用 @import NativeAIPilot;

NAPPilot *pilot = [[NAPPilot alloc] initWithAuthorizer:^BOOL(NSString *identifier) {
    return [identifier isEqual:@"demo.echo"];
}];
NAPCapability *echo = [[NAPCapability alloc] initWithID:@"demo.echo" title:@"Echo"
    inputKeys:@[@"text"] outputKeys:@[@"text"]
    handler:^(NAPFields *input, NAPCompletion finish) { finish(input, nil); }];
NSError *error = nil;
if ([pilot registerCapabilities:@[echo] error:&error]) {
    [pilot execute:@"demo.echo" input:@{@"text": @"你好"}
        completion:^(NAPFields *output, NSError *failure) {
            NSLog(@"%@", failure.localizedDescription ?: output[@"text"]);
        }];
}
```

Swift 写法见 [Swift 示例](README.md#swift-example)。实际应用应在会话内持有 pilot，
只注册一次。授权回调要检查当前用户权限，业务服务还要校验资源归属。

## Objective-C 自动生成

PodDemo 使用 `use_frameworks! :linkage => :static` 静态链接，保留 Xcode 脚本沙箱，避免嵌入动态框架时的写入权限问题。使用 CocoaPods 默认静态库的项目可以保持原有配置。

用上面的 Git 依赖接入后，在 Podfile **同一个 target** 内加上以下构建阶段。
第一个输入是 Pod 目录，后面逐个列出需要扫描的服务头文件。修改 Podfile 后执行
`pod install`，打开生成的 `.xcworkspace`。

```ruby
script_phase :name => 'Generate NativeAIPilot bindings',
  :execution_position => :before_compile,
  :input_files => ['$(PODS_ROOT)/NativeAIPilot', '$(SRCROOT)/EchoService.h'],
  :output_files => ['$(DERIVED_FILE_DIR)/NAPBindings.h'],
  :script => 'bash "$SCRIPT_INPUT_FILE_0/tools/swift-plugin/objc.sh"'
```

在 [EchoService.h](examples/PodDemo/EchoService.h) 中声明方法。文件名必须与类名一致。

```objc
#import <NativeAIPilot/NAPCore.h>

@interface EchoService : NSObject
- (void)nap_echo:(NAPFields *)input completion:(NAPCompletion)finish
    NAP_CAPABILITY("demo.echo", "回显消息", "text", "text", "app,ai");
@end
```

实现方法后，在宿主中依次导入服务头文件和 `NAPBindings.h`，再调用
`NAPInstallEchoService(pilot, service, @"app", &error)`。每个服务生成一个安装函数。
AI 使用单独的注册表和 `@"ai"` 入口，工具目录由 `NAPGeneratedAITools()` 提供。
修改声明后直接重新构建即可。移除最后一个声明时，同时移除对应的脚本输入。

本版仅解析依赖系统框架与 NAPCore 的独立头文件。构建脚本不继承宿主的自定义宏与私有头文件搜索路径。
若要生成 Swift App Intent，使用下方 Swift 插件或已有的完整生成脚本。
可以从仓库根目录运行以下命令体验本地开发 Pod。

```sh
cd examples/PodDemo
pod install
open PodDemo.xcworkspace
```

## Swift 自动生成插件

在 Xcode 给 Swift 目标链接 NAPCore，并在 **Build Phases → Run Build Tool Plug-ins**
添加 **NAPPlugin**。首次构建时请核对插件来源。插件使用完整 Xcode 提供的 Swift 工具链，
无需单独安装 Cargo、Rust 或 Python。

```swift
import NAPCore

final class MessageService {
    /// @NAP demo.echo|回显消息|text|text|app,ai
    func nap_echo(_ input: [String: String], completion: @escaping NAPCompletion) {
        completion(input, nil)
    }
}

let pilot = NAPPilot(authorizer: { $0 == "demo.echo" })
try NAPBindings.install(on: pilot, service: MessageService())
```

声明从左到右依次是能力 ID、标题、输入字段、输出字段和允许的入口。字段或入口有多项时用逗号分隔。
插件读取文档注释，生成注册代码和 `NAPBindings.tools`。宿主显式安装服务，并在执行时鉴权。
AI 入口使用独立的 pilot，安装时传入 `source: .ai`。增加 `appIntent` 后还需由宿主实现
`PilotIntentHost.run`。每个目标只能有一个快捷指令提供者。

在 QuickStart.xcodeproj 选择 [PluginDemo](examples/QuickStart/Plugin/PluginDemo.swift)
查看完整示例。命令行可以运行 `swift run --package-path examples/PluginDemo PluginDemo`。
Swift 插件和 CocoaPods 构建阶段按目标选用。已有的手动注册及完整生成脚本继续保留。

## 体验语音、追问与智能查询

在完整安装 Xcode、iPhone 模拟器、Python 3 和 Cargo 的 Mac 上，从仓库根目录运行以下命令。

```sh
./scripts/demo-ios.sh
```

默认使用离线模拟模型和虚构订单。点击 **试试追问**，依次选择月份、商品，核对账号和查询条件后确认。
切换账号会清除旧结果。App Intent 需要 iOS 16 或更高版本。

要体验在线模式，可使用以下命令，把模型 ID 换成自己账号中支持工具调用的型号。
脚本在构建后隐藏输入临时凭据。发送前请核对目标服务，在线请求可能产生费用。

```sh
./scripts/demo-ios.sh --chat deepseek '<模型ID>'
```

- [在线模型和自定义网关配置](docs/integration.md#connect-a-model-with-pilotchat)
- [语音权限与离线识别](docs/integration.md#speak-a-query-on-ios)
- [声明式注册和代码生成](docs/integration.md#generate-bindings-from-a-service)

正式接入建议由宿主网关保管厂商密钥，客户端使用短期凭据。此 Alpha 版本的模型测试拦截了本地 HTTP 请求，
真实模型、真机语音和 Siri 仍需单独验证。公开接口与生成格式可能在正式版前调整。

## 验证构建

运行 `./scripts/test.sh` 检查生成器、原生 SDK、模型协议样例及两种语言的生成结果。
[CI](.github/workflows/ci.yml) 还会编译 iOS 示例并校验 CocoaPods 配置。
