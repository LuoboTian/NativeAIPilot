# NativeAIPilot

[简体中文](README.zh-CN.md) · [Integration guide](docs/integration.md) · [Changelog](CHANGELOG.md) · [MIT](LICENSE)

Give AI the ability to use native apps. Register a read-only action once,
then call it from your own UI, an App Intent or a model-assisted workflow.
Your app decides which actions are visible, who may run them and what to show.

**0.1.0-alpha.1** · Swift and Objective-C · iOS 15+ · macOS 12+ via Swift Package Manager

## Run a native action

Open [QuickStart.xcodeproj](examples/QuickStart/QuickStart.xcodeproj) in Xcode.
Choose [SwiftDemo](examples/QuickStart/Swift/QuickStart.swift) or
[ObjectiveCDemo](examples/QuickStart/ObjectiveC/main.m) and run on an iPhone
simulator. Edit the message and tap **Run demo.echo**. Both apps use the
local NAPCore package. No credentials, model, Rust or Python are required.

## Install in another app

In Xcode, choose **File → Add Package Dependencies**. Enter
`https://github.com/LuoboTian/NativeAIPilot.git`, select **Exact Version**
`0.1.0-alpha.1` and link **NAPCore**. Start with the core and add only
the products you need.

| Swift package product | CocoaPods subspec | Purpose |
| --- | --- | --- |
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
    :tag => '0.1.0-alpha.1'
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
