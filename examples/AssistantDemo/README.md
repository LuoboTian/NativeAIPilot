# Pilot Studio · 工作室开放时间

在 iPhone 上试用 NativeAIPilot 的两种入口。App 内助手可以追问日期、展示提议并等待确认。系统快捷指令固定查询今天。两种入口共享同一项只读能力 `studio.hours`，可在 Swift 和 Objective-C 实现之间切换。

本例使用固定时间表和本地规则模拟模型提议。无需账号、网络服务或 API 密钥，只识别示例中的完整短句。

## 在手机上运行

1. 在 Mac 上用 Xcode 打开 [AssistantDemo.xcodeproj](AssistantDemo.xcodeproj)，选择 AssistantDemo、自己的签名团队和运行 iOS 16 或更高版本的 iPhone。工程直接引用仓库内的 Swift 包。
2. 运行后打开 **Pilot Studio**，选择 **Swift**，打开「允许查询开放时间」。普通安装首次运行时这个开关默认关闭。
3. 点「体验追问」，选「明天」，核对服务实现和日期，再点「确认」。预期显示 `10:00–20:00`，服务调用数增加一次。
4. 切换到 **Objective-C**，点「今日」并确认。预期显示 `10:00–18:00`。再试一次，在确认页点「拒绝」或「取消」，调用数应保持不变。

也可以从输入框发送下列文字，无需标点。

| 输入 | 可以观察到什么 |
| --- | --- |
| 今天几点开门 / 明天几点开门 | 先核对查询提议，确认后才调用服务 |
| 工作室几点开门 | 补选今天或明天，再确认 |
| 查天气 | 提示当前能力范围，不调用服务 |
| 模拟异常 | 本地提供方给出无效日期，校验拦截提议 |
| 模拟服务失败 | 确认后服务返回错误，调用数仍增加一次 |

调用数记录本次进程内实际进入服务处理逻辑的次数。切换测试会话不会清零。试着在确认前修改问题、关闭权限或切换会话，原提议会失效。提议和确认共享 60 秒时限。

## 从系统「快捷指令」运行

1. 先正常打开 Pilot Studio，选择要体验的服务并允许查询。普通运行会在本机保存这两项设置。自动化 QA 会话使用独立配置，请退出该会话后从主屏幕重新打开 App。
2. 点页面底部的系统快捷指令入口，或直接打开 iPhone 的「快捷指令」App。找到 **Pilot Studio**，点「今日开放时间」。也可以新建一条快捷指令，搜索并添加「查询今日开放时间」动作，再点运行。操作方式见 [Apple 快捷指令指南](https://support.apple.com/guide/shortcuts/run-a-shortcut-from-the-app-apd5ba077760/ios)。
3. 在系统界面查看结果，预期为 `10:00–18:00`。如需在自建快捷指令中显示文本，可在查询动作后添加「显示结果」，使用上一步输出。关闭 App 内查询权限后再运行，应提示先允许查询。

「在 App 内试运行今日查询」会直接调用同一个 `perform()`，方便调试结果和错误处理。系统派发和设备认证需要从「快捷指令」运行才能验证。示例使用 [Apple 的 requiresLocalDeviceAuthentication 策略](https://developer.apple.com/documentation/appintents/intentauthenticationpolicy/requireslocaldeviceauthentication)，设备锁定时系统要求先解锁。宿主还会检查查询权限、受保护数据是否可用以及当前会话。

## 在自己的项目中接入

从 Swift 包选择 `NAPCore` 和 `PilotAI`。在宿主注册只读能力，输入为 `day`，允许值为 `today` 或 `tomorrow`，返回字段为 `hours`。本地提供方只能提议工具 `studio_hours`，由宿主把它映射到 `studio.hours`，核对原问题与参数，展示确认页。系统入口单独注册固定的今日查询。

以下是本例的组装代码。使用示例中的服务类，调用方提供实时授权判断和计数回调，在主线程持有服务并管理会话。

**Swift** · [StudioServices.swift](StudioServices.swift) 通过 `objc` 切换实现。

```swift
@MainActor
func makeServices(useOC: Bool, canRead: @escaping () -> Bool,
                  didRead: @escaping () -> Void) throws -> StudioServices {
    try StudioServices(objc: useOC, authorize: canRead, didRead: didRead)
}
```

**Objective-C** · [StudioOC.m](StudioOC.m) 独立实现提供方、工具声明和能力注册。已有 OC 项目也可以直接初始化服务。

```objc
#import "StudioOC.h"

StudioOC *MakeServices(BOOL (^canRead)(void), dispatch_block_t didRead, NSError **error) {
    return [[StudioOC alloc] initWithAuthorize:canRead didRead:didRead error:error];
}
```

- [StudioModel.swift](StudioModel.swift) 展示如何调用 `assistant.submit`、保存一次性确认回调、在权限变化时调用 `invalidateSession()` 并忽略过期结果。接入真实服务时，授权回调应检查当前账号和资源权限。
- [StudioIntent.swift](StudioIntent.swift) 用 Swift 定义 App Intent 和系统入口，底层可调用 Swift 或 OC 服务。仅向系统提供固定的今日查询。
- [StudioScreen.swift](StudioScreen.swift) 包含输入、追问、确认和快捷指令入口。离线提供方遵循 `NAPModelProvider`，替换为真实模型时应保留参数校验与执行前的授权检查。

## 可选的开发检查

在仓库根目录执行 `./scripts/test-assistant.sh --build-only` 做无签名构建检查。使用已配对的 iPhone 和开发签名时可运行 `./scripts/test-assistant.sh --device`。真机脚本会安装并启动独立示例包 `org.nativeaipilot.AssistantDemo`。普通手动体验无需开启 `NAP_DEVICE_QA`。

真机脚本需要 Mac、Xcode、Rust、Python 3.9+ 和 `websockets>=15,<16`。开启 iPhone 开发者模式，通过 USB 连接并解锁。在终端通过 `xcrun devicectl list devices` 查找设备，使用有效的开发描述文件。

```sh
export NAP_DEVICE='YOUR_COREDEVICE_IDENTIFIER'
export DEVELOPMENT_TEAM='YOUR_TEAM_ID'
./scripts/test-assistant.sh --device
```

自动化会话只公开固定的模拟操作和六个状态字段，测试授权不会写入日常设置。系统派发和锁屏另有手工步骤，需使用上述 QA 包。以下两组命令依次执行，每次启动只读取当轮匿名计数。把 `RUN` 替换为对应启动命令打印的随机编号。

```sh
python3 tests/assistant_system.py lock --device "$NAP_DEVICE" --start
# 保持应用在前台，按侧键锁屏约 20 秒，再解锁返回应用
python3 tests/assistant_system.py lock --device "$NAP_DEVICE" --check RUN

python3 tests/assistant_system.py system --device "$NAP_DEVICE" --start
# 手动打开查询权限，在快捷指令 App 分别调用 Swift 和 Objective-C
python3 tests/assistant_system.py system --device "$NAP_DEVICE" --check RUN
```

锁屏检查仅在系统实际报告[受保护数据不可用](https://developer.apple.com/documentation/uikit/uiapplication/isprotecteddataavailable)时执行，验证两种原生服务的宿主保护和零次读取。未获得该信号时检查不通过。系统检查只统计外部进入的 App Intent，应用内试运行不计数。每组检查均需保持同一进程。参见 [JUnit 输出](../../docs/junit.md)和[验收记录](../../docs/memory/NAP-108.md)。
