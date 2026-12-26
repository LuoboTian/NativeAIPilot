# NativeAIPilot

[简体中文](README.zh-CN.md) · [Integration guide](docs/integration.md) · [Changelog](CHANGELOG.md) · [MIT](LICENSE) · [GitFlow](CONTRIBUTING.md)

Give AI the ability to use native apps. Register a read-only action once,
then call it from your own UI, an App Intent or a model-assisted workflow.
Your app decides which actions are visible, who may run them and what to show.

**0.1.0-alpha.4** · Swift and Objective-C · iOS 15+ · macOS 12+ via Swift Package Manager

[Experimental external agent demo (SwiftUI, UIKit, CLI and MCP)](docs/agent.md) · inspect Swift and Objective-C through one read-only session and compare snapshots on a paired iPhone. [USB streaming, deltas and guarded execution](docs/agent-live.md) · [Register directly from Objective-C](docs/agent.md#objective-c).

## Run a native action

Open [QuickStart.xcodeproj](examples/QuickStart/QuickStart.xcodeproj) in Xcode.
Choose [SwiftDemo](examples/QuickStart/Swift/QuickStart.swift) or
[ObjectiveCDemo](examples/QuickStart/ObjectiveC/main.m) and run on an iPhone
simulator. Edit the message and tap **Run demo.echo**. Both apps use the
local NAPCore package. No credentials, model, Rust or Python are required.

## Install in another app

In Xcode, choose **File → Add Package Dependencies**. Enter
`https://github.com/LuoboTian/NativeAIPilot.git`, select **Exact Version**
`0.1.0-alpha.4` and link **NAPCore**. Start with the core and add only
the products you need.

| Swift package product | CocoaPods subspec | Purpose |
| --- | --- | --- |
| PilotDebug | — | Observe state and operate authorized UI in a separate iOS QA target |
| NAPCore | Core | Register, authorize and execute native actions |
| PilotNLU | NLU | Match text against local rules and vocabulary |
| PilotSpeech | Speech | Capture speech on supported iOS devices |
| PilotAI | AI | Filter tools, validate proposals and request user approval |
| PilotChat | Chat | Send non-streaming Chat Completions or Messages requests |

For CocoaPods, add the following inside your app target and run `pod install`.
This release is distributed directly from Git. The pod module is
`NativeAIPilot`. Use `NativeAIPilot` without a suffix for all five modules.

```ruby
pod 'NativeAIPilot/Core',
    :git => 'https://github.com/LuoboTian/NativeAIPilot.git',
    :tag => '0.1.0-alpha.4'
```

### Swift example

```swift
import NAPCore // CocoaPods: import NativeAIPilot

func echo(_ text: String) async throws -> String? {
    let pilot = NAPPilot(authorizer: { $0 == "demo.echo" })
    let action = NAPCapability(id: "demo.echo", title: "Echo",
                               inputKeys: ["text"], outputKeys: ["text"]) { input, finish in
        finish(input, nil)
    }
    try pilot.registerCapabilities([action])
    let output = try await pilot.execute("demo.echo", input: ["text": text])
    return output["text"]
}
```

For Objective-C, see the [registration example](docs/integration.md#use-napcore).
In an app, keep the pilot for the session and register once. Use the host's
live permissions in the authorizer and verify resource ownership in the service.

## Generate Objective-C bindings with CocoaPods

PodDemo uses `use_frameworks! :linkage => :static` so the app can keep Xcode script sandboxing enabled without an embed step for dynamic frameworks. The default CocoaPods static library setup also works.

Add the following **inside the same Podfile target** as the Git dependency
above. List one header per service after the pod directory. Run `pod install`
and open the workspace. CocoaPods adds a build phase before compilation.

```ruby
script_phase :name => 'Generate NativeAIPilot bindings',
  :execution_position => :before_compile,
  :input_files => ['$(PODS_ROOT)/NativeAIPilot', '$(SRCROOT)/EchoService.h'],
  :output_files => ['$(DERIVED_FILE_DIR)/NAPBindings.h'],
  :script => 'bash "$SCRIPT_INPUT_FILE_0/tools/swift-plugin/objc.sh"'
```

Declare an instance method in [EchoService.h](examples/PodDemo/EchoService.h).

```objc
- (void)nap_echo:(NAPFields *)input completion:(NAPCompletion)finish
    NAP_CAPABILITY("demo.echo", "Echo a message", "text", "text", "app,ai");
```

Import `EchoService.h` before `NAPBindings.h`. Call
`NAPInstallEchoService(pilot, service, @"app", &error)` once per registry.
The generated header also exposes `NAPGeneratedAITools()`. The [CocoaPods
example](examples/PodDemo) uses a local path. See the [integration guide](docs/integration.md#objective-c-build-phase)
for setup and limits. Manual registration remains available without a script.

## Generate bindings in a Swift target

Link NAPCore and add **NAPPlugin** to the target's **Run Build Tool Plug-ins**
phase in Xcode. See [PluginDemo](examples/QuickStart/Plugin/PluginDemo.swift)
in QuickStart.xcodeproj or run `swift run --package-path examples/PluginDemo PluginDemo`
on a Mac with full Xcode. The plugin uses the host Swift toolchain and
requires no separate Rust or Python installation.

```swift
import NAPCore

final class MessageService {
    /// @NAP demo.echo|Echo a message|text|text|app,ai
    func nap_echo(_ input: [String: String], completion: @escaping NAPCompletion) {
        completion(input, nil)
    }
}

let pilot = NAPPilot(authorizer: { $0 == "demo.echo" })
try NAPBindings.install(on: pilot, service: MessageService())
```

The declaration is a build-time documentation directive. The plugin generates
registration helpers and a local tool catalog. An optional `appIntent` source
also generates an App Intent and shortcut. The host still chooses the registry,
provides the service and authorizes each call. [Plugin setup and limitations](docs/integration.md#swift-build-tool-plugin)

## Try the full demo

```sh
./scripts/demo-ios.sh
```

Use macOS with full Xcode, an iPhone simulator, Python 3 and Cargo. The
demo builds the registration code and App Intents locally. Tap **试试追问**,
choose a month and product, and approve the proposed action. The default
fixture runs offline with fictional orders. App Intents require iOS 16+.

- [Connect DeepSeek, OpenAI, Claude or a compatible gateway](docs/integration.md#connect-a-model-with-pilotchat)
- [Configure on-device speech](docs/integration.md#speak-a-query-on-ios)
- [Generate bindings from a service](docs/integration.md#generate-bindings-from-a-service)

Use a gateway and short-lived credentials in production. Never ship a
provider secret. Live model behavior and physical-device speech recognition
remain integration checks for the host.

## Verify a checkout

Run `./scripts/test.sh` for generator tests, native SDK tests, offline HTTP
fixtures and cross-language binding checks. [CI](.github/workflows/ci.yml)
also builds the iOS examples and validates the podspec.
