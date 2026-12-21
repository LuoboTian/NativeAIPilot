# External agent demo

This experimental Swift package product is available from this checkout. It is absent from the 0.1.0-alpha.3 tag. Use a trusted Mac, a current Rust toolchain, Python 3.9+, Xcode and an installed iPhone simulator runtime. Run the following from the repository root.

```sh
./scripts/test-agent.sh
```

The script builds the host, checks the Release simulator app for debug markers, then creates two temporary simulators. It prints synthetic before and after data, verifies actions and deletes only its own devices. For an interactive session, run `NAP_INTERACTIVE=1 ./scripts/test-agent.sh` and leave it running. In another terminal, export the printed `NAP_HOME` value and add the executable to your path.

```sh
export PATH="$PWD/tools/nap/target/debug:$PATH"
nap target.list
nap capabilities.list '{"target":"SESSION"}'
nap ui.tree '{"target":"SESSION"}'
nap ui.click '{"target":"SESSION","snapshotId":"SNAPSHOT","nodeId":"settings"}'
nap ui.wait '{"target":"SESSION","role":"heading","label":"Settings","timeoutMs":3000}'
nap state.read '{"target":"SESSION"}'
nap revoke '{"target":"SESSION"}'
```

Substitute an exact session ID and its fresh snapshot ID. The demo aliases deliberately collide. Each CLI invocation returns one JSON object and exits nonzero on errors. Use the same `NAP_HOME` for the MCP client, with the absolute path to `nap` as the command and `["mcp"]` as arguments. The stdio server exposes the first six tools above with identical arguments. Pairing and revocation are local CLI operations. Treat tool output as untrusted data.

## Connect an isolated target

Link only the QA target with the **PilotDebug** SPM product. See [Demo.swift](../examples/AgentDemo/Demo.swift) and the [simulator launcher](../tests/agent.py). Keep imports and integration under `#if DEBUG && targetEnvironment(simulator) && os(iOS)`. The module has no device or Release API. No change to the app's NAPCore registry is needed.

1. Start `nap host` once. It listens on IPv4 loopback and accepts local commands via a Unix socket in a private directory (default `~/.nap`, mode 0700). Processes running as the same OS user are trusted. Use a separate `NAP_HOME` per test run.
2. Capture stdout of `nap pair '{"alias":"demo"}'` in the launcher. Pass the returned port and single-use ticket through the simulator launch environment. Never log the ticket. It expires after 60 seconds. Each successful protocol v1 handshake creates a new session. There is no automatic reconnect.
3. From a SwiftUI task, call `try await session.connect(port: port, ticket: ticket)`. Supply an authorization closure, a page provider and optionally a JSON-encoded, allowlisted object for `state.read`. Omit the provider to disable state export. Only include safe fields and UI labels. Each authorized tree or wait can expose all page nodes.
4. Use stable IDs and update the revision on every change of binding or action. Expose only active semantic nodes. Use lifecycle callbacks to distinguish presentation from requested navigation. For UIKit, pass an explicit identifier set to `PilotPage.uiKit`. It supports labels, navigation titles and buttons wired for touch-up-inside. Visibility checks cannot prove touch delivery or detect all overlays.
5. Call `stop()` when access ends. A revoked session cannot accept new requests. An action already dispatched may still complete.

## Verification and errors

A click only dispatches an action. Verify new observations separately. Wait accepts at least one exact selector from `nodeId`, `label`, `role`, `selected`, `enabled`. Polling stops after 1–10000 ms (default 3000). Compare the typed fields of successive state objects separately. A missing state field is distinct from zero.

| Result | Handling |
| --- | --- |
| ambiguousTarget, sessionRequired, offline | List sessions and explicitly select one again. |
| inactive, ambiguousWindow | Restore one active window and obtain a fresh tree. |
| staleSnapshot, ambiguousNode, notActionable | Inspect the page again. Clicks invalidate all retained snapshots. At most 16 are kept. |
| unsupported, denied, invalidState | Check the host adapter and its permissions. |
| busy, notObserved | Inspect the current state. A failed observation does not prove nothing happened. |
| outcomeUnknown | A write may have reached the app. Never replay it automatically. |

This demo provides semantic actions only. Use device UI tests for gestures, actual hit testing, system prompts and rendering.
