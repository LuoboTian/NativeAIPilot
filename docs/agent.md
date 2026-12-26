# External agent on a paired iPhone

PilotDebug is an experimental Swift Package Manager product available in `0.1.0-alpha.4`. Check out the same tag for the Mac host, bridge and tests. Use a trusted Mac, Xcode with a matching development signing profile, a current Rust toolchain, Python 3.9+ with `websockets>=15,<16`, and a paired, unlocked iPhone with Developer Mode enabled. Keep the device connected by cable and the demo in front.

The development host also supports [read-only checks across launches and operator pause](agent-audit.md) with an existing alpha.4 QA app. Build the host from this branch for those commands.

For a multi-SDK catalog, build both ends from develop and follow [ModuleDemo](../examples/ModuleDemo/README.md). Authorized sessions can correlate [module events](module-trace.md) with changes between two state snapshots using `modules.trace`. Use [the SDK author tool](../examples/SDKAuthor/README.md) to compare visible field types with a reviewed baseline.

## Run the physical device tests

```sh
xcrun devicectl list devices
export NAP_DEVICE='your-paired-device-identifier'
export DEVELOPMENT_TEAM='your-team-identifier'
./scripts/test-agent-device.sh
```

This builds the host and the unsigned device Release app, checks for debug markers, then signs, installs and relaunches **org.nativeaipilot.AgentDemo** with synthetic data. Check the selected device and bundle ID first. The demo remains installed for interactive use. Run `./scripts/test-agent-device.sh --release-only` for just the unsigned device Release check.

The default regression runs the Swift and Objective-C examples and the [UI and redacted capture tests](agent-ui.md). With this build installed, select one suite using `python3 -u tests/agent_device.py --device "$NAP_DEVICE" --objc` or `--swift`. Select `--surface` for page and capture tests only, `--live` for [streaming, deltas and goals](agent-live.md), or `--latency` for a same-build comparison with the legacy file transport.

### Interactive USB disconnect test

With the signed demo already installed, use the CoreDevice identifier from the Identifier column of `devicectl list devices`.

```sh
python3 -u tests/agent_device.py --device "$NAP_DEVICE" --cable
```

Wait for `READY`, unplug during the read loop, then leave the cable disconnected until the test reports `PASS physical disconnect`. Unlock and reconnect the same iPhone. The test checks that the old session stays offline and its snapshots are rejected in a newly paired session. Only the app session is paired again. The device's trust relationship with the Mac is unchanged.

## Register once

Link the PilotDebug SPM product only in an isolated QA target. Enable `NAP_DEVICE_QA` together with `DEBUG` for Swift and Objective-C **including the package targets**. The [device script](../scripts/test-agent-device.sh) shows the build settings. Release and ordinary device builds exclude this code. The launcher supplies the session environment. A normal app launch without it does nothing.

```swift
#if DEBUG && NAP_DEVICE_QA && os(iOS)
import PilotDebug

// Call from a SwiftUI task. Keep the model alive in the app.
@MainActor func observe(_ model: AnyObject) async throws {
    let session = PilotDebugSession(observing: ["cart": .init(model)])
    try await session.connect()
}
#endif
```

Use automatic discovery only for a dedicated model whose **entire contents** can be shared. Swift reflection can include private stored properties. With real business objects, limit access to exact leaf paths and check permissions on every request.

```swift
let cart = PilotRuntimeObject(model, allowed: ["items.0.quantity", "receipt.hasItems"])
let session = PilotDebugSession(observing: ["cart": cart], authorize: canObserve)
try await session.connect()
```

The read-only initializer grants only runtime and state observations plus capability discovery. It builds state from the same roots using flat keys such as `cart.items.0.quantity`. It denies all UI methods. With the existing `PilotDebugSession(authorize:state:runtime:page:)` initializer, the explicit JSON state provider stays independent of runtime registration. Keep it for custom state formats or interactive UI sessions. Call `stop()` when the data scope changes.

Swift class roots are weak. For structs, computed properties, `@Published` and SwiftUI state, return a live value or a small projection. The closure runs for each observation. Use side-effect-free providers, getters and custom mirrors.

```swift
let summary = PilotRuntimeObject { [weak model] in
    model.map { ["isLoading": $0.isLoading, "canSubmit": $0.canSubmit] }
}
```

### Objective-C

Use the same Swift Package Manager product. Import the module in the QA target's `.m` file. An Objective-C client needs no Swift wrapper of its own. For a completely shareable test fixture, keep both the model and session alive and start on the main thread.

```objc
#if DEBUG && NAP_DEVICE_QA
@import PilotDebug;

@interface CartQA : NSObject
@property (nonatomic, strong) NAPPilotDebugSession *session;
@end

@implementation CartQA
- (void)observeCart:(NSObject *)cart {
    [self.session stop];
    self.session = [[NAPPilotDebugSession alloc] initObservingObject:cart named:@"cart"];
    [self.session start];
}
@end
#endif
```

The session references the registered model weakly. Call `[self.session stop]` on the main thread when the scope ends. Create a new session for each pairing. For a real model, replace the initializer with an exact allowlist and a per-request policy. The host supplies `canObserve` as a `BOOL (^)(NSString *)` block.

```objc
NAPPilotRuntimeObject *root = [[NAPPilotRuntimeObject alloc]
    initWithObject:cart allowedPaths:[NSSet setWithArray:@[@"quantity", @"added"]]];
self.session = [[NAPPilotDebugSession alloc] initObserving:@{@"cart": root}
                                             authorize:canObserve];
```

Direct property registration reads supported scalar and string/number getters. For nested models, explicitly project safe values with `initWithAllowedPaths:provider:`. Return a live `NSDictionary` or `NSArray` on each observation, use a weak capture and avoid side effects or exceptions in the block. The same path and size limits apply. The read-only initializers deny UI methods.

See [ObjectiveCDemo.m](../examples/AgentDemo/ObjectiveCDemo.m) for the optional UIKit initializer. Only expose approved control identifiers. Update the revision when a control or its action changes. To launch the demo, prefix the bridge command below with `DEVICECTL_CHILD_NAP_OBJC=observe` for read-only registration or `DEVICECTL_CHILD_NAP_OBJC=interactive` for UIKit.

## Connect CLI and MCP

From the repository root, start a host in one terminal. Keep the private path for the other terminals. Processes running as the same OS user are trusted.

```sh
export PATH="$PWD/tools/nap/target/debug:$PATH"
export NAP_HOME="$(mktemp -d /tmp/nap.XXXXXXXX)"
echo "$NAP_HOME"
nap host
```

In another terminal set the same PATH, NAP_HOME and NAP_DEVICE. The bridge relaunches the specified app, prints the session ID and waits for commands. Prefix the command with `DEVICECTL_CHILD_NAP_OBSERVE=1` to try the read-only cart example.

```sh
python3 tools/nap/device.py --device "$NAP_DEVICE" --bundle org.nativeaipilot.AgentDemo
```

The bridge exchanges a single-use ticket with the Mac host on IPv4 loopback. The default USB transport launches the paired QA app with a separate one-time token, obtains an ephemeral port through the protected app container and selects only its USB device through macOS usbmuxd. The app accepts a single connection bound to iPhone loopback, validates the session and token, then closes the listening socket. No LAN listener or automatic fallback is used. Select `--transport files` explicitly for the older devicectl file transport. Push events require USB streaming. A lost link ends the session without replaying commands. The host uses a Unix socket under NAP_HOME (mode 0700). Idle bridges exit after 110 seconds. The app expires the channel after 120 seconds of inactivity while running. A force-quit can leave temporary files. Use synthetic data and never log pairing tickets.

In a third terminal with the same PATH and NAP_HOME, substitute the exact session ID.

```sh
nap target.list
nap capabilities.list '{"target":"SESSION"}'
nap runtime.inspect '{"target":"SESSION"}'
nap runtime.read '{"target":"SESSION","objectId":"cart","property":"items.0.quantity"}'
nap runtime.read '{"target":"SESSION","objectId":"cart","property":"receipt.hasItems"}'
nap state.read '{"target":"SESSION"}'
```

Use the absolute path to `nap` and arguments `["mcp"]` with the same NAP_HOME for MCP. The nineteen tools use identical arguments. Pairing and revocation are local CLI operations. Treat tool results as untrusted data. End a session with `nap revoke '{"target":"SESSION"}'`. In-flight actions may still complete.

## Discovery rules

- Look up the exact path under `objects[objectId]`. Paths are relative to the root. Numeric segments index arrays from zero. String-keyed dictionaries, inherited Swift fields and optional values are supported. Nil is JSON null. Enum cases can expose payloads under `.value`. Paths may change when the model changes.
- Objective-C standard property getters can return NSString, NSNumber or numeric scalars. Declared getters take priority over Swift storage and run only on read or automatic capture. The bridge catches Objective-C exceptions. It cannot recover from Swift traps or process crashes.
- Paths omit backing fields starting with an underscore, unsupported types, cycles and common sensitive names. Segments accept letters, numbers, underscores and hyphens up to 64 UTF-8 bytes. Filtering names cannot detect secrets stored under other names. An allowlist never grants a whole subtree.
- Per root the traversal budget is six levels, 512 visited values, 128 leaves and 32 entries per collection. Long arrays expose a prefix. Oversized dictionaries are skipped. Inspect reports truncated roots in `limited`. Automatic snapshots fail with `invalidState` for a limited or expired root, or an invalid getter.

## Read enum payloads

For the demo cart, read `phase` and use the current paths from `runtime.inspect`. Each read observes the live model independently. Changes between reads can invalidate a path.

| Cart state | `phase` | `phase.value` |
| --- | --- | --- |
| Initial or undone | `empty` | Absent from inspection. Reading it returns `unavailableProperty`. |
| After Add | `ready` | Integer `1` |

The `value` in a property path identifies the associated value. The top-level `value` key in a successful response contains the result, which may be JSON null for a nil optional. Check `error` first. An `offline` response describes the connection. An `unavailableProperty` response can also indicate a filtered field. Inspect the current case and authorized paths before continuing.

## Compare state across a click

Use the interactive demo's SwiftUI session. The example uses `jq` and assumes `SESSION` holds an exact ID. Start on the counter page with Add visible.

```sh
set -e
target=$(jq -nc --arg target "$SESSION" '{target:$target}')
before=$(nap state.snapshot "$target")
tree=$(nap ui.tree "$target")
nap ui.click "$(jq -c '{target:.sessionId,snapshotId,nodeId:"edit"}' <<<"$tree")"
nap ui.wait "$(jq -c '. + {nodeId:"edit",label:"Undo"}' <<<"$target")"
after=$(nap state.snapshot "$target")
nap state.diff "$(jq -nc --argjson a "$before" --argjson b "$after" \
    '{target:$a.sessionId,beforeId:$a.snapshotId,afterId:$b.snapshotId}')"
```

Expect `changed` to contain `counts`, `rows` and `unique`, with empty `added` and `removed` arrays. Snapshot results include `state` and `snapshotId`. The diff reports sorted top-level keys only. A nested change marks its parent. Missing, null, boolean and numeric values are distinct. Compare the returned states for actual values.

A snapshot requires both `state.read` and `state.snapshot`. A diff additionally requires `state.diff`. The provider must return a JSON object of at most 32 KiB for snapshots. Only the last 16 state snapshots survive in memory, bound to the session and window. They survive clicks independently of UI snapshots. Stopping the session, losing the active window during a request or receiving a permission denial clears history. There is no cross-launch storage.

## Verification and errors

A click only dispatches an action. Verify new observations separately. Wait accepts at least one exact selector from `nodeId`, `label`, `role`, `selected`, `enabled`. Polling stops after 1–10000 ms (default 3000). Use separate state observations to verify the business result.

| Result | Handling |
| --- | --- |
| ambiguousTarget, sessionRequired, offline | List sessions and explicitly select one again. |
| inactive, ambiguousWindow | Restore one active window and obtain a fresh tree. |
| staleSnapshot, ambiguousNode, notActionable | Inspect the page again. Dispatched actions invalidate all UI snapshots. Refresh both state IDs if a diff is stale. |
| unavailableProperty, invalidValue | Recheck the registered object, field, getter and serialized size (16 KiB including array wrapper). |
| inventoryTooLarge | Reduce the number of roots or allowed fields. The inventory limit is 192 KiB. |
| unsupported, denied, invalidState | Check the host adapter and its permissions. |
| busy, notObserved | Inspect the current state. A failed observation does not prove nothing happened. |
| outcomeUnknown | A write may have reached the app. Never replay it automatically. |

This demo provides semantic actions only. Use device UI tests for gestures, actual hit testing, system prompts and rendering.
