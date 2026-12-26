# NativeAIPilot integration guide

[Quick start](../README.md) · [简体中文](../README.zh-CN.md)

Register native app actions and call them through a small Objective-C SDK.
By default the iOS demo runs locally with sample orders and a generated App Intent. It needs no account,
model service, or network connection at runtime.

## Run the demo

Use macOS with full Xcode, an installed iPhone simulator, Python 3 and Cargo.
The core supports iOS 15+. The demo shortcut requires iOS 16+.
The first build may download Rust dependencies.

```sh
./scripts/demo-ios.sh
```

The script prefers a booted iPhone. Pass a simulator UDID as its first
argument to choose one. You can also open `examples/ios/PilotDemo.xcodeproj`
and run the PilotDemo scheme.

1. Keep the sample text **帮我查一下上个月买的耳机物流** and tap **查询物流**.
   The result shows the parsed command and the local shipment status.
2. Select **已签收** and query again. The status changes to match the local order.
3. Turn off **模拟登录** and retry. The app asks you to sign in and the service
   call count stays at two. Turn it back on before trying the shortcut.
4. In Shortcuts, look for PilotDemo → 查询物流. Use 耳机 for keyword and 上个月
   for period. The shortcut returns only the shipment summary. Try 鼠标 for
   multiple matches or 键盘 for no match. The login switch uses local demo
   preferences. Production apps must check their own session and permissions.

## Try PilotAI with a simulated model

Tap **智能查询 · 模拟模型** with the default text, or paste
**我上月入手的那副耳机，快递送到了吗？**. Review the account, month and
item, then tap **确认查询**. Switch to **账号 B** to query a different
sample order. The demo starts with account A on each cold launch.

Tap **试试追问** to start with **帮我查物流**. Choose **上个月** and an
item. Each choice creates a new, visible query. The service counter stays
unchanged until approval. Edit the query, switch accounts or tap **取消**
to discard a pending proposal. The [fixture provider](../examples/ios/ShipmentAI.m) uses
a small set of exact phrases. No model runs and no data leaves the app.
Typed and spoken queries never fall back to this provider automatically.

Link **PilotAI** to use the adapter. It depends on **NAPCore**. Generate
the headers below, create a dedicated registry, and keep the assistant
alive for the session.

```objc
@import PilotAI;
#import "NAPGenerated.h"
#import "NAPAITools.h"

NAPPilot *aiPilot = [[NAPPilot alloc] initWithAuthorizer:authorize];
if (NAPInstallForSource(aiPilot, service, @"ai", &error)) {
    self.assistant = [[NAPAssistant alloc] initWithPilot:aiPilot
        tools:NAPGeneratedAITools() policy:policy validate:validate provider:provider];
    [self.assistant submit:text review:review completion:completion];
}
```

- The host supplies `policy` to hide tools (return nil) or narrow input
  fields to lists of allowed values. The provider receives the submitted
  text and visible input definitions only. The host must approve any data
  transfer before submitting text to an external provider.
- Implement [NAPModelProvider](../sdk/ios/PilotAI/include/PilotAI.h) to return
  one complete, immutable response. Reject duplicate JSON keys, multiple
  calls and truncated replies before converting wire data to a dictionary.
  A call looks like `{"kind":"call","tool":"shipment_lookup","arguments":{"keyword":"耳机","period":"lastMonth"}}`.
  A `clarify` reply names a tool and a nonempty `missing` field list.
  Read validated names from `error.userInfo[NAPAIMissingFieldsKey]` on
  `NAPAINeedsInput`. Let the user supply missing details and submit a fresh
  query. An `unsupported` reply contains only its kind.
- The assistant checks the proposed call against the visible tools and
  current policy. The host's `validate` block verifies the arguments against
  the original text. NAPCore checks permissions before calling the service.
  The optional `NAPProposalReview` block receives the identifier, frozen
  arguments and a decision block. Show the proposal in host UI and invoke
  `decide(YES)` or `decide(NO)`. Only the first response counts. Approval
  rechecks policy and validation locally. Results go to the host. Use
  `submit:completion:` only when the host permits immediate execution.
- Submit and cancel on the main thread. A new query supersedes the prior
  one. The shared deadline includes review time and defaults to 15 seconds.
  The demo sets `timeout` to 60 seconds. Call `invalidateSession` on every
  sign-out or identity transition, including a switch back to the original
  account. This cancels pending work and suppresses queued results. Clear
  previous UI state and dismiss any prompts. Cancellation cannot undo a dispatched
  read. See the [demo controller](../examples/ios/main.m) for an example.

## Connect a model with PilotChat

**PilotChat** is an optional Swift package product for iOS and macOS. It
implements `NAPModelProvider` with two non-streaming HTTPS formats. Choose
a model that supports function calling. The following routes use the
providers' documented formats. Tests intercept HTTP locally and do not
establish live model compatibility.

| Demo option | Format | Full endpoint |
| --- | --- | --- |
| `deepseek` | [Chat Completions](https://api-docs.deepseek.com/guides/tool_calls/) | `https://api.deepseek.com/chat/completions` |
| `openai` | [Chat Completions](https://developers.openai.com/api/reference/resources/chat/subresources/completions/methods/create) | `https://api.openai.com/v1/chat/completions` |
| `claude` | [Messages](https://platform.claude.com/docs/en/api/messages/create) | `https://api.anthropic.com/v1/messages` |
| Custom HTTPS URL | Chat Completions | Exact endpoint including any prefix and path |

For a local simulator experiment, replace the model placeholder with the
ID available to your account. The script asks for a temporary credential
after the build. Verify the destination before entering it. Do not put
tokens in command arguments, shared schemes or source files.

```sh
./scripts/demo-ios.sh --chat deepseek '<model-id>'
./scripts/demo-ios.sh --chat openai '<model-id>'
./scripts/demo-ios.sh --chat claude '<model-id>'
./scripts/demo-ios.sh --chat 'https://gateway.example.org/v1/chat/completions' '<model-id>'
```

The debug app reads `NAP_CHAT_ENDPOINT`, `NAP_CHAT_MODEL`, `NAP_CHAT_FORMAT`
(`chat` or `messages`) and `NAP_CHAT_TOKEN` from the launched process
environment. Other local debugging tools may see this credential. Run
`./scripts/demo-ios.sh` without flags to replace the process with the
offline demo. The Release demo ignores these variables.

Tap **智能查询 · 在线模型**. Inspect the destination and query before
choosing **允许本次发送**. Each submission, including a follow-up, sends
the current text, system instructions and filtered tool definitions.
Provider charges may apply. The demo asks for separate approval before
calling the native service. Plain model text cannot become an order
status. The app never sends the service result back to the model.

For production, use a host-controlled gateway with short-lived credentials.
Keep vendor secrets on the server. Inject the provider into the existing
assistant in place of the fixture.

```objc
@import PilotChat;

NAPChatProvider *provider = [[NAPChatProvider alloc]
    initWithEndpoint:gatewayURL model:modelID format:NAPChatCompletions
    credential:^NSString *{ return [session currentAccessToken]; }];
```

Use a complete HTTPS URL without user info, query or fragment. Chat uses
Bearer authentication. `NAPClaudeMessages` uses `x-api-key` and the
`2023-06-01` version header. Redirects are refused. Responses are capped
at 256 KiB. The adapter accepts one function call or one Messages
`tool_use` block. It reserves `nap_request_details` for clarification.
Streaming, parallel tools, the Responses API and provider-specific
auth schemes need separate adapters. Review the host's language checks
before adding new domains. The demo only recognizes a limited set of
Chinese product and time expressions.

## Speak a query on iOS

On a device with on-device Mandarin recognition, tap **语音查询**, grant
speech and microphone access, and wait for **请说话**. Say “上个月买的耳机到哪了？”
and tap **结束并查询**. The demo sends only a final transcript through the
same parser and authorization checks as a typed query. **取消** or moving
the demo into the background discards the session. If recognition is
unavailable, use the text field.

Link **PilotSpeech** separately for iOS 15+. Add user-facing explanations
for `NSMicrophoneUsageDescription` and `NSSpeechRecognitionUsageDescription`
to the host Info.plist. Keep one strong reference to a fresh session per
utterance. Use the main thread for all calls.

```objc
@import PilotSpeech;

self.speech = [[PilotSpeech alloc] initWithLocale:[NSLocale localeWithLocaleIdentifier:@"zh-CN"]];
__weak typeof(self) weakSelf = self;
[self.speech startWithReady:^{
    [weakSelf showRecordingUI];
} completion:^(NSString *text, NSError *error) {
    weakSelf.speech = nil;
    if (error) [weakSelf showSpeechError:error];
    else [weakSelf submitQuery:text];
}];
```

Call `finish` to end recording or `cancel` to discard it without a callback.
Capture stops after 12 seconds at most, with up to 5 seconds for a final
result. The host must grant exclusive use of the audio session during
capture. The module deactivates it and restores the previous category,
mode and options. The host manages resuming any previous playback.

Recognition requires on-device support for the selected locale. There is
no server fallback. The SDK does not save audio or transcripts. Simulator
UI tests inject results and errors. Check microphone input, permission
prompts, interruption and offline recognition on a physical device.

## Parse text offline

Link the optional **PilotNLU** Swift package product to match text against
host-defined rules. The [demo rules](../examples/ios/ShipmentLanguage.h) accept
a limited Chinese vocabulary. Try these inputs in the app with login enabled.

| Text | Result |
| --- | --- |
| 帮我找到上个月购买的耳机，查看一下物流信息。 | Configured shipment status |
| 上月的蓝牙耳机到哪了？ | Same order as 耳机 |
| 上个月买的鼠标到哪了？ | Multiple orders |
| 查询上月键盘的快递 | No order |
| 帮我查一下物流 | No dispatch |

Each trusted regular expression matches the entire trimmed utterance.
Named captures map through field-specific dictionaries to canonical strings.
For example, 上月 and 上个月 both become `lastMonth`. Empty input, text longer
than 256 UTF-16 units, unknown phrases and conflicting commands return `nil`.
Keep patterns simple and bounded. Never load patterns from user input.

```objc
PilotNLU *language = ShipmentLanguage(); // Demo rules
NAPCommand *command = [language parse:@"上个月的耳机物流"];
if (command) {
    [pilot execute:command.identifier input:command.input completion:finish];
}
```

The parser returns a candidate only. Use the app registry for in-app text
and check access on every call. Speech capture and general-purpose language
models are outside this module.

## Use NAPCore

Add this repository as a Swift package and link the **NAPCore** library.
The library uses Foundation and Objective-C blocks. Manual registration
does not require Cargo.

```objc
@import NAPCore;

NAPPilot *pilot = [[NAPPilot alloc] initWithAuthorizer:^BOOL(NSString *identifier) {
    return [identifier isEqualToString:@"demo.echo"];
}];
NAPCapability *echo = [[NAPCapability alloc]
    initWithID:@"demo.echo" title:@"Echo"
    inputKeys:@[@"text"] outputKeys:@[@"text"]
    handler:^(NAPFields *input, NAPCompletion finish) {
        finish(input, nil);
    }];

NSError *error = nil;
if ([pilot registerCapabilities:@[echo] error:&error]) {
    [pilot execute:@"demo.echo" input:@{@"text": @"Hello"}
        completion:^(NAPFields *output, NSError *failure) {
            NSLog(@"%@", failure.localizedDescription ?: output[@"text"]);
        }];
}
```

Registration is atomic per batch. The SDK checks the exact set of string
fields and calls the host authorizer before dispatching a valid request.
The host is responsible for authentication, resource access checks, and
dispatching UI updates to the main thread. Handlers must finish their work
by calling the completion block. Only the first response is forwarded.

## Objective-C build phase

From the repository root, run `cd examples/PodDemo`, `pod install`, then
`open PodDemo.xcworkspace`. Run PodDemo on an iPhone simulator. The app
calls the generated echo action at startup and shows one AI tool. The
second method is app-only. No Python, Cargo or external model is needed.

For a separate app, copy the [Git dependency and script phase](../README.md#generate-objective-c-bindings-with-cocoapods)
into the same Podfile target. Input zero must point at the installed pod
directory. The [local example](../examples/PodDemo/Podfile) uses the checkout
instead. Add each service header as a separate input and rerun `pod install`
after changing the list. This is a host build phase, so each app target has
its own input list and generated header in Derived Sources.

- Each input must be named after its Objective-C class. Declare at least one
  `NAP_CAPABILITY` on an instance method using the sample signature. Use
  comma-separated string keys and sources. All actions must include `app`.
- The phase uses the Xcode toolchain to parse standalone headers with Clang
  and generate bindings using the same validation and catalog code as the
  Swift plugin. Keep implementation-only dependencies in .m files. Avoid
  custom preprocessor conditions and third-party imports in service headers.
- In the composition .m file import every service header first, then
  `#import "NAPBindings.h"`. Use `NAPInstall<ClassName>` for each service.
  Pass a trusted source and a separate pilot for each entry point. Check
  the return value before accepting commands. Only AI-enabled declarations
  appear in `NAPGeneratedAITools()`.
- The phase generates an Objective-C header only. The `appIntent` source
  allows an existing host bridge to register a service. For Swift intent
  generation use the Swift plugin or the full generator below.
- A service with no remaining declarations fails the build. Remove its
  input and installation call, or remove the phase if no services remain.

## Swift build tool plugin

Use **NAPPlugin** with a Swift target built on macOS with full Xcode.
It runs SwiftSyntax from the active toolchain. Keep Xcode selected for
command-line tools. No external compiler download or model request is needed.
For an Xcode app, link NAPCore, then add NAPPlugin to the app target under
**Build Phases → Run Build Tool Plug-ins**. Review the plugin before enabling it.
For a Swift package target, use this dependency and target configuration.

```swift
// Package dependencies
.package(url: "https://github.com/LuoboTian/NativeAIPilot.git", exact: "0.1.0-alpha.4")

// Target
.executableTarget(
    name: "MyApp",
    dependencies: [.product(name: "NAPCore", package: "NativeAIPilot")],
    plugins: [.plugin(name: "NAPPlugin", package: "NativeAIPilot")]
)
```

Follow the [executable example](../examples/PluginDemo/Sources/PluginDemo/main.swift).
Put `/// @NAP id|title|inputs|outputs|sources` above an accessible instance method
on a top-level Swift class. Use the exact signature
`func nap_name(_ input: [String: String], completion: @escaping NAPCompletion)`.
Declare comma-separated required string fields. Leave the field list empty
for a parameterless action. The title cannot contain a pipe. The class and
method must be visible to another file in the same module. Conditional
declarations, extensions and nested services are unsupported.

- Call `try NAPBindings.install(on: pilot, service: service)` once per service.
  Registrations are atomic per service. The default source is `.app`.
- Keep AI and App Intent registries separate. Pass `source: .ai` or
  `source: .appIntent` explicitly. Only AI-enabled actions enter the target-wide
  `NAPBindings.tools` catalog. Filter the catalog with host policy and install
  all corresponding services before exposing tools.
- For `appIntent`, implement `PilotIntentHost.run(_:input:)` in the same target
  to authorize the user and return a safe string. The plugin emits one
  AppShortcutsProvider. Avoid adding a second provider to that target.
  See the [SwiftUI example](../examples/QuickStart/Plugin/PluginDemo.swift).
- The build fails on duplicate flattened names, invalid fields and missing
  declarations. Remove the plugin from a target when removing its last action.
  Generated Swift is scoped to the build directory. Do not commit it.
- Use the Swift plugin or the script pipeline below for a given target.
  The plugin emits Swift source directly. The script pipeline also exports
  standalone JSON and Objective-C headers. The optional CocoaPods phase generates Objective-C bindings separately.

## Generate bindings from a service

The demo uses a single declaration on the Objective-C service method.

```objc
- (void)nap_lookupShipment:(NAPFields *)input completion:(NAPCompletion)finish
    NAP_CAPABILITY("shipment.lookup", "查询物流", "keyword,period", "status", "app,ai,appIntent");
```

Arguments specify the stable ID, title, required input keys, required output
keys and allowed entry points. Use `app` alone for an internal action. Opt in
to `ai` for a tool description and `appIntent` for a Swift intent and shortcut.
The generator accepts version-one read actions with flat string fields.

```sh
./scripts/generate.sh .build/generated
./scripts/generate.sh .build/swift-example tests/SwiftShipment.swift SwiftShipment
```

The [Objective-C sample](../examples/ios/ShipmentService.h) uses a Clang
annotation. The [Swift sample](../tests/SwiftShipment.swift) uses a
`/// @NAP` documentation directive parsed with SwiftSyntax and an Objective-C
compatible method signature. This is a build-time directive, not a Swift macro.
The current extractor handles one named class at a time and uses the macOS
SDK for header parsing. Keep the declaration header Foundation-only. The
Swift extractor uses the SwiftSyntax modules shipped in Xcode's host toolchain.
Tested with Xcode 26.1.1.

| Output | Purpose |
| --- | --- |
| `capabilities.json` | Shared input to the Rust generator |
| `NAPGenerated.h` | Objective-C protocol and static registration helpers |
| `NAPAITools.h` | Local mapping from tool names to authorized read-only capability declarations |
| `tools.json` | Tool descriptions with strict input and output schemas |
| `NAPIntents.swift` | System actions that call the app's PilotIntentHost |

The Xcode build phase generates these files under Derived Sources. The app
uses `NAPInstallGenerated`. The [intent bridge](../examples/ios/IntentBridge.h)
uses a separate registry for the appIntent source, even on cold launch.
Choose the source in trusted host code. Do not accept it from tool arguments.
Both registries bind the same service. The registry retains handlers, so
avoid retaining the pilot from the service.

The core and generator emit no model requests. A tool description alone
cannot execute an action. No Rust library is linked into the app.

## Tests

Run `./scripts/test.sh` for Rust tests, native tests, the Swift package build,
cross-language output comparison and direct invocation of the generated
intent on macOS. For the UI flow, select an iPhone simulator and run Product →
Test in the PilotDemo scheme. Test Siri recognition separately on a device.
