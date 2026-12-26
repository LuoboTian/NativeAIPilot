# NativeAIPilot

[简体中文](README.zh-CN.md) · [Integration guide](docs/integration.md) · [Changelog](CHANGELOG.md) · [MIT](LICENSE) · [GitFlow](CONTRIBUTING.md)

Expose approved, read-only Swift and Objective-C services to assistants and Shortcuts. In a separate QA build, let a Mac agent operate your app, verify state and trace a stale value across SDKs.

**Published 0.1.0-alpha.4** · Swift and Objective-C · iOS 15+ · Core libraries on macOS 12+ via Swift Package Manager

[Five-SDK demo](examples/ModuleDemo/README.md) · [Capability catalog and 22 tools (中文)](docs/capabilities.md) · [Roadmap (中文)](ROADMAP.md) · [Device results (中文)](docs/memory/NAP-107.md)

## What can I build?

| Use case | Try it |
| --- | --- |
| Automated QA | Click a control, wait for the expected UI, then check app state via [CLI or MCP](docs/agent.md). The development host also supports [typed assertions, restart checks and pause](docs/agent-audit.md). |
| Multi-SDK diagnostics | Compare authorized fields across five SDKs to see which component still serves a previous account generation. [Swift and Objective-C demo](examples/ModuleDemo/README.md) |
| In-app assistants | Match local rules or validate a model-proposed query and ask for confirmation. [Try the simulated model](docs/integration.md#try-pilotai-with-a-simulated-model) |
| System shortcuts | Route generated Swift App Intents to existing native services. [Intent adapter](examples/ios/PilotIntentHost.swift) |
| SDK tooling | Generate registration code and tool descriptions with the [Swift plugin](examples/QuickStart/Plugin) or [Objective-C build phase](examples/PodDemo). |

### Developer preview on develop

- [Try Pilot Studio](examples/AssistantDemo/README.md) on iOS 16+. Ask for opening hours, pick a day and review the query. Run today's lookup from Shortcuts, then switch between Swift and Objective-C. The sample uses an offline model fixture and a fictional schedule.
- [Trace an update across SDKs](docs/module-trace.md) with `modules.trace`. Check the event order between two snapshots and see whether the cache reused data or the player skipped an update.
- [Check upgrade compatibility](examples/SDKAuthor/README.md) with `nap-sdk-check --contract`. Compare public field types, dependencies and version pins. Each change includes a suggested next step.
- [Export JUnit XML](docs/junit.md) from iPhone regression runs with `--junit PATH`. Distinguish failed expectations, infrastructure errors and skipped cases without recording observed values.
- [Copy a Swift or Objective-C SDK adapter](examples/SDKAuthor/README.md) and run `./scripts/test-sdk-author.sh` on a Mac. Check module names, dependencies, pinned versions and exposed fields before integration.
- [Measure on a paired iPhone](docs/benchmark.md) with 10, 50 and 100 synthetic modules. [Results](docs/memory/NAP-106.md) include USB disconnect and re-pair checks.

## Reproduce stale content across five SDKs

**Unreleased develop preview.** Switch accounts and reproduce two ways a video can stay stale. A cache hit leaves the feed on generation 1. A dropped playback update leaves only the player behind. Repair each case and compare request counts. Only the cache case needs a new request. No backend, model or API key required.

```sh
git clone --branch develop https://github.com/LuoboTian/NativeAIPilot.git
cd NativeAIPilot
swift test --package-path examples/ModuleDemo/Mocks
```

Run the mock tests on a Mac, or open [ModuleDemo.xcodeproj](examples/ModuleDemo/ModuleDemo.xcodeproj) and run on a signed iPhone. For automated checks, follow the [device instructions](examples/ModuleDemo/README.md). PilotDebug is opt-in for a dedicated QA build via Swift Package Manager. Multi-SDK registration needs both app and host from the same development revision. For released features, pin the tag below.

## Run a native action

Open [QuickStart.xcodeproj](examples/QuickStart/QuickStart.xcodeproj) in Xcode.
Choose [SwiftDemo](examples/QuickStart/Swift/QuickStart.swift) or
[ObjectiveCDemo](examples/QuickStart/ObjectiveC/main.m) and select your development team.
Run on a paired iPhone. Edit the message and tap **Run demo.echo**. Both apps use the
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
